"""Tests for the plugin's pushed events, against small WebSocket servers.

The plugin may push {"event": ...} frames (no "status" key) to a connection
that subscribed with the "subscribeEvents" command. The client must act on them
promptly, also while idle, and never read one as a command's reply.
"""

import asyncio
import json
from contextlib import asynccontextmanager

import pytest
from fastmcp.exceptions import ToolError
from websockets.asyncio.server import serve

from src.client import MuseScoreClient

RESTART = {"event": "restart", "reason": "dialog"}


@asynccontextmanager
async def plugin(handler):
    async with serve(handler, "127.0.0.1", 0) as server:
        yield next(iter(server.sockets)).getsockname()[1]


def ok(result):
    return json.dumps({"status": "success", "result": result})


def scripted(on_command, received):
    """Build a plugin handler: it answers subscribeEvents, `on_command` the rest."""

    async def handler(ws):
        async for message in ws:
            command = json.loads(message)
            received.append(command)
            if command["action"] == "subscribeEvents":
                await ws.send(ok({"subscribed": True}))
            else:
                await on_command(ws, command)

    return handler


def test_the_client_subscribes_before_its_first_command():
    received = []

    async def answer(ws, command):
        await ws.send(ok({"ok": command["action"]}))

    async def scenario():
        async with plugin(scripted(answer, received)) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            assert await client.request("ping") == {"ok": "ping"}
            await client.close()
        assert [c["action"] for c in received] == ["subscribeEvents", "ping"]
        subscription = received[0]["params"]
        assert subscription["events"] == ["restart"]
        assert subscription["client"] == "mcp-musescore-python"
        assert isinstance(subscription["pid"], int)

    asyncio.run(scenario())


def test_an_old_plugin_without_subscribeEvents_still_works():
    received = []

    async def old_plugin(ws):
        async for message in ws:
            command = json.loads(message)
            received.append(command["action"])
            if command["action"] == "subscribeEvents":
                await ws.send(
                    json.dumps({"status": "error", "message": "Unknown command"})
                )
            else:
                await ws.send(ok({"ok": True}))

    async def scenario():
        async with plugin(old_plugin) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            assert await client.request("ping") == {"ok": True}
            assert await client.request("ping") == {"ok": True}
            await client.close()
        assert received == ["subscribeEvents", "ping", "ping"]

    asyncio.run(scenario())


def test_an_event_while_idle_reaches_its_handler_promptly():
    received = []
    sockets = []

    async def answer(ws, command):
        await ws.send(ok({}))

    inner = scripted(answer, received)

    async def handler(ws):
        sockets.append(ws)
        await inner(ws)

    async def scenario():
        async with plugin(handler) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            seen = asyncio.Event()
            frames = []

            def on_restart(frame):
                frames.append(frame)
                seen.set()

            client.on_event("restart", on_restart)
            await client.connect()
            await sockets[0].send(json.dumps(RESTART))
            await asyncio.wait_for(seen.wait(), 2)
            await client.close()
        assert frames == [RESTART]

    asyncio.run(scenario())


def test_an_async_handler_is_run_as_a_task():
    sockets = []

    async def answer(ws, command):
        await ws.send(ok({}))

    inner = scripted(answer, [])

    async def handler(ws):
        sockets.append(ws)
        await inner(ws)

    async def scenario():
        async with plugin(handler) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            seen = asyncio.Event()

            async def on_restart(frame):
                await asyncio.sleep(0)
                seen.set()

            client.on_event("restart", on_restart)
            await client.connect()
            await sockets[0].send(json.dumps(RESTART))
            await asyncio.wait_for(seen.wait(), 2)
            await client.close()

    asyncio.run(scenario())


def test_an_event_before_a_reply_is_not_taken_for_the_reply():
    received = []

    async def event_then_reply(ws, command):
        await ws.send(json.dumps(RESTART))
        await ws.send(ok({"for": command["action"]}))

    async def scenario():
        async with plugin(scripted(event_then_reply, received)) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            frames = []
            client.on_event("restart", frames.append)
            assert await client.request("first") == {"for": "first"}
            assert await client.request("second") == {"for": "second"}
            await client.close()
        assert frames == [RESTART, RESTART]

    asyncio.run(scenario())


def test_an_event_between_two_commands_does_not_disturb_the_second():
    received = []

    async def answer(ws, command):
        await ws.send(ok({"for": command["action"]}))
        if command["action"] == "first":
            await ws.send(json.dumps(RESTART))

    async def scenario():
        async with plugin(scripted(answer, received)) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            frames = []
            seen = asyncio.Event()
            def on_restart(f):
                frames.append(f)
                seen.set()

            client.on_event("restart", on_restart)
            assert await client.request("first") == {"for": "first"}
            await asyncio.wait_for(seen.wait(), 2)
            assert await client.request("second") == {"for": "second"}
            await client.close()
        assert frames == [RESTART]

    asyncio.run(scenario())


