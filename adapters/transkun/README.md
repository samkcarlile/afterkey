# Transkun V2 adapter

From the repository root, after the main Python environment and piano samples are ready, run

```sh
./adapters/transkun/setup.sh
adapters/transkun/.venv/bin/python adapters/transkun/test_options.py
adapters/transkun/.venv/bin/python adapters/transkun/smoke.py
.venv/bin/python -m lab bench --models transkun --config '{"transkun":{"checkpoint":"aug"}}' --label transkun-aug
```

Installation uses uv and Python 3.12 in a separate virtual environment. Git fetches the [MIT source at c5cb837](https://github.com/Yujia-Yan/Transkun/tree/c5cb8370e17b4a1650b5971ba87ee4b0d208e5b6). Curl retrieves the two additional [model card](https://github.com/Yujia-Yan/Transkun/tree/c5cb8370e17b4a1650b5971ba87ee4b0d208e5b6#model-cards) archives. These are public Google Drive files. The setup script checks SHA-256 for both config and checkpoint, then subsequent runs can operate offline. Keep the checkout unmodified. The model weights are ignored and remain subject to their upstream terms. No recordings are sent to the source hosts. For manual download, extract each archive's `model.conf` and `checkpoint.pt` as `weights/{name}.conf` and `weights/{name}.pt` under this directory. Run setup again for validation.

## What was checked

[GitHub releases](https://github.com/Yujia-Yan/Transkun/releases) had no published releases at inspection. [PyPI](https://pypi.org/project/transkun/) reported 2.0.1. We use pinned main and its actual model configs, all of which use 44.1 kHz, a 1,024-sample hop, 16-second segments and an 8-second step. The 20/10-second example in the PyPI description is stale. Base uses scoring expansion factor 2. Both augmented models use 4. Loading the wrong config can cause a tensor size mismatch. We load all named model parameters strictly with `weights_only=True`.

| Name | Direct upstream link | Training target | Published MAESTRO v3 onset F1 | Published MAPS onset F1 |
|---|---|---|---:|---:|
| noext | [V2 No Ext](https://drive.google.com/file/d/1LKDJE7Pf4jGbpVeLE8Onxn9KhWVLCRjb/view) | Augmented, fine-tuned for key releases | .9833 | .9220 |
| aug | [V2 Aug](https://drive.google.com/file/d/1Hg5ua8vYdtg1Y-MnXD0mLyhRK9Srd7hm/view) | Augmented, pedal-extended | .9840 | .9219 |
| base | [V2](https://drive.google.com/file/d/1pxGpO8eCdFxMRrXi_YUh7_uC0Ae26coB/view) | Pedal-extended | .9832 | .8849 |

The [author's table](https://github.com/Yujia-Yan/Transkun#model-cards) distinguishes key-release and pedal-extended references and warns about ad hoc MAPS timing alignment. The tiny published onset differences between augmented checkpoints give little reason to favor either on phone recordings. See [local results](experiments.md). We compared all 184 state dict tensors from the GitHub bundled noext checkpoint with its model card counterpart using `torch.equal`. All were equal despite different serialized file hashes. Setup uses the GitHub file to avoid a redundant download.

## Inference and decoding

- CPU float32 with six Torch threads by default. The CLI and web app provide mono PCM16 WAV. Worker accepts a JSON file containing a shared `config` plus `jobs`, each with an `audio` path and `output` path. One model is loaded per batch. The `seconds` field times the transcription call. `peak_rss_bytes` is a process high-water mark across the batch, including imports. PyTorch 2.8 emits benign upstream gradient-checkpoint warnings during inference. No training or backward pass occurs.
- [Reference transcribe](https://github.com/Yujia-Yan/Transkun/blob/c5cb8370e17b4a1650b5971ba87ee4b0d208e5b6/transkun/transcribe.py) uses [ModelTransformer.transcribe](https://github.com/Yujia-Yan/Transkun/blob/c5cb8370e17b4a1650b5971ba87ee4b0d208e5b6/transkun/ModelTransformer.py#L730) with full-segment decoding. Keep `hop` below `segment`. Both are seconds. Large segments increase memory quadratically. `merge_incomplete` joins incomplete segments using upstream boundary logic. The wrapper fixes `discardSecondHalf=False` like the CLI. That upstream branch appears to compare frame indices to a sample count. Velocity is hardcoded to Hamming mode in this call.
- The semi-CRF chooses a global interval sequence per pitch inside each segment with Viterbi. There is no upstream onset-confidence threshold. Our optional `interval_bias` adds a scalar to the 88 note interval scores before decoding, leaving skip and pedal scores alone. Zero preserves upstream behavior. A positive bias favors additional events and can encourage splitting. This is an experiment, not a calibrated probability.
- `raw_events` preserves the exact decoded events returned by Transkun, including negative pedal IDs (-64, -67), velocities and boundary flags. Dense score tensors are transient. Exportable `notes` includes only positive pitches and positive-duration events inside the clip. It clips ends to the audio duration and maps zero velocity to one to avoid MIDI note-off semantics. Since pedal controls are absent from the common playback track, noext may sound short even with good onset recall. A fair test of key releases needs a human reference with pedal controls separate.
- All adapter inputs to cache invalidation live alongside the worker. Keep `assets.json`, `options.json` and `uv.lock` current. Setup and the shared worker preflight require the pinned upstream commit and a clean working tree. Preserve any local changes separately before restoring the pin. Use `test_options.py` to verify config validation without inference.

## Related research

The [2026 phase-based extension](https://ismir2026program.ismir.net/poster_225.html) studies piano in ensembles and reports uncertainty about small improvements. The [PianoPoet project](https://zzaudio.github.io/pianopoet-demopage/) targets unified transcription and rendering and reports gains among generative approaches. Neither comparison establishes an advantage on solo phone recordings. Prioritize testing the two augmented Transkun checkpoints on the same real excerpts first.
