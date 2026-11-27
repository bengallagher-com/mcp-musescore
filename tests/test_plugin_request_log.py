"""Regression for a reopened dialog observing an existing MCP connection."""

import shutil
import subprocess
from pathlib import Path

import pytest


def test_request_log_is_shared_across_dialogs():
    node = shutil.which("node")
    if not node:
        pytest.skip("Node.js is needed to exercise the plugin's JavaScript")
    plugin = Path(__file__).resolve().parents[1] / "musescore-mcp-websocket.qml"
    subprocess.run(
        [node, "-e", r"""
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = require('node:fs').readFileSync(process.argv[1], 'utf8');
const functions = source.slice(source.indexOf('    function requestActionLabel('),
                               source.indexOf('    function processCommand('));
let listenCount = 0;
let connect;
const handlers = new Map();
const replies = [];
const server = {
    listen(port, callback) { listenCount++; connect = callback; },
    onMessage(id, callback) { handlers.set(id, callback); },
    send(id, message) { replies.push(JSON.parse(message)); }
};

function openDialog() {
    const rows = [];
    const view = { atYEnd: true, jumps: 0, forceLayout() {}, positionViewAtEnd() { this.jumps++; } };
    const scope = vm.createContext({
        api: { websocketserver: server }, Qt: { formatTime: () => '12:00:00' },
        console: { log() {}, warn(message) { assert.fail(message); } },
        requestLogLimit: 100, displayedRequestId: 0, requestView: view,
        processCommand: command => command.action === 'unknown' ? { error: 'unknown' } : 'pong',
        requestLog: {
            get count() { return rows.length; }, get: i => rows[i],
            remove: i => rows.splice(i, 1), append: row => rows.push(row)
        }
    });
    vm.runInContext(functions, scope);
    assert.equal(scope.bindWebsocketServer(), true, scope.serverDetail);
    return { scope, rows, view };
}

const send = (id, action) => handlers.get(id)(JSON.stringify({ action }));
openDialog();
connect(1);
send(1, 'ping');

const reopened = openDialog();
assert.equal(listenCount, 1);
assert.equal(reopened.scope.serverState, 'Running');
assert.equal(reopened.rows[0].actionLabel, 'ping');
send(1, 'unknown'); // Existing connection still uses its original callback.
connect(2);
send(2, 'getScore');
reopened.scope.refreshServerStatus();
assert.deepEqual(reopened.rows.map(row => row.outcome), ['OK', 'Error', 'OK']);
assert.deepEqual(replies.map(reply => reply.status), ['success', 'error', 'success']);

reopened.view.atYEnd = false;
const jumps = reopened.view.jumps;
for (let i = 0; i < 110; i++) send(1, 'request' + i);
reopened.scope.refreshServerStatus();
assert.equal(reopened.rows.length, 100);
assert.equal(reopened.rows[0].actionLabel, 'request10');
assert.equal(reopened.rows[99].actionLabel, 'request109');
assert.equal(reopened.view.jumps, jumps);
""", str(plugin)],
        check=True,
    )
