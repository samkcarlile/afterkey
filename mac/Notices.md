# Afterkey software and sample credits

Afterkey’s original source code is licensed under MIT. See Afterkey-MIT.txt.
Artwork, screenshots and third-party components are excluded from that grant.

## Kasper Audio-to-Midi by kasper0406

[Upstream source](https://github.com/kasper0406/audio-to-midi/tree/c0c014d4bdaf9e30be8c53671386aefab2c9cb92)
and [v0.7.0 ensemble](https://github.com/kasper0406/audio-to-midi/releases/tag/v0.7.0).
See kasper.json for source and checkpoint identifiers. The Rust bridge
includes the upstream WAV reader, stitching and decoding code. Both model
members (s42 and s137) have been converted to Core ML and compiled for macOS.

**Local use only. Redistribution permission for the decoder and converted
models has not been established. Do not share this build.**

## Rust dependencies

See Rust/Crates.txt for the build's crate versions, copyrights and terms,
including the Unicode license for unicode-ident. Rust/COPYRIGHT-library.html
contains the standard library notices. Cargo.lock also lists development
and other target dependencies.

## Salamander Grand Piano by Alexander Holm

[Creative Commons Attribution 3.0 Unported](https://creativecommons.org/licenses/by/3.0/).
[Source and credits via Tone.js](https://github.com/Tonejs/audio/tree/efd8296360f9526e379bfbe5c1698ff54d6a1d34/salamander).
The source README names V2 and credits Markus Fiedler for a retuned
version in its V3 changelog. Afterkey includes 30 MP3s, renamed by MIDI
key with unchanged audio. Piano previews trim, transpose and mix the samples.
Retain attribution and the license link when sharing sample-based audio.
MIDI files contain note data without sample audio.

## FFmpeg 7.1.1

Copyright (c) 2000–2025 the FFmpeg developers. GNU LGPL 2.1 or later.
See FFmpeg/README.md, FFmpeg/Components.txt and FFmpeg/COPYING.LGPLv2.1.
The companion FFmpeg-7.1.1-source.zip contains the unmodified source
and build instructions.
