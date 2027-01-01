import { type Instrument, renderInstrument } from "./instruments";
import { clamp, type Model, type Note, type Source, type Span } from "./music";

export function playhead(offset: number, elapsed: number, loop: Span | null, duration: number) {
  const t = offset + elapsed;
  if (loop && t >= loop.end) return loop.start + ((t - loop.start) % (loop.end - loop.start));
  return Math.min(t, duration);
}

type Track = { src: AudioBufferSourceNode; gain: GainNode; key: Source };
type Part = { grand: AudioBuffer; notes: Note[]; renders: Map<Instrument, Promise<AudioBuffer>> };

// All sources share a clock. Switching between models changes only gain.
export class Transport {
  private startTime = 0;
  private offset = 0;
  private loop: Span | null = null;
  private tracks: Track[] = [];
  private output: GainNode;
  private buffers = new Map<Source, AudioBuffer>();
  private parts = new Map<Model, Part>();
  private instrument: Instrument = "grand";
  private revision = 0;
  source: Source = "original";
  playing = false;
  constructor(
    private ctx: AudioContext,
    readonly duration: number,
  ) {
    this.output = ctx.createGain();
    this.output.connect(ctx.destination);
  }
  setVolume(value: number) {
    this.output.gain.setTargetAtTime(value, this.ctx.currentTime, 0.005);
  }
  load(key: Source, buffer: AudioBuffer, notes?: Note[]) {
    this.buffers.set(key, buffer);
    if (key !== "original" && notes) {
      this.parts.set(key, { grand: buffer, notes, renders: new Map() });
    }
    if (this.playing) this.seek(this.time());
  }
  async setInstrument(instrument: Instrument) {
    const revision = ++this.revision;
    if (instrument === this.instrument) return;
    const next = await Promise.all(
      [...this.parts].map(async ([key, part]) => {
        if (instrument === "grand") return [key, part.grand] as const;
        let pending = part.renders.get(instrument);
        if (!pending) {
          pending = renderInstrument(instrument, part.notes, part.grand).catch((error) => {
            part.renders.delete(instrument);
            throw error;
          });
          part.renders.set(instrument, pending);
        }
        return [key, await pending] as const;
      }),
    );
    if (revision !== this.revision) return;
    this.instrument = instrument;
    for (const [key, buffer] of next) this.buffers.set(key, buffer);
    if (!this.playing) return;

    // Crossfade both replacement renders at one future sample without disturbing the original.
    const when = Math.max(this.startTime, this.ctx.currentTime + 0.012);
    const position = playhead(this.offset, when - this.startTime, this.loop, this.duration);
    if (position >= this.duration) return;
    this.tracks = this.tracks.map((track) => {
      const buffer = this.buffers.get(track.key);
      if (track.key === "original" || !buffer) return track;
      track.gain.gain.setTargetAtTime(0, when, 0.004);
      track.src.stop(when + 0.04);
      return this.startTrack(track.key, buffer, when, position, true);
    });
  }
  time() {
    return playhead(
      this.offset,
      this.playing ? Math.max(0, this.ctx.currentTime - this.startTime) : 0,
      this.loop,
      this.duration,
    );
  }
  listen(key: Source) {
    this.source = key;
    const now = this.ctx.currentTime;
    for (const track of this.tracks) {
      track.gain.gain.setTargetAtTime(track.key === key ? 1 : 0, now, 0.003);
    }
  }
  pause() {
    this.offset = this.time();
    this.playing = false;
    for (const { src, gain } of this.tracks) {
      src.stop();
      src.disconnect();
      gain.disconnect();
    }
    this.tracks = [];
  }
  private startTrack(
    key: Source,
    buffer: AudioBuffer,
    when: number,
    offset: number,
    fade = false,
  ): Track {
    const src = this.ctx.createBufferSource();
    src.buffer = buffer;
    if (this.loop) {
      src.loop = true;
      src.loopStart = this.loop.start;
      src.loopEnd = this.loop.end;
    }
    const gain = this.ctx.createGain();
    gain.gain.value = !fade && key === this.source ? 1 : 0;
    if (fade && key === this.source) gain.gain.setTargetAtTime(1, when, 0.004);
    src.connect(gain).connect(this.output);
    src.onended = () => {
      src.disconnect();
      gain.disconnect();
    };
    src.start(when, offset);
    return { key, src, gain };
  }
  play() {
    if (this.playing || !this.buffers.has(this.source)) return;
    void this.ctx.resume();
    if (this.offset >= this.duration) this.offset = 0;
    if (this.loop && (this.offset < this.loop.start || this.offset >= this.loop.end))
      this.offset = this.loop.start;
    this.playing = true;
    this.startTime = this.ctx.currentTime + 0.01;
    for (const [key, buffer] of this.buffers) {
      this.tracks.push(this.startTrack(key, buffer, this.startTime, this.offset));
    }
  }
  seek(t: number) {
    const running = this.playing;
    this.pause();
    this.offset = clamp(t, 0, this.duration);
    if (running) this.play();
  }
  setLoop(range: Span | null) {
    const running = this.playing;
    this.pause();
    this.loop = range;
    if (range && (this.offset < range.start || this.offset >= range.end)) this.offset = range.start;
    if (running) this.play();
  }
  dispose() {
    this.revision++;
    this.pause();
    this.output.disconnect();
    this.buffers.clear();
    this.parts.clear();
  }
}
