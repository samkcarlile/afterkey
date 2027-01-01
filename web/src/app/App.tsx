import { Button, Spinner } from "@heroui/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useMemo, useRef, useState } from "react";
import {
  FiActivity,
  FiChevronDown,
  FiChevronLeft,
  FiChevronRight,
  FiDownload,
  FiFlag,
  FiHelpCircle,
  FiMaximize,
  FiMinus,
  FiMusic,
  FiPause,
  FiPlay,
  FiPlus,
  FiRepeat,
  FiSkipBack,
  FiTrash2,
  FiUpload,
  FiVolume2,
  FiX,
} from "react-icons/fi";
import { Dialog, Export, Help, Icon, ModelPanel, type Results } from "@/components/Controls";
import { Timeline } from "@/components/Timeline";
import type { Instrument } from "@/lib/instruments";
import { sourceLabels, sources, switchTarget } from "@/lib/listening";
import {
  api,
  base,
  type Clip,
  clamp,
  clock,
  compare,
  type Detail,
  type Flag,
  labels,
  type Model,
  models,
  type Note,
  pitchName,
  type Source,
  type Span,
  type Specs,
  send,
  windowAt,
} from "@/lib/music";
import {
  annotationRequest,
  exportSnapshot,
  importBatch,
  type Job,
  linkedVersions,
  reconcile,
  recording,
  resolveResult,
  type Selection,
  sessionLink,
} from "@/lib/session";
import { Transport } from "@/lib/transport";

