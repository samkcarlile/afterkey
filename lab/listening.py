"""Streaming recording level matching for the listening copy."""

import numpy as np
import pyloudnorm as loud
import soundfile as sf
from scipy import signal

from .audio import SR, match_level


def _recording_gain(audio, target):
    """Mono BS.1770 gating using the same K filters and rounding as match_level."""
    meter = loud.Meter(SR)
    # pyloudnorm's public meter copies the entire input and has no streaming
    # interface. Carry each biquad's state across reads, including silent ones.
    filters = list(meter._filters.values())
    states = [np.zeros(2) for _ in filters]
    hop = SR // 10
    window = 4 * hop
    # Only one scalar per 100 ms hop survives between blocks.
    count = round((len(audio) / SR - 0.4) / 0.1) + 1
    energy = np.empty(count)
    peak = 0.0
    overlap = np.empty(0)
    index = 0
    for block in audio.blocks(blocksize=SR):
        peak = max(peak, abs(block).max())
        for i, stage in enumerate(filters):
            block, states[i] = signal.lfilter(stage.b, stage.a, block, zi=states[i])
            block *= stage.passband_gain
        samples = np.concatenate((overlap, block))
        offset = 0
        # The last rounded window may be incomplete. The meter still divides
        # by a full window, without running the filters on extra zero samples.
        final = audio.tell() == len(audio)
        while index < count and (final or offset + window <= len(samples)):
            energy[index] = (1.0 / window) * np.square(
                samples[offset : offset + window]
            ).sum()
            offset += hop
            index += 1
        overlap = samples[offset:]

    if index != count:
        raise ValueError("Incomplete recording")
    with np.errstate(divide="ignore"):
        levels = -0.691 + 10 * np.log10(energy)
    audible = energy[levels >= -70]
    if not len(audible):
        return 1.0
    relative = -0.691 + 10 * np.log10(audible.mean()) - 10
    gated = energy[levels > max(-70, relative)]
    if not len(gated):
        return 1.0
    db = -0.691 + 10 * np.log10(gated.mean())
    return min(10 ** ((target - db) / 20), 0.97 / peak)


def write_listening_copy(source, destination, target=-24):
    """Apply one recording-wide gain to canonical PCM and return its duration."""
    with sf.SoundFile(source) as audio:
        if audio.channels != 1 or audio.samplerate != SR:
            raise ValueError("Expected canonical mono audio")
        if len(audio) <= SR:
            # Preserve the meter's half-second padding for very short clips.
            sf.write(destination, match_level(audio.read(), target), SR)
        else:
            gain = _recording_gain(audio, target)
            audio.seek(0)
            with sf.SoundFile(destination, "w", SR, 1, subtype="PCM_16") as output:
                for block in audio.blocks(blocksize=SR):
                    output.write(block * gain)
        return len(audio) / SR
