# FFmpeg 7.1.1

Copyright (c) 2000–2025 the FFmpeg developers.
Afterkey invokes the standalone [FFmpeg](https://ffmpeg.org/) executable
for audio conversion via files and pipes. FFmpeg includes its own libraries
statically. Afterkey does not link to those libraries.

FFmpeg and its libraries in this build are covered by the GNU Lesser General
Public License version 2.1 or later, without warranty. See COPYING.LGPLv2.1,
LICENSE.md and Components.txt. This software is based in part on the work
of the Independent JPEG Group. We made no changes to FFmpeg's IJG files
or other upstream source. The Afterkey build script is under the MIT license
in Afterkey-MIT.txt.

## Corresponding source and rebuild

The companion **FFmpeg-7.1.1-source.zip** contains the complete original
[release tarball](https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz),
renamed to ffmpeg.tar.xz, plus the build script, license notices and
the original build's version, compiler and configuration in version.txt.
Distributors should offer the ZIP alongside the DMG on the same download
page and keep both available together.

On Apple Silicon with Xcode command line tools, extract the ZIP into an
empty directory and run these commands there. No checkout, network or
Afterkey credentials are needed.

```sh
mkdir -p .build
cp ffmpeg.tar.xz .build/
bash build-audio --offline
.build/ffmpeg-7.1.1/ffmpeg -version
.build/ffmpeg-7.1.1/ffmpeg -L
```

The script verifies SHA-256 before extraction, sets the deployment target
to macOS 15 and gives the exact configure and make commands. It disables
network support and external library autodetection. GPL, nonfree and
version 3 options are off. To modify and relink the tool, edit the extracted
source under `.build/ffmpeg-7.1.1` and run `make -j8 ffmpeg` there.
Running the script again replaces that directory. The rebuilt executable
can run independently. Afterkey signs its copy during packaging, so its
signature and final byte hash will differ from your local build.

## For distributors

Check [upstream security fixes](https://ffmpeg.org/security.html) before
shipping. This pin predates fixes in 7.1.2. Evaluate the
[current 7.1 patch release](https://ffmpeg.org/download.html), verify its
signature, update the pin and rebuild and test before public distribution.
Recheck the compiler dependency lists for additional notices whenever the
source or configuration changes. Review the [FFmpeg legal checklist](https://ffmpeg.org/legal.html)
and codec patent questions in the territories where you distribute.
Keep FFmpeg attribution and source access on download pages. Preserve
modification and reverse engineering rights under the LGPL in any terms
you apply to the distribution.