def test_replies_keep_their_order_with_events_mixed_in():
    async def answer(ws, command):
        await ws.send(json.dumps({"event": "other"}))
        await ws.send(ok({"n": command["params"]["n"]}))
        await ws.send(json.dumps(RESTART))

    async def scenario():
        async with plugin(scripted(answer, [])) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            client.on_event("restart", lambda f: None)
            results = await asyncio.gather(
                *(client.request("count", {"n": n}) for n in range(5))
            )
            await client.close()
        assert results == [{"n": n} for n in range(5)]

    asyncio.run(scenario())


def test_unknown_events_and_failing_handlers_are_ignored():
    sockets = []

    async def answer(ws, command):
        await ws.send(ok({"ok": True}))

    inner = scripted(answer, [])

    async def handler(ws):
        sockets.append(ws)
        await inner(ws)

    async def scenario():
        async with plugin(handler) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            seen = asyncio.Event()

            def broken(frame):
                raise RuntimeError("boom")

            client.on_event("restart", broken)
            client.on_event("restart", lambda f: seen.set())
            await client.connect()
            await sockets[0].send(json.dumps({"event": "hello"}))
            await sockets[0].send(json.dumps({"event": 5}))
            await sockets[0].send(json.dumps(RESTART))
            await asyncio.wait_for(seen.wait(), 2)
            # The reader survived all of it
            assert await client.request("ping") == {"ok": True}
            await client.close()

    asyncio.run(scenario())


def test_a_connection_lost_while_idle_reconnects_and_resubscribes():
    received = []
    sockets = []

    async def answer(ws, command):
        await ws.send(ok({"ok": True}))

    inner = scripted(answer, received)

    async def handler(ws):
        sockets.append(ws)
        await inner(ws)

    async def scenario():
        async with plugin(handler) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
            await client.connect()
            await sockets[0].close()
            await asyncio.sleep(0.2)
            assert not client.connected
            assert await client.request("ping") == {"ok": True}
            await client.close()
        assert [c["action"] for c in received] == [
            "subscribeEvents",
            "subscribeEvents",
            "ping",
        ]

    asyncio.run(scenario())


def test_a_timeout_still_drops_the_socket_and_a_late_reply_is_not_reused():
    async def slow_then_fast(ws, command):
        if command["action"] == "slow":
            await asyncio.sleep(0.4)
        await ws.send(ok({"for": command["action"]}))

    async def scenario():
        async with plugin(scripted(slow_then_fast, [])) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=0.2)
            with pytest.raises(ToolError, match="did not answer"):
                await client.request("slow")
            assert client.websocket is None
            client.timeout = 5
            assert await client.request("fast") == {"for": "fast"}
            await client.close()

    asyncio.run(scenario())


def test_close_stops_the_reader_and_the_client_works_on_another_loop():
    async def answer(ws, command):
        await ws.send(ok({"ok": True}))

    async def first(port):
        client = MuseScoreClient(host="127.0.0.1", port=port, timeout=5)
        await client.request("ping")
        return client

    async def second(client):
        # The first loop is gone; the old socket and reader are unusable.
        assert await client.request("ping") == {"ok": True}
        await client.close()
        assert client.websocket is None
        assert client._reader is None

    async def scenario_server(run):
        async with plugin(scripted(answer, [])) as port:
            return await run(port)

    # One server per loop, same port is not needed: only the uri changes.
    holder = {}

    async def a():
        async with plugin(scripted(answer, [])) as port:
            holder["client"] = await first(port)

    asyncio.run(a())

    async def b():
        async with plugin(scripted(answer, [])) as port:
            holder["client"].uri = f"ws://127.0.0.1:{port}"
            await second(holder["client"])

    asyncio.run(b())


def test_closing_the_client_wakes_a_waiting_command():
    async def never(ws, command):
        await asyncio.sleep(1)

    async def scenario():
        async with plugin(scripted(never, [])) as port:
            client = MuseScoreClient(host="127.0.0.1", port=port, timeout=30)
            await client.connect()
            waiting = asyncio.create_task(client.send_command("hang"))
            await asyncio.sleep(0.1)
            await client.close()
            reply = await asyncio.wait_for(waiting, 2)
            assert "error" in reply

    asyncio.run(scenario())
