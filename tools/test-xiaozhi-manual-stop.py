"""Exercise the upstream stop handler and its ASR queue drain without providers."""

import ast
import asyncio
from pathlib import Path
from queue import Queue
import sys
from types import SimpleNamespace


def method(path, name, environment):
    tree = ast.parse(Path(path).read_text(encoding="utf-8"))
    function = next(
        node for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name
    )
    module = ast.Module(
        body=ast.parse("from __future__ import annotations").body + [function],
        type_ignores=[],
    )
    namespace = dict(environment)
    exec(compile(module, path, "exec"), namespace)
    return namespace[name]


async def main(original_path, patched_path, worker_path):
    interface = SimpleNamespace(STREAM="stream")
    original = method(original_path, "handle", {"InterfaceType": interface})
    patched = method(patched_path, "handle", {"InterfaceType": interface})
    scheduled = []
    flush = method(worker_path, "flush_pending_voice_stop", {
        "InterfaceType": interface,
        "asyncio": SimpleNamespace(
            run_coroutine_threadsafe=lambda coroutine, _: scheduled.append(coroutine),
        ),
    })
    calls = []

    async def finish(conn, frames):
        calls.append(list(frames))

    async def finish_stream():
        calls.append("stream ended")

    def fixture(kind="local"):
        conn = SimpleNamespace(
            asr=SimpleNamespace(interface_type=kind, handle_voice_stop=finish, _send_stop_request=finish_stream),
            asr_audio=[], asr_audio_queue=Queue(), loop=asyncio.get_running_loop(),
            _pending_voice_stop=False, client_voice_stop=False,
        )
        conn.asr_audio_queue.put(b"last frame")
        conn.reset_audio_states = conn.asr_audio.clear
        conn.mark_pending_voice_stop = lambda: setattr(conn, "_pending_voice_stop", True)
        return conn

    stop = {"state": "stop"}
    before = fixture()
    await original(None, before, stop)
    assert not before._pending_voice_stop and not calls, "The upstream race was not reproduced"

    for kind in ("local", "stream"):
        conn = fixture(kind)
        await patched(None, conn, stop)
        await patched(None, conn, stop)
        assert conn._pending_voice_stop
        flush(conn)
        assert not scheduled, "Stop ran before the last frame was consumed"
        conn.asr_audio.append(conn.asr_audio_queue.get_nowait())
        flush(conn)
        flush(conn)
        assert conn.client_voice_stop and len(scheduled) == 1, "A turn must finalize exactly once"
        await scheduled.pop()

    assert calls == [[b"last frame"], "stream ended"], calls
    print("PASS: reproduced premature stop; fixed batch/stream ASR including duplicate stop")


if __name__ == "__main__":
    asyncio.run(main(*sys.argv[1:]))
