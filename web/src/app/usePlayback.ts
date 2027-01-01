import {
  type Dispatch,
  type RefObject,
  type SetStateAction,
  useEffect,
  useEffectEvent,
  useRef,
  useState,
} from "react";
import type { Instrument } from "@/lib/instruments";
import { sourceLabels, sources, switchTarget } from "@/lib/listening";
import { clamp, type Model, type Result, type Source, type Span, windowAt } from "@/lib/music";
import { playbackSource, Transport } from "@/lib/transport";

type Player = { ctx: AudioContext; tr: Transport };
type Options = {
  url: string;
  ready: boolean;
  duration: number;
  initial: number;
  results: Partial<Record<Model, Result>>;
  loop: boolean;
  selection: Span | null;
  repeat: (value: boolean) => void;
  viewAt: Dispatch<SetStateAction<Span>>;
  fail: (message: string) => void;
};

// Each version owns a separate request. Refetching unchanged notes must not restart audio.
function useTrack(
  player: RefObject<Player | null>,
  url: string,
  key: Source,
  file: string | undefined,
  result: Result | undefined,
  fail: Options["fail"],
) {
  const [decoded, setDecoded] = useState<{ file: string; buffer?: AudioBuffer }>();
  const notes = useEffectEvent(() => result?.notes);
  useEffect(() => {
    setDecoded(undefined);
    if (!file || !player.current) return;
    const { ctx, tr } = player.current;
    const controller = new AbortController();
    const { signal } = controller;
    const snapshot = notes();
    async function load(file: string) {
      try {
        const response = await fetch(`${url}/audio/${file}`, { signal });
        if (!response.ok) throw new Error();
        const buffer = await ctx.decodeAudioData(await response.arrayBuffer());
        if (signal.aborted) return;
        tr.load(key, buffer, snapshot);
        setDecoded({ file, buffer });
      } catch {
        if (signal.aborted) return;
        setDecoded({ file });
        fail(`Could not load ${sourceLabels[key]}. Try refreshing the page.`);
      }
    }
    void load(file);
    return () => {
      controller.abort();
      tr.unload(key);
    };
  }, [url, key, file, player, fail]);
  return {
    buffer: decoded?.file === file ? decoded?.buffer : undefined,
    pending: !!file && decoded?.file !== file,
  };
}

export function usePlayback({
  url,
  ready,
  duration,
  initial,
  results,
  loop,
  selection,
  repeat,
  viewAt,
  fail,
}: Options) {
  const player = useRef<Player | null>(null);
  const [position, tick] = useState(initial);
  const [playing, playingNow] = useState(false);
  const [volume, gain] = useState(0.85);
  const [chosen, choose] = useState<Source>("original");
  const [lastMidi, remember] = useState<Model>("kasper");
  const [instrument, setInstrument] = useState<Instrument>("grand");
  const [rendering, setRendering] = useState(false);
  const [loaded, setLoaded] = useState<Partial<Record<Model, AudioBuffer>>>({});

  useEffect(() => {
    if (!ready) return;
    const ctx = new AudioContext({ sampleRate: 44100 });
    const tr = new Transport(ctx, duration);
    tr.seek(initial);
    player.current = { ctx, tr };
    return () => {
      player.current = null;
      tr.dispose();
      void ctx.close();
    };
  }, [ready, duration, initial]);

  const original = useTrack(
    player,
    url,
    "original",
    ready ? "original" : undefined,
    undefined,
    fail,
  );
  const kasper = useTrack(
    player,
    url,
    "kasper",
    results.kasper?.audio_available ? results.kasper.id : undefined,
    results.kasper,
    fail,
  );
  const transkun = useTrack(
    player,
    url,
    "transkun",
    results.transkun?.audio_available ? results.transkun.id : undefined,
    results.transkun,
    fail,
  );

  useEffect(() => {
    const tr = player.current?.tr;
    if (!tr) return;
    if (!kasper.buffer && !transkun.buffer) {
      setLoaded({});
      setRendering(false);
      return;
    }
    let active = true;
    setRendering(true);
    void tr
      .setInstrument(instrument)
      .then(() => {
        if (active) setLoaded({ kasper: kasper.buffer, transkun: transkun.buffer });
      })
      .catch(() => {
        if (!active) return;
        fail("Could not render MIDI. Switching to grand piano.");
        setInstrument("grand");
      })
      .finally(() => {
        if (active) setRendering(false);
      });
    return () => {
      active = false;
    };
  }, [instrument, kasper.buffer, transkun.buffer, fail]);

  const tracks = { original, kasper, transkun };
  const available = sources.filter(
    (key) => tracks[key].buffer && (key === "original" || loaded[key] === tracks[key].buffer),
  );
  const pending = sources.filter(
    (key) => tracks[key].pending || (tracks[key].buffer && !available.includes(key)),
  );
  const { source, loading: waiting } = playbackSource(chosen, available, pending);
  const loading = !ready || waiting;
  const alternate = switchTarget(source, lastMidi, available);

  function listen(next: Source) {
    if (!available.includes(next)) return;
    if (next !== "original") remember(next);
    choose(next);
  }
  useEffect(() => {
    if (!ready) return;
    const tr = player.current?.tr;
    tr?.listen(source);
    tr?.setVolume(volume);
  }, [ready, source, volume]);

  useEffect(() => {
    const tr = player.current?.tr;
    if (!ready || !tr) return;
    tr.setLoop(loop ? (selection ?? { start: 0, end: duration }) : null);
    tick(tr.time());
  }, [ready, selection, loop, duration]);

  useEffect(() => {
    if (!playing) return;
    let frame = 0;
    function draw() {
      const tr = player.current?.tr;
      if (!tr) return;
      const t = tr.time();
      tick(t);
      if (!tr.playing || t >= duration) {
        tr.pause();
        playingNow(false);
        return;
      }
      viewAt((v) =>
        t < v.start || t > v.end
          ? windowAt(t + (v.end - v.start) * 0.38, v.end - v.start, duration)
          : v,
      );
      frame = requestAnimationFrame(draw);
    }
    frame = requestAnimationFrame(draw);
    return () => cancelAnimationFrame(frame);
  }, [duration, playing, viewAt]);

  function toggle() {
    const tr = player.current?.tr;
    if (!tr || loading || !available.length) return;
    if (tr.playing) tr.pause();
    else {
      choose(source);
      tr.play();
    }
    playingNow(tr.playing);
    tick(tr.time());
  }
  function seek(time: number) {
    const t = clamp(time, 0, duration);
    const tr = player.current?.tr;
    if (loop && selection && (t < selection.start || t >= selection.end)) {
      tr?.setLoop(null);
      repeat(false);
    }
    tr?.seek(t);
    tick(t);
    viewAt((v) => (t < v.start || t > v.end ? windowAt(t, v.end - v.start, duration) : v));
  }

  return {
    source,
    available,
    lastMidi,
    instrument,
    setInstrument,
    rendering,
    alternate,
    listen,
    audio: original.buffer,
    loading,
    playing,
    volume,
    gain,
    position,
    toggle,
    seek,
  };
}
