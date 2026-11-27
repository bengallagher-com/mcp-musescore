# Architecture and connection model

```text
Claude Code / Codex / another MCP client
                 │ MCP stdio
                 ▼
server.py ─ FastMCP("MuseScore Assistant")
                 │ src/tools/*
                 ▼
MuseScoreClient ─ WebSocket ws://localhost:8765
                 │ JSON actions
                 ▼
musescore-mcp-websocket.qml ─ MuseScore plugin API
                 ▼
open score in MuseScore Studio
```

## Components

- `server.py` creates the FastMCP server and registers the public Python tools.
- `src/tools/` translates typed MCP calls into camelCase JSON actions.
- `src/types/action_types.py` is the source of truth for the 79 typed `processSequence` actions; the plugin allowlist adds nested `processSequence` itself (80 accepted command names).
- `src/client/websocket_client.py` owns the localhost WebSocket connection and retries once after a stale socket.
- `musescore-mcp-websocket.qml` runs inside MuseScore and exposes a WebSocket server on port 8765.
- `src/utils/lilypond_converter.py` converts score analysis/selection data into LilyPond text for supported read paths.

## Startup order

1. Start MuseScore Studio and open a score.
2. Enable the plugin once in MuseScore's plugin manager.
3. Run `Plugins > MuseScore API Server`.
4. Let the MCP client launch `server.py` over stdio, or run the skill's start script manually.
5. Call `ping_musescore` before using a score tool.
6. Call `get_musescore_capabilities` when using repeat barlines, played bar numbering, or part removal; the response reports the application/plugin versions and detected feature gates.

The Python backend is not the WebSocket server. The QML plugin is the process that listens on port 8765. Starting only `server.py` cannot make MuseScore reachable.

## Wire format

The Python client sends:

```json
{"action": "ping", "params": {}}
```

The QML plugin replies with a success envelope:

```json
{"status": "success", "result": "pong"}
```

Errors use:

```json
{"status": "error", "message": "..."}
```

A command the plugin refuses comes back as `{"status": "success", "result": {"error": "..."}}`. Every tool unwraps the envelope: on success it returns `result` (or, for `get_score` and the navigation tools, LilyPond text), and on either kind of error it raises an MCP tool error with the plugin's message. `ping_musescore` checks for the bare `pong` and returns `{"success": true, "message": "pong"}`.

The capability handshake is an ordinary `getCapabilities` action, not MCP initialization: it returns `applicationVersion`, `pluginVersion`, and boolean gates such as `repeatBarlines`, `numberBarsAsPlayed`, and `removeParts`. Feature detection is authoritative when it disagrees with a nominal version.

## Files and versions

- Plugin source: `musescore-mcp-websocket.qml`.
- Python entry point: `server.py`.
- Dependency declaration: `pyproject.toml`, with the exact versions in `uv.lock`. `requirements.txt` is generated from `uv.lock` for setups without uv.
- The current source imports `fastmcp` (standalone FastMCP 4, declared as `fastmcp>=4.1,<5` in `pyproject.toml`).
- Supported MuseScore versions: 4.7+. MuseScore 3 is not supported. CI runs the full test suite on MuseScore 4.7.0 and on the latest release; verified live with MuseScore Studio 4.7.7 on macOS.
- File edits that the plugin API cannot perform save the open score, verify its `mcpScoreId` and staff/measure shape, back up the prior file, edit it, and close/reopen the score in place. MuseScore 4 opens a second score in another window, so the current score is closed first; reopening is throttled and falls back to the original on failure. These edits reset MuseScore's undo history; use `restore_backup` rather than Ctrl+Z.
- `processSequence` applies steps in order and stops at the first error; earlier steps remain applied. A command sent after a lost reply is not retried, because it may already have mutated the score.

## Failure diagnosis

- `Not connected to MuseScore`: the plugin is not running, the port is unavailable, or MuseScore closed/reloaded the plugin.
- `Unknown command`: the requested action is not in the QML dispatcher or is using the wrong camelCase spelling.
- Empty or stale score data: refresh the plugin/cursor state and call `get_score` again.
- Python import failure: inspect the project venv and the dependency versions selected by `uv.lock`.
