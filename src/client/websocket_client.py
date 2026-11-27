"""WebSocket client for the MuseScore plugin.

The plugin runs a WebSocket server inside MuseScore. The client sends it JSON
commands ({"action": ..., "params": {...}}) and reads its JSON replies.

A background reader task owns the socket's receive side. Every frame with a
"status" key is a reply and goes to the command that is waiting for it. A frame
with an "event" key and no "status" key is an unsolicited event the plugin
pushed (e.g. {"event": "restart", "reason": "dialog"}): it goes to the handlers
registered with MuseScoreClient.on_event, whether or not a command is running.
The plugin only pushes events to connections that opted in, which the client
does after every (re)connect with the "subscribeEvents" command.
"""

import asyncio
import inspect
import json
import logging
import os
from typing import Any, Awaitable, Callable, Dict, List, Optional, Set

import websockets
from fastmcp.exceptions import ToolError

logger = logging.getLogger("MuseScoreMCP.Client")

DEFAULT_TIMEOUT = 60.0
"""Seconds to wait for the plugin's reply; MUSESCORE_TIMEOUT overrides it."""

NOT_CONNECTED = (
    "Not connected to MuseScore. Open MuseScore with a score and start the "
    "plugin from Plugins → MuseScore API Server, then try again."
)
"""The error when the plugin's server cannot be reached."""

EVENTS = ("restart",)
"""The plugin events the client subscribes to after connecting."""

EventHandler = Callable[[Dict[str, Any]], Optional[Awaitable[Any]]]
"""A callback for a plugin event: gets the event frame, may be async."""


def unwrap_result(response: dict) -> dict:
    """Return the plugin's result payload, or raise ToolError on an error.

    The plugin replies {"status": "success", "result": {...}}; handler errors
    arrive either as {"status": "error", "message": ...} or as result.error.

    Args:
        response (dict): The plugin's reply, as returned by
            MuseScoreClient.send_command.

    Returns:
        result (dict): The "result" part of a successful reply.

    Raises:
        ToolError: If the reply reports an error, or has no result dictionary.
    """
    if response.get("status") == "error" or "error" in response:
        structured = response.get("error")
        if isinstance(structured, dict):
            raise ToolError(structured.get("message") or str(structured))
        raise ToolError(
            response.get("message")
            or response.get("error")
            or "MuseScore error"
        )
    result = response.get("result")
    if not isinstance(result, dict) or "error" in result:
        message = (
            result.get("error")
            if isinstance(result, dict)
            else "Unexpected plugin response"
        )
        raise ToolError(message)
    return result


