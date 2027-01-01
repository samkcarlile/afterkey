"""Owned API. Run with the checkout interpreter as python -m mac.service PORT."""

import asyncio
import sys

import uvicorn

from lab.api import app, jobs
from lab.locations import PACKAGED
from lab.samples import ROOT

if PACKAGED:
    from fastapi.staticfiles import StaticFiles

    app.mount("/", StaticFiles(directory=ROOT / "web", html=True))


async def main():
    server = uvicorn.Server(
        uvicorn.Config(app, host="127.0.0.1", port=int(sys.argv[1]), access_log=False)
    )
    loop = asyncio.get_running_loop()

    def drain():
        # The browser may have submitted work even if the native queue is idle.
        with jobs.lock:
            busy = bool(jobs.active)
        if busy or server.server_state.tasks:
            loop.call_later(0.25, drain)
        else:
            server.should_exit = True

    def disconnected():
        # The app closes its private pipe on quit. A crash also delivers EOF.
        loop.remove_reader(sys.stdin)
        drain()

    loop.add_reader(sys.stdin, disconnected)
    await server.serve()


if __name__ == "__main__":
    asyncio.run(main())
