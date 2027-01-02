"""Build the separate FFmpeg executable and stage its corresponding source."""

import os
import re
import subprocess
import zipfile
from pathlib import Path

VERSION = "7.1.6"
BUILD = Path("mac/.build")
ARCHIVE = BUILD / f"ffmpeg-{VERSION}.tar.xz"
SOURCE = BUILD / f"ffmpeg-{VERSION}"


def component_notices():
    """Preserve additional license blocks in this configuration's .d inputs.

    Re-audit on source/configuration changes, including assembly and headers.
    Keep the complete upstream sources in the accompanying archive.
    """
    files = """
        libavcodec/aacsbr_fixed.c libavcodec/aarch64/fdctdsp_neon.S
        libavcodec/faandct.c libavcodec/jfdctfst.c libavcodec/jfdctint_template.c
        libavcodec/jrevdct.c libavformat/oggdec.c libavformat/oggdec.h
        libavformat/oggparseogm.c libavformat/oggparsespeex.c
        libavformat/oggparsetheora.c libavformat/oggparsevorbis.c
        libavutil/adler32.c libavutil/avsscanf.c libavutil/fixed_dsp.c
        libavutil/fixed_dsp.h libavutil/libm.h libavutil/mathematics.c
        libavutil/softfloat_tables.h libavutil/uuid.c
    """
    notices = []
    for name in files.split():
        comments = re.findall(r"/\*.*?\*/", (SOURCE / name).read_text(), re.DOTALL)
        blocks = [
            b for b in comments if re.search(r"copyright|permission", b, re.IGNORECASE)
        ]
        if not any("permission" in b.lower() for b in blocks):
            raise ValueError(f"Review FFmpeg component license in {name}")
        notices.append("\n".join([name, *blocks]))
    return "\n\n".join(notices) + "\n"


def prepare_ffmpeg(output_dir: Path) -> Path:
    """Run from checkout root. A missing or corrupt tarball fails offline."""
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": os.environ["HOME"]}
    subprocess.run(["./mac/build-audio", "--offline"], check=True, env=env)
    binary = SOURCE / "ffmpeg"
    version = subprocess.check_output([binary, "-version"], text=True)
    license_text = subprocess.check_output(
        [binary, "-L"], text=True, stderr=subprocess.PIPE
    )
    if (
        not version.startswith(f"ffmpeg version {VERSION} ")
        or "GNU Lesser General Public" not in license_text
        or "version 2.1" not in license_text
        or re.search(r"--enable-(gpl|nonfree|version3)", version)
        or os.environ["HOME"] in version
    ):
        raise ValueError(
            "Unexpected FFmpeg configuration. Review ffmpeg -version and -L."
        )

    path = output_dir / f"FFmpeg-{VERSION}-source.zip"
    with zipfile.ZipFile(path, "x") as archive:
        archive.write(ARCHIVE, ARCHIVE.name)
        archive.write("mac/build-audio", "build-audio")
        archive.write("mac/ffmpeg.md", "README.md")
        archive.write("LICENSE", "Afterkey-MIT.txt")
        for name in ("LICENSE.md", "COPYING.LGPLv2.1"):
            archive.write(SOURCE / name, name)
        archive.writestr("version.txt", version)
        archive.writestr("Components.txt", component_notices())
    return path
