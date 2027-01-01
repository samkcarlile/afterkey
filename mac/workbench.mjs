// The Vite CLI does not read a noninteractive stdin. Watch Keyframe's pipe
// explicitly, including when the menu bar app crashes during startup.
process.stdin.once("end", () => process.kill(process.pid, "SIGTERM"));
process.stdin.resume();
await import("../web/node_modules/vite/bin/vite.js");
