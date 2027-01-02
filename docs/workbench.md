# Browser workbench

Run from the checkout root after [setup](../DEVELOPMENT.md#setup). The research workbench has its own Python store. Import the source recording here to compare models.

```sh
./dev
```

Open http://127.0.0.1:5173. The API listens on 127.0.0.1:18746. Override it with `PIANO_PORT=18747 ./dev`. Stop with Ctrl-C. For synthetic examples, run `./piano bench` first and launch with `PIANO_LAB_DATA="$PWD/.lab" ./dev` to select the benchmark store. The first JAX run can spend tens of seconds compiling.

## Compare a take

Drop an FFmpeg-readable recording onto the page or pick a previous take
from the header. Choose **Run both** or run one model. Use the settings
buttons to change model options and the result selectors to revisit a run.

| Action | Control |
| --- | --- |
| Play or pause | Space |
| Hear original, Kasper or Transkun | 1, 2 or 3 |
| Alternate between original and last MIDI source | X or **Switch** |
| Seek | Click the timeline |
| Repeat a passage | Drag a region and enable **Loop**, or choose **Loop 5s** |
| Zoom or pan | Scroll to zoom, Shift-scroll to pan |
| Flag a wrong or missing note | Double-click the piano roll |

Teal marks a pitch that both models detected within 50 ms. Violet and amber
mark notes detected by one model. Agreement alone cannot establish accuracy.
Flags are review notes and stay separate from benchmark references.

## Export MIDI

Choose **Export MIDI** for the selection or full result. Region export trims
notes that cross the boundaries and moves the selection start to zero.
MIDI uses a fixed 120 BPM time base with unquantized timing. Set your DAW
to preserve absolute time.

## Monitoring instruments

Choose **Grand piano**, **Electric piano** or **Synth pluck** from the MIDI instrument menu above the roll. Select a MIDI source to hear it. The same sound applies to both models. The sampled grand is the default. The electric piano and pluck use browser-local Web Audio FM synthesis and filtered sawtooth synthesis. The first switch to either renders both parts in an OfflineAudioContext and caches them for the active session. Playback continues during preparation. The new sound fades in at the current position. This changes monitoring only. MIDI exports and benchmark scores are unaffected.

## Audio and timing

All three playback tracks use the same mono 44.1 kHz time base. The originals are retained byte-for-byte in the collection’s `sources` directory. The listening copy and both sampled Salamander renders target −24 integrated LUFS, with a 0.97 sample peak cap. Inference uses the unadjusted decoded input. Very peaky or silent material may miss the loudness target.

A shared Web Audio clock starts the three buffers together. Switching ramps gains without changing the playback position. Sample attacks have leading silence trimmed. The synthesized alternatives match each grand render's RMS with peak headroom. Perceived loudness may vary across instruments. The grand renderer uses one velocity layer, velocity-dependent gain, nearest recorded key resampling and a short release. It ignores CC64, so key-release predictions may sound dry.

For long sessions start with excerpts using `./piano import recording.m4a --start 120 --end 165`. Playback buffers and model inputs are held in memory.
