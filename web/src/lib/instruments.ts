import { clamp, type Note } from "./music";

export type Instrument = "grand" | "electric" | "pluck";

// Render in advance so sustained notes survive a seek or loop starting mid-chord.
export async function renderInstrument(
  instrument: Exclude<Instrument, "grand">,
  notes: Note[],
  grand: AudioBuffer,
): Promise<AudioBuffer> {
  const ctx = new OfflineAudioContext(1, grand.length, grand.sampleRate);
  const electric = instrument === "electric";
  for (const { start, end, pitch, velocity } of notes) {
    if (start >= grand.duration || end <= start) continue;
    const f = 440 * 2 ** ((pitch - 69) / 12);
    const touch = clamp(velocity / 127, 0.01, 1);
    const peak = touch ** 1.25 * clamp((330 / f) ** 0.2, 0.5, 1.6);
    const attack = Math.min(end - start, electric ? 0.004 : 0.002);
    const release = electric ? 0.16 : 0.09;
    const decay = (electric ? 1.45 : 0.38) * clamp((330 / f) ** 0.3, 0.4, 1.5);
    const off = Math.min(end, start + 7 * decay);
    const stop = off + release;
    const envelope = ctx.createGain();
    envelope.gain.setValueAtTime(0, start);
    envelope.gain.linearRampToValueAtTime(peak, start + attack);
    envelope.gain.exponentialRampToValueAtTime(
      peak * Math.exp(-(off - start - attack) / decay),
      off,
    );
    envelope.gain.exponentialRampToValueAtTime(0.000001, stop);
    envelope.connect(ctx.destination);

    const oscillator = ctx.createOscillator();
    oscillator.frequency.value = f;
    if (electric) {
      // A velocity-sensitive FM strike decays to a mellow tine.
      const modulator = ctx.createOscillator();
      modulator.frequency.value = 2.003 * f;
      const depth = ctx.createGain();
      depth.gain.setValueAtTime(f * (0.32 + touch ** 2 * 2.6), start);
      depth.gain.setTargetAtTime(f * 0.17, start, 0.115);
      modulator.connect(depth).connect(oscillator.frequency);
      modulator.start(start);
      modulator.stop(stop);
      oscillator.connect(envelope);
    } else {
      oscillator.type = "sawtooth";
      const filter = ctx.createBiquadFilter();
      filter.type = "lowpass";
      filter.Q.value = 1.4;
      filter.frequency.setValueAtTime(Math.min(f * (4 + 10 * touch), 14500), start);
      filter.frequency.setTargetAtTime(1.2 * f, start, 0.063);
      oscillator.connect(filter).connect(envelope);
    }
    oscillator.start(start);
    oscillator.stop(stop);
  }
  const audio = await ctx.startRendering();
  matchEnergy(audio.getChannelData(0), grand.getChannelData(0));
  return audio;
}

// Match the reference render's RMS over the whole clip, reserving peak headroom.
export function matchEnergy(samples: Float32Array, reference: Float32Array) {
  let peak = 0;
  let energy = 0;
  let target = 0;
  for (const value of samples) {
    peak = Math.max(peak, Math.abs(value));
    energy += value * value;
  }
  if (!peak) return;
  for (const value of reference) target += value * value;
  const gain = Math.min(Math.sqrt(target / energy), 0.97 / peak);
  for (let i = 0; i < samples.length; i++) samples[i] = (samples[i] ?? 0) * gain;
}