const noNotes: Note[] = [];
const message = (e: unknown) => (e instanceof Error ? e.message : "Unexpected error");
const noFlags: Flag[] = [];
const whole = (duration: number) => ({ start: 0, end: duration });
export function App() {
  const clips = useQuery({ queryKey: ["clips"], queryFn: () => api<Clip[]>("/api/clips") });
  const specs = useQuery({ queryKey: ["models"], queryFn: () => api<Specs>("/api/models") });
  const [selected, choose] = useState(() => new URLSearchParams(location.search).get("clip"));
  const [remembered] = useState(() => localStorage.getItem("clip"));
  const explicit = selected !== null;
  const clip = recording(clips.data, selected ?? remembered, explicit);
  useEffect(() => {
    if (!explicit && clip) choose(clip.id);
  }, [clip, explicit]);
  const input = useRef<HTMLInputElement>(null);
  const [busy, wait] = useState(false);
  const [error, fail] = useState("");
  const [help, setHelp] = useState(false);
  const [drag, dragging] = useState(false);
  const browse = () => input.current?.click();
  function select(id: string) {
    if (id !== clip?.id)
      history.replaceState(null, "", sessionLink(location.origin + location.pathname, id, {}));
    choose(id);
    localStorage.setItem("clip", id);
  }
  async function upload(files: File[]) {
    if (!files.length || busy) return;
    wait(true);
    fail("");
    try {
      const errors = await importBatch(files, async (file) => {
        const body = new FormData();
        body.append("file", file);
        const data = await api<Clip>("/api/clips", { method: "POST", body });
        await clips.refetch({ throwOnError: true });
        select(data.id);
      });
      fail(errors.join(" · "));
    } finally {
      wait(false);
    }
  }
  return (
    <main
      onDragOver={(e) => {
        e.preventDefault();
        dragging(true);
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) dragging(false);
      }}
      onDrop={(e) => {
        e.preventDefault();
        dragging(false);
        void upload([...e.dataTransfer.files]);
      }}
    >
      <header className="row">
        <div className="brand row">
          <div className="logo">
            {[12, 21, 31, 19, 10].map((h) => (
              <i key={h} style={{ height: h }} />
            ))}
          </div>
          Keyframe
        </div>
        {clip && (
          <>
            <div className="picker row">
              <FiMusic />
              <span className="truncate">{clip.name}</span>
              <FiChevronDown />
              <select
                aria-label="Recording"
                value={clip.id}
                onChange={(e) => select(e.target.value)}
              >
                {clips.data?.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name} · {clock(c.duration, 1)} · {c.kind}
                    {c.start ? ` @ ${clock(c.start)}` : ""}
                  </option>
                ))}
              </select>
            </div>
            <span className="tag">{clip.kind === "synthetic" ? "Synthetic" : "Recording"}</span>
          </>
        )}
        <span className="grow" />
        <input
          hidden
          multiple
          ref={input}
          type="file"
          accept="audio/*,.m4a,.mp4,.mov,.aif,.aiff,.opus"
          onChange={(e) => {
            void upload(Array.from(e.target.files ?? []));
            e.target.value = "";
          }}
        />
        <Button variant="secondary" onPress={browse} isDisabled={busy}>
          <FiUpload />
          Import audio
        </Button>
        <Icon label="Keyboard shortcuts" press={() => setHelp(true)}>
          <FiHelpCircle />
        </Icon>
      </header>
      {(error || clips.error || specs.error) && (
        <div role="alert">{error || message(clips.error || specs.error)}</div>
      )}
      {busy && (
        <div className="notice">
          <Spinner size="sm" /> Importing…
        </div>
      )}
      {clip && specs.data ? (
        <Session key={clip.id} clip={clip} specs={specs.data} />
      ) : clips.isLoading || specs.isLoading ? (
        <Spinner />
      ) : explicit ? (
        <section className="empty">
          <h1>Linked recording unavailable</h1>
          {clips.data?.[0] && (
            <Button
              onPress={() => {
                const first = clips.data?.[0];
                if (first) select(first.id);
              }}
            >
              Open library
            </Button>
          )}
        </section>
      ) : (
        <section className="empty">
          <FiActivity size={48} />
          <h1>Compare piano transcriptions</h1>
          <p>Drop a recording here to begin. Audio stays on this Mac.</p>
          <Button onPress={browse}>
            <FiUpload />
            Import audio
          </Button>
        </section>
      )}
      {drag && <div className="drop">Drop to import audio</div>}
      {help && <Help close={() => setHelp(false)} />}
    </main>
  );
}
function Session({ clip, specs }: { clip: Clip; specs: Specs }) {
  const { duration, id } = clip;
  const url = base(id);
  const client = useQueryClient();
  const detail = useQuery({
    queryKey: ["clip", id],
    queryFn: () => api<Detail>(url),
    refetchOnWindowFocus: false,
  });
  const { data } = detail;
  const [picked, pick] = useState<Selection>(() =>
    linkedVersions(new URLSearchParams(location.search), id),
  );
  const results: Results = useMemo(
    () =>
      Object.fromEntries(models.map((m) => [m, data && resolveResult(data.results, m, picked[m])])),
    [data, picked],
  );
  const a = results.kasper?.id,
    b = results.transkun?.id;
  useEffect(() => {
    if (!data) return;
    history.replaceState(
      null,
      "",
      sessionLink(location.href, id, { kasper: a, transkun: b, ...picked }),
    );
  }, [id, data, a, b, picked]);
  const kasper = results.kasper?.notes ?? noNotes;
  const transkun = results.transkun?.notes ?? noNotes;
  const notes = useMemo(() => ({ kasper, transkun }), [kasper, transkun]);
  const { count, diff, pair } = useMemo(() => compare(notes.kasper, notes.transkun), [notes]);
  const flags = data?.annotations ?? noFlags;
  const [mode, display] = useState<Model | "overlay" | "differences">("overlay");
  const [source, setSource] = useState<Source>("original");
  const [available, setAvailable] = useState<Source[]>([]);
  const [lastMidi, remember] = useState<Model>("kasper");
  const [instrument, setInstrument] = useState<Instrument>("grand");
  const [rendering, setRendering] = useState(false);
  const alternate = switchTarget(source, lastMidi, available);
  function listen(next: Source) {
    if (!available.includes(next)) return;
    if (next !== "original") remember(next);
    setSource(next);
  }
  const player = useRef<Transport | null>(null);
  const [audio, setAudio] = useState<AudioBuffer>();
  const [loading, load] = useState(true);
  const [playing, playingNow] = useState(false);
  const [volume, gain] = useState(0.85);
  const [linked] = useState<Span | null>(() => {
    const query = new URLSearchParams(location.search);
    const start = Number(query.get("start"));
    const end = Number(query.get("end"));
    return query.get("clip") === id && start >= 0 && end <= duration && end - start >= 0.02
      ? { start, end }
      : null;
  });
  const initial =
    linked?.start ?? (clip.kind === "synthetic" && duration >= 77 && duration < 79 ? 29 : 0);
  const [position, tick] = useState(initial);
  const [view, viewAt] = useState(() =>
    linked
      ? windowAt((linked.start + linked.end) / 2, (linked.end - linked.start) * 1.4, duration)
      : windowAt(initial + 8, 16, duration),
  );
  const [selection, select] = useState<Span | null>(linked);
  const [loop, repeat] = useState(Boolean(linked));
  const [fullPitch, expand] = useState(false);
  const [flag, edit] = useState<Flag>();
  const [exporting, setExport] = useState<{ initial: Model; results: Results }>();
  const [progress, update] = useState("");
  const [error, fail] = useState("");
  const [saving, save] = useState(false);
  const ready = !!data;
  const editable = !!data?.annotation_revision && !detail.error && !saving;
  const [flagError, flagFailed] = useState("");
  const kasperAudio = results.kasper?.audio_available ? a : undefined;
  const transkunAudio = results.transkun?.audio_available ? b : undefined;
  useEffect(() => {
    if (!ready) return;
    const abort = new AbortController();
    const ctx = new AudioContext({ sampleRate: 44100 });
    const tr = new Transport(ctx, duration);
    player.current = tr;
    load(true);
    playingNow(false);
    const entries = [
      ["original", "original"],
      ["kasper", kasperAudio],
      ["transkun", transkunAudio],
    ] as const;
    void Promise.allSettled(
      entries.map(async ([key, file]) => {
        if (!file) return;
        const response = await fetch(`${url}/audio/${file}`, { signal: abort.signal });
        if (!response.ok) throw new Error(`Audio unavailable for ${key}`);
        const buffer = await ctx.decodeAudioData(await response.arrayBuffer());
        if (abort.signal.aborted) return;
        tr.load(key, buffer, key === "original" ? undefined : notes[key]);
        if (key === "original") setAudio(buffer);
        return key;
      }),
    ).then((tracks) => {
      if (abort.signal.aborted) return;
      const loaded = tracks.flatMap((track) =>
        track.status === "fulfilled" && track.value ? [track.value] : [],
      );
      const failures = tracks.flatMap((track, i) =>
        track.status === "rejected" ? [sourceLabels[sources[i] ?? "original"]] : [],
      );
      if (failures.length) fail(`Could not load ${failures.join(", ")}. Try refreshing the page.`);
      setAvailable(loaded);
      setSource((current) => (loaded.includes(current) ? current : (loaded[0] ?? "original")));
      load(false);
    });
    return () => {
      abort.abort();
      tr.dispose();
      void ctx.close();
      player.current = null;
    };
  }, [kasperAudio, transkunAudio, url, duration, ready, notes]);
  useEffect(() => {
    const tr = player.current;
    if (loading || !tr) return;
    let active = true;
    setRendering(true);
    void tr
      .setInstrument(instrument)
      .catch((e) => {
        if (!active) return;
        fail(`Could not render MIDI: ${message(e)}`);
        setInstrument("grand");
      })
      .finally(() => {
        if (active) setRendering(false);
      });
    return () => {
      active = false;
    };
  }, [instrument, loading]);
  useEffect(() => {
    if (loading || !player.current) return;
    player.current.listen(source);
    player.current.setVolume(volume);
  }, [source, volume, loading]);
  useEffect(() => {
    const tr = player.current;
    if (!loading && tr && !tr.playing) tr.seek(position);
  }, [position, loading]);
  useEffect(() => {
    if (loading) return;
    const tr = player.current;
    tr?.setLoop(loop ? (selection ?? whole(duration)) : null);
    if (tr) tick(tr.time());
  }, [selection, loop, loading, duration]);
  useEffect(() => {
    if (!playing) return;
    let frame = 0;
    function draw() {
      const tr = player.current;
      if (!tr) return;
      const t = tr.time();
      tick(t);
      if (t >= duration) {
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
  }, [duration, playing]);
  function toggle() {
    const tr = player.current;
    if (!tr || loading || !available.length) return;
    if (tr.playing) tr.pause();
    else tr.play();
    playingNow(tr.playing);
    tick(tr.time());
  }
  function seek(time: number) {
    const t = clamp(time, 0, duration);
    if (loop && selection && (t < selection.start || t >= selection.end)) {
      player.current?.setLoop(null);
      repeat(false);
    }
    player.current?.seek(t);
    tick(t);
    if (t < view.start || t > view.end) viewAt(windowAt(t, view.end - view.start, duration));
  }
  function zoom(factor: number) {
    const center =
      position < view.start || position > view.end ? (view.start + view.end) / 2 : position;
    viewAt(windowAt(center, (view.end - view.start) * factor, duration));
  }
  function jump(dir: number) {
    const next =
      dir > 0
        ? (diff.find((n) => n.start > position + 0.001) ?? diff[0])
        : (diff.findLast((n) => n.start < position - 0.001) ?? diff.at(-1));
    if (next) {
      seek(next.start);
      viewAt(windowAt(next.start, 5, duration));
    }
  }
  function annotate(t: number, p: number) {
    if (!editable) return;
    flagFailed("");
    const m = source !== "original" ? source : mode === "transkun" || !a ? "transkun" : "kasper";
    const n = notes[m].find((n) => n.pitch === p && n.start <= t && n.end >= t);
    const start = n?.start ?? Math.min(t, duration - 0.001);
    edit({
      model: m,
      pitch: p,
      start,
      end: n?.end ?? Math.min(t + 0.25, duration),
      kind: n ? "incorrect" : "missing",
      text: "",
    });
  }
  async function store(items: Flag[]) {
    if (!editable) return;
    save(true);
    flagFailed("");
    try {
      const saved = await api<Pick<Detail, "annotations" | "annotation_revision">>(
        `${url}/annotations`,
        annotationRequest(items, data.annotation_revision),
      );
      client.setQueryData<Detail>(["clip", id], (current) => current && { ...current, ...saved });
      edit(undefined);
    } catch (e) {
      flagFailed(message(e));
      await detail.refetch();
    } finally {
      save(false);
    }
  }
  async function repair(key: string) {
    pick((current) => ({ kasper: a ?? null, transkun: b ?? null, ...current }));
    update("Rendering listening audio");
    fail("");
    try {
      await api(`${url}/render/${key}`, { method: "POST" });
      await detail.refetch({ throwOnError: true });
    } catch (e) {
      fail(message(e));
    } finally {
      update("");
    }
  }
  async function run(configs: Record<string, unknown>) {
    update("Queued");
    fail("");
    try {
      const { job } = await api<{ job: string }>(`${url}/run`, send({ configs }));
      for (;;) {
        await new Promise((resolve) => setTimeout(resolve, 800));
        const status = await api<Job>(`/api/jobs/${job}`);
        if (status.status === "running") {
          update(status.message);
          continue;
        }
        pick((current) => reconcile({ kasper: a, transkun: b, ...current }, status.results));
        const fresh = await detail.refetch({ throwOnError: true });
        if (
          models.some(
            (m) =>
              status.results[m] && !resolveResult(fresh.data?.results ?? [], m, status.results[m]),
          )
        )
          throw new Error("Job result unavailable.");
        if (status.status === "error") fail(status.message);
        break;
      }
    } catch (e) {
      fail(message(e));
    } finally {
      update("");
    }
  }
  function clear() {
    select(null);
    repeat(false);
  }
  useEffect(() => {
    function key(e: KeyboardEvent) {
      if (
        (e.target instanceof HTMLElement &&
          e.target.closest("input,textarea,select,[contenteditable=true]")) ||
        document.querySelector('[role="dialog"]') ||
        e.metaKey ||
        e.ctrlKey ||
        e.altKey
      )
        return;
      const index = Number(e.key) - 1;
      const m = sources[index];
      if (m && !loading) {
        e.stopPropagation();
        e.preventDefault();
        listen(m);
        return;
      }
      switch (e.key.toLowerCase()) {
        case "x":
          e.stopPropagation();
          if (!loading && alternate && !e.repeat) listen(alternate);
          break;
        case " ":
          e.stopPropagation();
          toggle();
          break;
        case "arrowleft":
          seek(position - (e.shiftKey ? 5 : 1));
          break;
        case "arrowright":
          seek(position + (e.shiftKey ? 5 : 1));
          break;
        case "l":
          repeat(!loop);
          break;
        case "escape":
          clear();
          break;
        case "0":
          viewAt(whole(duration));
          break;
        case "=":
        case "+":
          zoom(0.5);
          break;
        case "-":
          zoom(2);
          break;
        case "[":
          if (a && b) jump(-1);
          break;
        case "]":
          if (a && b) jump(1);
          break;
        case "f":
          annotate(position, 60);
          break;
        default:
          return;
      }
      e.preventDefault();
    }
    window.addEventListener("keydown", key, true);
    return () => window.removeEventListener("keydown", key, true);
  });
  const both = Boolean(a && b);
  const target = source !== "original" ? source : lastMidi;
  return (
    <>
      <div className="transport row">
        <Icon label="Return to start" press={() => seek(selection?.start ?? 0)}>
          <FiSkipBack />
        </Icon>
        <Button
          isIconOnly
          className="play"
          aria-label={playing ? "Pause" : "Play"}
          isDisabled={loading || !available.length}
          onPress={toggle}
        >
          {loading ? (
            <Spinner size="sm" />
          ) : playing ? (
            <FiPause fill="currentColor" />
          ) : (
            <FiPlay fill="currentColor" />
          )}
        </Button>
        <Icon label="Loop (L)" active={loop} press={() => repeat(!loop)}>
          <FiRepeat />
        </Icon>
        <div className="time">
          {clock(position)} <small>/ {clock(duration, 1)}</small>
        </div>
        <fieldset className="listen row" aria-label="Playback source">
          {sources.map((m, i) => (
            <Button
              key={m}
              aria-pressed={source === m}
              variant="ghost"
              isDisabled={loading || !available.includes(m)}
              className={m}
              onPress={() => listen(m)}
            >
              <kbd>{i + 1}</kbd>
              {sourceLabels[m]}
            </Button>
          ))}
          <span
            title={
              alternate
                ? `Switch to ${sourceLabels[alternate]} (X)`
                : "Run a model to enable MIDI comparison"
            }
          >
            <Button
              variant="ghost"
              className="source-switch"
              aria-label={
                alternate ? `Switch to ${sourceLabels[alternate]}` : "Switch audio and MIDI"
              }
              isDisabled={loading || !alternate}
              onPress={() => alternate && listen(alternate)}
            >
              <kbd>X</kbd>Switch
            </Button>
          </span>
        </fieldset>
        <div className="volume row">
          <FiVolume2 />
          <input
            aria-label="Volume"
            type="range"
            min="0"
            max="1"
            step=".01"
            value={volume}
            onChange={(e) => gain(Number(e.target.value))}
          />
        </div>
        <Button
          variant="secondary"
          isDisabled={!a && !b}
          onPress={() => setExport(exportSnapshot(results, target))}
        >
          <FiDownload />
          Export MIDI
        </Button>
      </div>
      {(error || detail.error) && (
        <div role="alert">
          {error || message(detail.error)}
          <Icon label="Dismiss" press={() => fail("")}>
            <FiX />
          </Icon>
        </div>
      )}
      <div className="workspace">
        <section className="editor">
          <div className="row tools">
            <h2>Piano roll</h2>
            <select
              className="mode"
              aria-label="Piano roll mode"
              value={mode}
              onChange={(e) => display(e.target.value as typeof mode)}
            >
              <option value="overlay">Overlay</option>
              <option disabled={!both} value="differences">
                Differences
              </option>
              {models.map((m) => (
                <option key={m} disabled={!results[m]} value={m}>
                  {labels[m]}
                </option>
              ))}
            </select>
            <span className="grow" />
            <div className="row sound">
              {rendering ? <Spinner size="sm" aria-label="Rendering MIDI" /> : <FiMusic />}
              <span>MIDI sound</span>
              <select
                aria-label="MIDI instrument"
                value={instrument}
                disabled={loading || rendering || !available.some((key) => key !== "original")}
                onChange={(e) => {
                  setInstrument(e.target.value as Instrument);
                  e.currentTarget.blur();
                }}
              >
                <option value="grand">Grand piano</option>
                <option value="electric">Electric piano</option>
                <option value="pluck">Synth pluck</option>
              </select>
            </div>
            <Button variant="ghost" size="sm" onPress={() => expand(!fullPitch)}>
              {fullPitch ? "88 keys" : "Auto pitch"}
            </Button>
            <Icon label="Zoom out" press={() => zoom(2)}>
              <FiMinus />
            </Icon>
            <span className="mono">{(view.end - view.start).toFixed(1)}s</span>
            <Icon label="Zoom in" press={() => zoom(0.5)}>
              <FiPlus />
            </Icon>
            <Icon label="Fit clip (0)" press={() => viewAt(whole(duration))}>
              <FiMaximize />
            </Icon>
          </div>
          <Timeline
            {...{
              audio,
              notes,
              pair,
              flags,
              mode,
              view,
              selection,
              position,
              duration,
              fullPitch,
              both,
            }}
            onView={viewAt}
            onSelect={select}
            onSeek={seek}
            onFlag={annotate}
          />
          <div className="scroll">
            <input
              aria-label="Pan timeline"
              type="range"
              min="0"
              max={Math.max(0, duration - (view.end - view.start))}
              step="any"
              value={view.start}
              style={
                {
                  "--width": `${((view.end - view.start) / duration) * 100}%`,
                } as React.CSSProperties
              }
              onChange={(e) =>
                viewAt(
                  windowAt(
                    Number(e.target.value) + (view.end - view.start) / 2,
                    view.end - view.start,
                    duration,
                  ),
                )
              }
            />
          </div>
          <div className="row selection">
            {selection ? (
              <>
                <span className="mono">
                  {clock(selection.start)} – {clock(selection.end)}
                </span>
                <span className="tag">{(selection.end - selection.start).toFixed(3)}s</span>
                <Icon label="Zoom to selection" press={() => viewAt(selection)}>
                  <FiMaximize />
                </Icon>
                <Icon label="Clear selection" press={clear}>
                  <FiX />
                </Icon>
              </>
            ) : (
              <span>Drag to select a range</span>
            )}
            <span className="grow" />
            <Button
              variant="ghost"
              size="sm"
              onPress={() => {
                const range = windowAt(position + 2.5, 5, duration);
                select(range);
                seek(range.start);
                repeat(true);
              }}
            >
              <FiRepeat />
              Loop 5s
            </Button>
            <Button
              variant="ghost"
              size="sm"
              isDisabled={!editable}
              onPress={() => annotate(position, 60)}
            >
              <FiFlag />
              Add flag
            </Button>
          </div>
        </section>
        <aside>
          <section>
            <ModelPanel
              specs={specs}
              results={results}
              history={data?.results ?? []}
              onRun={run}
              onRepair={repair}
              missing={
                data && !progress
                  ? models.filter((m) => typeof picked[m] === "string" && !results[m])
                  : []
              }
              busy={!!progress || !ready}
              onPick={(m, r) => pick({ ...picked, [m]: r.id })}
            />
            {progress && (
              <div role="status">
                <Spinner size="sm" />
                {progress}
              </div>
            )}
          </section>
          <section>
            <div className="row justify-between">
              <h2>Agreement</h2>
              <small>±50 ms</small>
            </div>
            {both ? (
              <>
                <div className="bar">
                  {[count, notes.kasper.length - count, notes.transkun.length - count].map(
                    (n, i) => (
                      <i key={["match", "kasper", "transkun"][i]} style={{ flex: n }} />
                    ),
                  )}
                </div>
                <div className="legend">
                  <span>Matched</span>
                  <b>{count}</b>
                  <span>Kasper only</span>
                  <b>{notes.kasper.length - count}</b>
                  <span>Transkun only</span>
                  <b>{notes.transkun.length - count}</b>
                </div>
                <div className="row nav">
                  <span>{diff.length} disagreements</span>
                  <span className="grow" />
                  <Icon
                    label="Previous disagreement"
                    press={() => jump(-1)}
                    disabled={!diff.length}
                  >
                    <FiChevronLeft />
                  </Icon>
                  <Icon label="Next disagreement" press={() => jump(1)} disabled={!diff.length}>
                    <FiChevronRight />
                  </Icon>
                </div>
              </>
            ) : (
              <p className="text-muted">Run both models to compare notes.</p>
            )}
          </section>
          <section>
            <div className="row">
              <h2>Flags</h2>
              <small>{data?.annotation_revision ? flags.length : "—"}</small>
              <span className="grow" />
              <Icon disabled={!editable} label="New flag" press={() => annotate(position, 60)}>
                <FiPlus />
              </Icon>
            </div>
            {!flag && flagError && <p role="alert">{flagError}</p>}
            {!data?.annotation_revision || detail.error ? (
              <p>Flags unavailable</p>
            ) : (
              !flags.length && <p className="text-muted">Double-click the roll to flag a note.</p>
            )}
            {flags.map((f, i) => (
              <div className="row" key={[f.start, f.pitch, i].join("-")}>
                <Button
                  className="grow"
                  size="sm"
                  variant="secondary"
                  onPress={() => {
                    seek(f.start);
                    viewAt(windowAt(f.start, 5, duration));
                  }}
                >
                  {pitchName(f.pitch)} · {f.kind} · {clock(f.start, 1)}
                </Button>
                <Icon
                  label="Delete flag"
                  press={() => store(flags.filter((item) => item !== f))}
                  disabled={!editable}
                >
                  <FiTrash2 />
                </Icon>
              </div>
            ))}
          </section>
        </aside>
      </div>
      {exporting && (
        <Export id={id} {...exporting} selection={selection} close={() => setExport(undefined)} />
      )}
      {flag && (
        <Dialog title="Flag a note" close={() => edit(undefined)}>
          <label>
            Model
            <select value={flag.model} onChange={(e) => edit({ ...flag, model: e.target.value })}>
              {models.map((m) => (
                <option key={m} value={m}>
                  {labels[m]}
                </option>
              ))}
            </select>
          </label>
          <label>
            Issue
            <select
              value={flag.kind}
              onChange={(e) => edit({ ...flag, kind: e.target.value as Flag["kind"] })}
            >
              <option value="incorrect">Incorrect note</option>
              <option value="missing">Missing note</option>
            </select>
          </label>
          <label>
            Pitch
            <select
              value={flag.pitch}
              onChange={(e) => edit({ ...flag, pitch: Number(e.target.value) })}
            >
              {Array.from({ length: 88 }, (_, i) => i + 21).map((p) => (
                <option key={p} value={p}>
                  {pitchName(p)} · {p}
                </option>
              ))}
            </select>
          </label>
          <div className="row">
            {(["start", "end"] as const).map((k) => (
              <label key={k}>
                {k} (s)
                <input
                  type="number"
                  step=".001"
                  min="0"
                  max={duration}
                  value={Number(flag[k].toFixed(4))}
                  onChange={(e) => edit({ ...flag, [k]: Number(e.target.value) })}
                />
              </label>
            ))}
          </div>
          <label>
            Comment
            <textarea
              rows={2}
              value={flag.text}
              onChange={(e) => edit({ ...flag, text: e.target.value })}
            />
          </label>
          {flagError && <p role="alert">{flagError}</p>}
          <Button
            isDisabled={
              !editable || flag.start < 0 || flag.end <= flag.start || flag.end > duration
            }
            onPress={() => store([...flags, flag])}
          >
            Save flag
          </Button>
        </Dialog>
      )}
    </>
  );
}
