import subprocess

from lab.workers import verify_upstream, verify_weights

for tool in ("ffmpeg", "ffprobe"):
    subprocess.run([tool, "-version"], stdout=subprocess.DEVNULL, check=True)
print("Audio tools available")
verify_upstream("kasper")
print("Kasper code verified")
try:
    verify_weights("kasper")
    print("Kasper weights verified")
except RuntimeError:
    print("Open Settings to set up Kasper.")
