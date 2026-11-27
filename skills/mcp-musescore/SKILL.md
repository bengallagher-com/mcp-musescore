---
name: mcp-musescore
description: Use the bengallagher-com/mcp-musescore MCP server to inspect, navigate, compose, and edit an open MuseScore score through its QML WebSocket plugin.
metadata:
  short-description: Control an open MuseScore score
---

# MuseScore MCP

Use this skill when a user asks to inspect, compose, edit, navigate, or analyze a score in MuseScore through the configured `mcp-musescore` server.

## Read the right detail

- Read [references/tools.md](references/tools.md) before choosing a tool or constructing a batch sequence. It is the source of truth for the 111 public MCP tools, parameters, and defaults.
- Read [references/architecture.md](references/architecture.md) when diagnosing connection, plugin, port, response-envelope, or MuseScore-version problems.
- Read [references/client-configuration.md](references/client-configuration.md) when a client needs a stdio configuration.
- Read [references/runtime.md](references/runtime.md) when installing, selecting a Python runtime, or using the repository's CLI helpers.

## Routing rule

Prefer a purpose-built CLI command when it is actually available in the current environment for the requested operation. If no such CLI command is available, use the public MCP tools documented in `references/tools.md`. Never invent a MuseScore CLI command. The repository's `fastmcp dev` command is an MCP inspector/development helper; it is not a replacement for the live MuseScore editing tools.

## Preconditions and startup

- MuseScore Studio 4.7 or newer must be open with a score loaded. MuseScore 3 is not supported.
- The `musescore-mcp-websocket.qml` plugin must be enabled and running from MuseScore's **Plugins → MuseScore API Server** menu.
- The plugin must listen on `ws://localhost:8765`.
- The MCP client must launch the repository's `server.py` over stdio. Use `scripts/start-mcp-musescore.sh` or `scripts/start-mcp-musescore.ps1` for a manual launch; set `MCP_MUSESCORE_DIR` when the repository is not in `~/Downloads/mcp-musescore`.
- Run `scripts/check-mcp-musescore.sh` or its PowerShell equivalent when a deterministic bridge probe is needed.

If a tool reports `Not connected to MuseScore`, do not retry mutations blindly: start or reload the MuseScore plugin, call `ping_musescore`, and only then continue.

## Operating sequence

1. Call `connect_to_musescore` if needed, then `ping_musescore` to verify the bridge. Call `get_musescore_capabilities` when a version-gated feature matters.
2. Call `get_score` before editing so the current title, measures, staves, voices, annotations, and score state are known.
3. Use navigation and selection tools to place the cursor precisely.
4. Use a direct mutation for one or two deliberate edits; use `processSequence` for a known batch.
5. Call `get_score` or a navigation tool after each mutation batch and report what was verified.
6. Use the explicit score I/O tools for existing `.mscz`/`.mscx` files and PDF/SVG/PNG/MXL/MusicXML export. They do not create MuseScore files through `writeScore`; audio export is not provided.

## Guardrails

- Do not claim that an edit succeeded without a follow-up read from MuseScore.
- Preserve the user's score, cursor, and selection unless the requested operation changes them.
- Confirm pitch, duration, staff, voice, measure, and cursor-advance intent before destructive or cumulative edits.
- Use `undo` (and `redo`) when a just-made QML mutation is wrong and the score state is still safe to reverse. File-backed edits (`add_breath_mark`, `add_glissando`, `set_staff_mute`, `set_instrument_sound`, `set_instrument_transposition`, `set_staff_metadata`, `simplify_roll`, `apply_measure_repeats`, `set_score_header`, `set_end_notes`, `set_song_structure`) save, back up, edit, and reload the score, which clears MuseScore's undo stack; undo those with `restore_backup`.
- Treat the JSON returned by the bridge as authoritative.
- `processSequence` is camelCase because that is the registered Python tool name. Its inner `action` values are also camelCase QML actions; see the reference for the supported set.
- Authoring is voice-aware: read the returned `voice`/`startTick` metadata and pass `voice` when adding notes, rests, tuplets, or tied notes. Staff ranges in sequence actions use an exclusive `endStaff`.
- Playback tools dispatch transport only. The plugin API cannot report audible output, playback state, position, or arbitrary seeking.
- Structured markings and metadata are first-class: use `find_elements`/`set_properties`/`remove_annotations`, staff metadata/parts tools, and the layout tools instead of parsing rendered text.

## Portability

This folder is a normal `SKILL.md` skill for Claude Code and compatible loaders. Codex also uses `agents/openai.yaml` for UI metadata. The skill does not embed secrets, API keys, or machine-specific absolute paths.
