# Redistribution review

**Blocked.** Keep builds private, including beta copies and notarization
uploads, pending clearance. Local package tests check files and signatures.
They cannot establish rights. Keep written permissions and review records
outside Git and release artifacts.

## Kasper clearance

The [pinned source](https://github.com/kasper0406/audio-to-midi/tree/c0c014d4bdaf9e30be8c53671386aefab2c9cb92)
has no license file or license field in the Rust manifest. No grant for the
[v0.7.0 ensemble](https://github.com/kasper0406/audio-to-midi/releases/tag/v0.7.0)
was identified in the checkpoint archive or release notes.
[Public GitHub access](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)
alone does not clear redistribution.

Obtain written permission from authorized rights holders for both uses.

1. Compile, combine with the Afterkey bridge and distribute the Rust code
   in `rust-plugins/src/common.rs` and `distractor.rs` as part of
   `libafterkey_kasper.dylib`, including WAV reading, stitching and decoding.
   Pin the commit in [assets.json](../adapters/kasper/assets.json).
2. Use the upstream export code and checkpoint
   `Audio2Midi_JaxCheckpoint_v0.7.0_Ensemble.tgz` to reproduce, convert,
   compile and distribute both model graphs and weights (s42 and s137,
   Core ML FP16, compiled .mlmodelc). Identify the checkpoint by the archive
   digest in assets.json and the tensor hashes in [package.py](package.py).

Confirm the grant permits Apple notarization, signed installer distribution
via GitHub Releases, worldwide downloads and end-user use, including any
planned commercial use, betas and updates. Ask which credits, license texts,
source offers or downstream conditions apply. Verify provenance and coverage
of contributor and third-party rights. In particular, the pinned training
recipe lists [MAESTRO](https://magenta.tensorflow.org/datasets/maestro)
(CC BY-NC-SA 4.0) and other datasets. Review their implications separately.
The dataset license alone does not determine the terms for the weights.

Replace the warning in [Notices.md](Notices.md) with the actual approved
credits and terms. Include any required license or source files, review
the final bundle, then follow [the release runbook](Beta.md). Recheck
clearance for changes to inputs, terms or distribution channels.

## Other shipped material

- **Salamander.** [The pinned README](https://github.com/Tonejs/audio/tree/efd8296360f9526e379bfbe5c1698ff54d6a1d34/salamander)
  identifies Alexander Holm and CC BY 3.0. Its heading and changelog
  mention different versions. Use the title and source link in Notices.md
  without asserting a particular version. [Section 4](https://creativecommons.org/licenses/by/3.0/legalcode.en)
  permits the license URI in place of a copy. Preserve attribution, links,
  changes and notices. Avoid additional restrictions on the samples.
  Repeat the credit with public audio demos. The MP3s match lab/samples.json.
- **Rust.** [Cargo tree](https://doc.rust-lang.org/cargo/commands/cargo-tree.html)
  selects normal and build dependencies for the host, including macros.
  [licenses.py](licenses.py) checks local archive hashes against Cargo.lock
  and collects their license files, credits and notices offline. The current
  30 crate versions offer MIT, with Unicode-3.0 additionally required by
  unicode-ident. The toolchain's COPYRIGHT-library.html covers the standard
  library. Install the matching rust-docs component if missing. On changes,
  review the graph, source headers, additional licenses and generated files
  again. License expression checks alone cannot detect all obligations.
- **FFmpeg.** Follow [ffmpeg.md](ffmpeg.md). Supply the corresponding source
  ZIP with each DMG, retain access, and review configuration, applicable
  codec rights and any product terms for each distribution.
- **App.** The Swift manifests use local targets and macOS frameworks.
  Include Afterkey’s MIT notice and verify rights to the icon and any
  screenshots separately. Inspect the tag's full tracked tree before release,
  including GitHub's automatic source archives. The native app excludes
  the lab, Python workers, Transkun, alternate sound banks and training data.