class MuseScoreClient:
    """A connection to the MuseScore plugin's WebSocket server.

    The client connects on first use and sends one command at a time. When a
    command cannot be sent on a stale connection (for example after MuseScore
    was restarted), it reconnects and sends it once more. A command that was
    sent is never sent again, so a lost reply cannot apply it twice.

    A background task reads the socket, so events the plugin pushes (see the
    module docstring) are handled promptly even while no command is running,
    and are never mistaken for a command's reply.

    Attributes:
        uri (str): The plugin's WebSocket address, e.g. "ws://localhost:8765".
        websocket (Optional[ClientConnection]): The open connection, or None
            when not connected.
        timeout (float): Seconds to wait for the plugin's reply.

    Example:
        >>> client = MuseScoreClient()
        >>> client.uri
        'ws://localhost:8765'
        >>> client.websocket is None
        True
    """

    def __init__(
        self,
        host: str = "localhost",
        port: int = 8765,
        timeout: Optional[float] = None,
    ) -> None:
        """Prepare a client for the plugin; it connects on first use.

        Args:
            host (str): The host the plugin's server listens on.
            port (int): The port the plugin's server listens on.
            timeout (Optional[float]): Seconds to wait for a reply. Defaults to
                $MUSESCORE_TIMEOUT, or DEFAULT_TIMEOUT when that is not set.
        """
        self.uri = f"ws://{host}:{port}"
        self.websocket = None
        self.timeout = (
            timeout
            if timeout is not None
            else float(os.environ.get("MUSESCORE_TIMEOUT", DEFAULT_TIMEOUT))
        )
        self._lock: Optional[asyncio.Lock] = None
        self._lock_loop: Optional[asyncio.AbstractEventLoop] = None
        # The reader task and the queue of replies it fills belong to one
        # connection on one event loop.
        self._reader: Optional[asyncio.Task] = None
        self._reader_loop: Optional[asyncio.AbstractEventLoop] = None
        self._reader_socket = None
        self._replies: Optional[asyncio.Queue] = None
        self._connect_error: Optional[str] = None
        self._handlers: Dict[str, List[EventHandler]] = {}
        self._handler_tasks: Set[asyncio.Future] = set()

    def _command_lock(self) -> asyncio.Lock:
        """Return the lock that lets one command at a time use the socket.

        The plugin answers commands in order on one connection, so a second
        command must wait until the first one's reply has been read. The lock is
        made per event loop, because the client outlives a single loop in the
        tests.

        Returns:
            lock (asyncio.Lock): The lock for the running event loop.
        """
        loop = asyncio.get_running_loop()
        if self._lock is None or self._lock_loop is not loop:
            self._lock = asyncio.Lock()
            self._lock_loop = loop
        return self._lock

    def _adopt_loop(self) -> None:
        """Forget a connection that belongs to another (finished) event loop.

        The client outlives a single loop in the tests. A socket and reader
        task of an earlier loop can no longer be used or awaited, so they are
        dropped without waiting for them.
        """
        loop = asyncio.get_running_loop()
        if self._reader_loop is not None and self._reader_loop is not loop:
            if self._reader is not None:
                try:
                    self._reader.cancel()
                except RuntimeError:  # its loop is already closed
                    pass
            self._reader = None
            self._replies = None
            self.websocket = None
            self._reader_socket = None
            self._reader_loop = None

    @property
    def connected(self) -> bool:
        """Whether a connection to the plugin is open right now."""
        return (
            self.websocket is not None
            and self._reader is not None
            and not self._reader.done()
        )

    def on_event(self, name: str, callback: EventHandler) -> None:
        """Call `callback` whenever the plugin pushes the event `name`.

        The callback gets the event frame (e.g. {"event": "restart", "reason":
        "dialog"}) and runs on the reader task's loop: a plain function must
        not block, and a coroutine function is run as a task. An exception in
        a callback is logged and never stops the reader. Handlers stay
        registered across reconnects.

        Args:
            name (str): The event name, e.g. "restart".
            callback (EventHandler): The function or coroutine function to call.
        """
        self._handlers.setdefault(name, []).append(callback)

    def off_event(self, name: str, callback: EventHandler) -> None:
        """Stop calling `callback` for the event `name`, if it was registered.

        Args:
            name (str): The event name the callback was registered for.
            callback (EventHandler): The callback to remove.
        """
        handlers = self._handlers.get(name, [])
        if callback in handlers:
            handlers.remove(callback)

    def _dispatch_event(self, frame: Dict[str, Any]) -> None:
        """Hand an event frame to its handlers; unknown events are ignored.

        Args:
            frame (Dict[str, Any]): The event frame the plugin pushed.
        """
        name = frame.get("event")
        handlers = list(self._handlers.get(name, [])) if isinstance(name, str) else []
        if not handlers:
            logger.info(f"Ignoring plugin event with no handler: {frame}")
            return
        for callback in handlers:
            try:
                result = callback(frame)
                if inspect.isawaitable(result):
                    task = asyncio.ensure_future(result)
                    self._handler_tasks.add(task)
                    task.add_done_callback(self._handler_done)
            except Exception:
                logger.exception(f"Handler for plugin event {name!r} failed")

    def _handler_done(self, task: asyncio.Future) -> None:
        """Forget a finished event handler task and log its failure, if any."""
        self._handler_tasks.discard(task)
        if not task.cancelled() and task.exception() is not None:
            logger.error(
                "Async handler for a plugin event failed",
                exc_info=task.exception(),
            )

    async def _read_frames(self, websocket, replies: asyncio.Queue) -> None:
        """Read the socket until it closes, routing each frame.

        Reply frames (and anything that is not an event) go to the queue the
        waiting command reads, as ("frame", dict) or ("raw", str) for text that
        is not JSON. Event frames go to the registered handlers. When the
        connection ends, ("closed", exception) is queued and the client
        forgets the socket, so the next command reconnects.

        Args:
            websocket: The connection to read.
            replies (asyncio.Queue): The queue of this connection's replies.
        """
        try:
            while True:
                raw = await websocket.recv()
                try:
                    frame = json.loads(raw)
                except ValueError:
                    replies.put_nowait(("raw", raw))
                    continue
                if (
                    isinstance(frame, dict)
                    and "event" in frame
                    and "status" not in frame
                ):
                    self._dispatch_event(frame)
                else:
                    replies.put_nowait(("frame", frame))
        except asyncio.CancelledError:
            raise
        except Exception as e:
            if self.websocket is websocket:
                self.websocket = None
            replies.put_nowait(("closed", e))

    async def _stop_reader(self) -> None:
        """Cancel the reader task and wait until it has ended.

        A command still waiting for its reply is woken with a "closed" result,
        so that closing the client from another task never leaves it waiting
        for the whole timeout.
        """
        reader, self._reader = self._reader, None
        replies, self._replies = self._replies, None
        if replies is not None:
            replies.put_nowait(("closed", ConnectionError("connection closed")))
        if reader is not None and reader is not asyncio.current_task():
            reader.cancel()
            try:
                await reader
            except BaseException:
                pass

    async def connect(self) -> bool:
        """Connect to the plugin's WebSocket server.

        Does nothing when the connection is already open. A failed connection
        is logged, not raised. After connecting, the client subscribes to the
        plugin's events (see the module docstring).

        Returns:
            connected (bool): True if the connection was made, False if not.
        """
        async with self._command_lock():
            self._adopt_loop()
            if self.connected:
                return True
            return await self._connect()

    async def _connect(self) -> bool:
        """Open a fresh connection and subscribe to events; the caller holds the lock.

        Returns:
            connected (bool): True if the connection was made, False if not.
        """
        self._adopt_loop()
        await self._reset_socket()
        self._connect_error = None
        try:
            # Score analyses of large scores can exceed the 1 MiB default frame limit.
            websocket = await websockets.connect(self.uri, max_size=None)
        except Exception as e:
            logger.error(f"Failed to connect to MuseScore API: {str(e)}")
            return False
        replies: asyncio.Queue = asyncio.Queue()
        self.websocket = websocket
        self._replies = replies
        self._reader_loop = asyncio.get_running_loop()
        self._reader_socket = websocket
        self._reader = asyncio.create_task(self._read_frames(websocket, replies))
        logger.info(f"Connected to MuseScore API at {self.uri}")
        return await self._subscribe(websocket, replies)

    async def _subscribe(self, websocket, replies: asyncio.Queue) -> bool:
        """Ask the plugin to push events to this connection.

        This is a normal command and reply, sent before anything else on the
        connection. A plugin that does not know it (an older one) answers with
        an error, and the connection carries on without events. Only a lost or
        unanswered subscription fails the connection, because its late reply
        would be read as the next command's reply.

        Args:
            websocket: The connection just opened.
            replies (asyncio.Queue): The queue of its replies.

        Returns:
            ok (bool): False if the connection was dropped, True otherwise.
        """
        command = {
            "action": "subscribeEvents",
            "params": {
                "events": list(EVENTS),
                "client": "mcp-musescore-python",
                "pid": os.getpid(),
            },
        }
        try:
            await websocket.send(json.dumps(command))
            kind, value = await asyncio.wait_for(replies.get(), self.timeout)
        except Exception as e:  # includes TimeoutError
            logger.warning(f"Subscribing to plugin events failed ({e!r}); dropping the connection")
            await self._reset_socket()
            if isinstance(e, TimeoutError):
                self._connect_error = (
                    f"MuseScore did not answer within {self.timeout:g} s. "
                    "It may be busy or showing a dialog; check MuseScore."
                )
            else:
                self._connect_error = f"{NOT_CONNECTED} ({e})"
            return False
        if kind == "closed":
            logger.warning(f"Connection lost while subscribing to plugin events: {value}")
            await self._reset_socket()
            self._connect_error = f"{NOT_CONNECTED} ({value})"
            return False
        result = value.get("result") if kind == "frame" and isinstance(value, dict) else None
        if (
            kind == "frame"
            and value.get("status") == "success"
            and isinstance(result, dict)
            and "error" not in result
        ):
            logger.info(f"Subscribed to plugin events: {result}")
        else:
            logger.debug(f"The plugin does not push events (reply: {value!r})")
        return True

    async def _reset_socket(self) -> None:
        """Drop the current socket so the next call reconnects from scratch.

        MuseScore restarting (or the plugin reloading) leaves us holding a dead
        socket whose send/recv raises. Nulling it here lets send_command pick up
        a fresh connection without the whole MCP server needing a restart.
        """
        await self._stop_reader()
        websocket = self.websocket or self._reader_socket
        self.websocket = self._reader_socket = None
        if websocket is not None:
            try:
                await websocket.close()
            except Exception:
                pass

    async def send_command(
        self, action: str, params: Optional[Dict[str, Any]] = None
    ) -> Dict[str, Any]:
        """Send a command to the plugin and wait for its reply.

        Commands wait for each other, so each reply is read by the command it
        belongs to. If the command cannot be sent (e.g. MuseScore was restarted
        and the socket is stale), the socket is dropped and the command is sent
        once more on a fresh connection. Once sent, it is never sent again: if
        no reply comes within the timeout, or the connection is lost, the reply
        is an error and the socket is dropped.

        Args:
            action (str): The plugin action to run, e.g. "getScore".
            params (Optional[Dict[str, Any]]): The action's parameters. Defaults
                to no parameters.

        Returns:
            response (Dict[str, Any]): The plugin's parsed reply, or {"error":
                ...} if MuseScore could not be reached, did not answer in time,
                or the connection was lost after sending.
        """
        async with self._command_lock():
            self._adopt_loop()
            return await self._send_command(action, params)

    async def _send_command(
        self, action: str, params: Optional[Dict[str, Any]]
    ) -> Dict[str, Any]:
        """Send a command and read its reply; the caller holds the lock.

        Args:
            action (str): The plugin action to run.
            params (Optional[Dict[str, Any]]): The action's parameters.

        Returns:
            response (Dict[str, Any]): As for send_command.
        """
        if params is None:
            params = {}

        command = {"action": action, "params": params}
        payload = json.dumps(command)

        last_error: Optional[str] = None
        for attempt in range(2):
            if not self.connected:
                await self._connect()
            websocket = self.websocket  # None if connecting failed
            replies = self._replies
            if websocket is None or replies is None:
                return {"error": self._connect_error or NOT_CONNECTED}

            try:
                logger.info(f"Sending command: {payload}")
                await websocket.send(payload)
            except Exception as e:
                # Not sent, so it is safe to try again on a fresh connection
                # (e.g. MuseScore was restarted and the socket is stale).
                last_error = str(e)
                logger.warning(
                    f"Send failed (attempt {attempt + 1}/2), resetting socket: {last_error}"
                )
                await self._reset_socket()
                continue

            # Sent: from here on, never send it again, which could apply it twice.
            try:
                kind, value = await asyncio.wait_for(replies.get(), self.timeout)
            except TimeoutError:
                # A late reply would be read as the next command's reply.
                await self._reset_socket()
                return {
                    "error": f"MuseScore did not answer within {self.timeout:g} s. "
                    "It may be busy or showing a dialog; check MuseScore."
                }
            if kind == "closed":
                await self._reset_socket()
                return {
                    "error": f"The connection to MuseScore was lost after sending "
                    f"{action!r} ({value}). The command may have been applied; check "
                    "the score before repeating it."
                }
            logger.info(f"Received response: {value}")
            if kind == "raw":
                return json.loads(value)  # raises, as for any non-JSON reply
            return value

        return {"error": f"{NOT_CONNECTED} ({last_error})"}

    async def request(
        self, action: str, params: Optional[Dict[str, Any]] = None
    ) -> Dict[str, Any]:
        """Send a command and return its result, raising ToolError on failure.

        Args:
            action (str): The plugin action to run, e.g. "getScore".
            params (Optional[Dict[str, Any]]): The action's parameters. Defaults
                to no parameters.

        Returns:
            result (Dict[str, Any]): The "result" part of the plugin's reply.

        Raises:
            ToolError: If MuseScore cannot be reached or the plugin reports an
                error.
        """
        return unwrap_result(await self.send_command(action, params))

    async def close(self) -> None:
        """Close the connection to the plugin, if one is open.

        Also stops the reader task. Handlers registered with on_event stay.
        """
        self._adopt_loop()
        was_open = self.websocket is not None
        await self._reset_socket()
        if was_open:
            logger.info("Disconnected from MuseScore API")
