import QtQuick 2.9
import MuseScore 3.0

MuseScore {
    id: root
    menuPath: "Plugins.MuseScore API Server"
    title: "MuseScore API Server"
    description: "Exposes MuseScore API via WebSocket (Clean Version)"
    version: "2.0"
    pluginType: "dialog"
    implicitWidth: 550
    implicitHeight: 440
    
    property string serverState: "Stopped"
    property string serverDetail: "Run the plugin to start the WebSocket server."
    property string subscriberDetail: "No MCP server has connected yet."
    property string restartDetail: ""
    property int currentClientId: -1
    readonly property int requestLogLimit: 100
    property int displayedRequestId: 0
    property var selectionState: ({
        startStaff: 0,
        endStaff: 1,
        startTick: 0,
        elements: []
    })

    ListModel { id: requestLog }

    Timer {
        interval: 250
        repeat: true
        running: root.visible
        onTriggered: root.refreshServerStatus()
    }

    Rectangle {
        anchors.fill: parent
        color: "#f4f4f4"

        Text {
            x: 20
            y: 18
            text: "MuseScore API Server"
            font.pixelSize: 18
            font.bold: true
        }

        Text {
            x: 20
            y: 55
            text: "Status: " + root.serverState
            font.pixelSize: 15
            font.bold: true
        }

        Text {
            x: 20
            y: 82
            width: root.width - 40
            wrapMode: Text.WordWrap
            text: root.serverDetail
        }

        Text {
            x: 20
            y: 138
            width: root.width - 40
            wrapMode: Text.WordWrap
            text: root.subscriberDetail + (root.restartDetail ? "\n" + root.restartDetail : "")
            visible: root.serverState !== "Unavailable"
        }

        Text {
            x: 20
            y: 183
            text: "Recent requests (last " + root.requestLogLimit + ")"
            font.bold: true
        }

        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 20; bottomMargin: 65 }
            y: 207
            color: "white"
            border.color: "#cccccc"

            Text {
                anchors.centerIn: parent
                text: "No requests yet"
                color: "#555555"
                visible: requestLog.count === 0
            }

            ListView {
                id: requestView
                anchors.fill: parent
                anchors.margins: 1
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: requestLog

                delegate: Rectangle {
                    width: requestView.width
                    height: 26
                    color: index % 2 === 0 ? "white" : "#f3f5f7"

                    Text {
                        id: outcomeLabel
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        text: outcome
                        color: outcome === "OK" ? "#17623a" : "#a32121"
                        font.bold: true
                    }

                    Text {
                        anchors { left: parent.left; leftMargin: 8; right: outcomeLabel.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        text: timeLabel + "  " + actionLabel
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                }
            }
        }

        Rectangle {
            x: 20
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 20
            width: 145
            height: 32
            color: "#d8e8f8"

            Text { anchors.centerIn: parent; text: "Restart Server" }
            MouseArea {
                anchors.fill: parent
                onClicked: root.restartServer()
            }
        }

        Rectangle {
            x: 180
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 20
            width: 90
            height: 32
            color: "#e0e0e0"

            Text { anchors.centerIn: parent; text: "Close" }
            MouseArea {
                anchors.fill: parent
                onClicked: root.quit()
            }
        }
    }

    // ========================================
    // WEBSOCKET & MESSAGE PROCESSING
    // ========================================

    function requestActionLabel(command) {
        var action = command && command.action;
        if (typeof action !== "string" || !/^[A-Za-z][A-Za-z0-9_]{0,63}$/.test(action)) return "Invalid action";
        var steps = command.params && command.params.sequence;
        if (action !== "processSequence" || !Array.isArray(steps)) return action;
        var names = [];
        for (var i = 0; i < Math.min(3, steps.length); i++) {
            var name = steps[i] && steps[i].action;
            names.push(typeof name === "string" && /^[A-Za-z][A-Za-z0-9_]{0,63}$/.test(name) ? name : "invalid action");
        }
        if (steps.length > 3) names.push("+" + (steps.length - 3) + " more");
        return action + " (" + steps.length + " steps)" + (names.length ? ": " + names.join(", ") : "");
    }

    function bridgeSession() {
        var server = api.websocketserver;
        // MuseScore caches this native API wrapper in the extension engine.
        // Dialogs are recreated, but existing sockets keep their original
        // callbacks. Keep their log on the shared wrapper, not on the dialog.
        if (!server.mcpBridgeSession) {
            server.mcpBridgeSession = { listeningRequested: false, reached: false, requestId: 0, requests: [],
                                        subscribers: {}, currentClientId: -1, lastRestart: null };
        }
        return server.mcpBridgeSession;
    }

    function appendRequestLog(receivedAt, action, outcome) {
        var session = bridgeSession();
        session.reached = true;
        session.requests.push({
            requestId: ++session.requestId,
            timeLabel: Qt.formatTime(receivedAt, "HH:mm:ss"),
            actionLabel: action,
            outcome: outcome
        });
        if (session.requests.length > requestLogLimit) session.requests.shift();
    }

    function refreshServerStatus() {
        if (!websocketServerAvailable()) return;
        var session = bridgeSession();
        if (session.reached && serverState !== "Error") {
            serverState = "Running";
            serverDetail = "A WebSocket client reached the bridge on port 8765.";
        }
        subscriberDetail = describeSubscribers(session);
        restartDetail = session.lastRestart ? session.lastRestart.text : "";
        if (displayedRequestId === session.requestId) return;
        var followTail = requestView.atYEnd || requestLog.count === 0;
        var oldest = session.requests[0].requestId;
        while (requestLog.count && requestLog.get(0).requestId < oldest) requestLog.remove(0);
        for (var i = 0; i < session.requests.length; i++) {
            var entry = session.requests[i];
            if (entry.requestId > displayedRequestId) requestLog.append(entry);
        }
        displayedRequestId = session.requestId;
        if (followTail) {
            requestView.forceLayout();
            requestView.positionViewAtEnd();
        }
    }

    function processMessage(message, clientId) {
        var receivedAt = new Date();
        var action = "Invalid JSON";
        var outcome = "Error";
        console.log("Received message: " + message);
        try {
            var command = JSON.parse(message);
            action = requestActionLabel(command);
            bridgeSession().currentClientId = clientId;
            var result = processCommand(command);
            if (result && result.error !== undefined) {
                api.websocketserver.send(clientId, JSON.stringify({
                    status: "error",
                    error: { code: result.code || "HANDLER_ERROR", message: String(result.error), action: command.action },
                    result: result
                }));
            } else {
                api.websocketserver.send(clientId, JSON.stringify({ status: "success", result: result }));
                outcome = "OK";
            }
        } catch (e) {
            console.log("Error processing command: " + e.toString());
            api.websocketserver.send(clientId, JSON.stringify({
                status: "error",
                error: { code: "DISPATCH_ERROR", message: e.toString() },
                message: e.toString()
            }));
        } finally {
            try {
                appendRequestLog(receivedAt, action, outcome);
            } catch (logError) {
                console.warn("Could not record MCP request: " + logError);
            }
        }
    }

    function websocketServerAvailable() {
        return typeof api !== "undefined" && api &&
               typeof api.websocketserver !== "undefined" && api.websocketserver;
    }

    function bindWebsocketServer() {
        if (!websocketServerAvailable()) {
            serverState = "Unavailable";
            serverDetail = "The WebSocket plugin API is not available in this MuseScore session.";
            return false;
        }

        try {
            var server = api.websocketserver;
            var session = bridgeSession();
            // MuseScore's listen() returns void, even if the bind fails.
            serverState = "Waiting for a client";
            serverDetail = "Requested ws://localhost:8765. Ping the bridge from your MCP client to confirm it is reachable.";
            if (!session.listeningRequested) {
                server.listen(8765, function(clientId) {
                    server.onMessage(clientId, function(message) {
                        processMessage(message, clientId);
                    });
                    session.reached = true;
                });
                session.listeningRequested = true;
            }
            refreshServerStatus();
            return true;
        } catch (e) {
            serverState = "Error";
            serverDetail = "Could not start the WebSocket server: " + e.toString();
            return false;
        }
    }

    // MuseScore's WebSocketServerApi has listen/onMessage/send only: the listener itself can never be
    // stopped or rebound (there is no close()), and it stays up for as long as MuseScore runs. What can be
    // restarted is the other half of the bridge, the Python MCP server, which is a WebSocket client.
    // An MCP server opts in to push events with the subscribeEvents action; "Restart Server" then sends
    // each of them {"event": "restart"}, which makes it reload its code and reconnect, no MuseScore or
    // MCP-client restart needed. Sockets that did not subscribe (older servers) never receive an event
    // frame, which they could not tell from a reply.
    function subscribeEvents(params) {
        var session = bridgeSession();
        var clientId = session.currentClientId;
        if (clientId === undefined || clientId < 0) return { error: "subscribeEvents is only available over the WebSocket" };
        var events = params && Array.isArray(params.events) ? params.events : ["restart"];
        var name = params && typeof params.client === "string" ? params.client.slice(0, 64) : "unknown";
        var pid = params && params.pid !== undefined ? String(params.pid).slice(0, 16) : "client-" + clientId;
        session.subscribers[pid] = { clientId: clientId, name: name, pid: pid, events: events, since: new Date().getTime() };
        // A reconnect of the same process replaces its entry; sockets of other pids stay.
        return { subscribed: true, events: events, subscribers: Object.keys(session.subscribers).length };
    }

    function describeSubscribers(session) {
        var pids = Object.keys(session.subscribers || {});
        if (pids.length === 0) {
            return session.reached
                ? "A client is connected but has not subscribed to restart events (an older MCP server: use its restart_server tool or restart the MCP client)."
                : "No MCP server has connected yet.";
        }
        var parts = [];
        for (var i = 0; i < pids.length; i++) parts.push(session.subscribers[pids[i]].name + " (pid " + pids[i] + ")");
        return "MCP server" + (pids.length > 1 ? "s" : "") + " subscribed: " + parts.join(", ");
    }

    function restartServer() {
        var session = bridgeSession();
        var now = new Date();
        if (!websocketServerAvailable()) {
            session.lastRestart = { text: "Restart failed: the WebSocket plugin API is not available.", at: now.getTime() };
            return { restarted: 0 };
        }
        var server = api.websocketserver;
        var sent = 0;
        var failed = [];
        var pids = Object.keys(session.subscribers);
        for (var i = 0; i < pids.length; i++) {
            var sub = session.subscribers[pids[i]];
            if (sub.events.indexOf("restart") < 0) continue;
            try {
                server.send(sub.clientId, JSON.stringify({ event: "restart", reason: "dialog" }));
                sent++;
            } catch (e) {
                failed.push(pids[i]);
                delete session.subscribers[pids[i]];
            }
        }
        var stamp = Qt.formatTime(now, "HH:mm:ss");
        var text;
        if (sent > 0) {
            text = stamp + " Restart requested for " + sent + " MCP server" + (sent > 1 ? "s" : "") + ". They reload their code and reconnect on their own.";
        } else if (session.reached) {
            text = stamp + " No subscribed MCP server to restart (an older server cannot be restarted from here): call its restart_server tool or restart the MCP client once.";
        } else {
            text = stamp + " No MCP server is connected. The listener on port 8765 is up; start or restart your MCP client.";
        }
        if (failed.length) text += " Could not reach: " + failed.join(", ") + ".";
        session.lastRestart = { text: text, at: now.getTime() };
        restartDetail = text;
        refreshServerStatus();
        return { restarted: sent };
    }

    function processCommand(command) {
        try {
            return processCommandUnsafe(command);
        } catch (e) {
            return { ok: false, step: command && command.action ? command.action : "unknown", error: e.toString() };
        }
    }

    function processCommandUnsafe(command) {
        console.log("Processing command: " + command.action);
        
        switch(command.action) {
            // Core operations
            case "getScore":                return getScore(command.params);
            case "getCapabilities":         return getCapabilities();
            case "syncStateToSelection":    return syncStateToSelection();
            case "ping":                    return "pong";
            case "subscribeEvents":         return subscribeEvents(command.params);
            case "undo":                    return undo();
            case "redo":                    return redo();
            case "goToBeginningOfScore":    return goToBeginningOfScore();
            case "processSequence":         return processSequence(command.params);

            // Playback transport. The plugin API does not expose readable
            // playback state or playhead position.
            case "playbackPlay":            return playbackPlay();
            case "playbackStop":            return playbackStop();
            case "playbackRewind":          return playbackRewind();

            // Navigation
            case "getCursorInfo":           return getCursorInfo(command.params);
            case "goToMeasure":             return goToMeasure(command.params);
            case "goToFinalMeasure":        return goToFinalMeasure(command.params);
            case "nextElement":             return nextElement(command.params);
            case "prevElement":             return prevElement(command.params);
            case "nextStaff":               return nextStaff(command.params);
            case "prevStaff":               return prevStaff(command.params);

            // Selection
            case "selectCurrentMeasure":    return selectCurrentMeasure(command.params);
            case "selectCustomRange":       return selectCustomRange(command.params);
            case "selectMeasures":          return selectMeasuresAction(command.params);

            // Notes & Music
            case "addNote":                 return addNote(command.params);
            case "addTie":                  return addTie(command.params);
            case "addTiedNote":             return addTiedNote(command.params);
            case "addRest":                 return addRest(command.params);
            case "addTuplet":               return addTuplet(command.params);
            case "addLyrics":               return addLyrics(command.params);
            case "addDynamic":              return addDynamic(command.params);
            case "addHairpin":              return addHairpin(command.params);
            case "setClef":                 return setClef(command.params);
            case "setKeySignature":         return setKeySignature(command.params);
            case "getKeySignature":         return getKeySignature(command.params);
            case "addTremolo":              return addTremolo(command.params);
            case "addGraceNote":            return addGraceNote(command.params);
            case "addGradualTempoChange":   return addGradualTempoChange(command.params);
            case "setGhostNote":            return setGhostNote(command.params);
            case "respellNotes":            return respellNotes(command.params);
            case "editNote":                return editNote(command.params);
            case "transposeSelectedNotes":  return transposeSelectedNotes(command.params);

            // Measures
            case "appendMeasure":           return appendMeasure(command.params);
            case "insertMeasure":           return insertMeasure(command.params);
            case "deleteSelection":         return deleteSelection(command.params);
            case "deleteMeasures":          return deleteMeasures(command.params);

            // Staff & Instruments
            case "addInstrument":           return addInstrument(command.params);
             case "getStaffMetadata":        return getStaffMetadata(command.params);
             case "setStaffVisibility":      return setStaffVisibility(command.params);
             case "listParts":                return listParts();
             case "setTimeSignature":        return setTimeSignature(command.params);
            case "setTempo":                return setTempo(command.params);

            // Repeats & Formatting
            case "setRepeatBarlines":       return setRepeatBarlines(command.params);
            case "addVolta":                return addVolta(command.params);
            case "colorRange":              return colorRange(command.params);
             case "setStyle":                return setStyle(command.params);
             case "getStyle":                return getStyle(command.params);
             case "setLayout":                return setLayout(command.params);
             case "getLayout":                return getLayout(command.params);
            case "renderScore":             return renderScore(command.params);
            case "barNumbers":              return barNumbers();
            case "addRehearsalMark":        return addRehearsalMark(command.params);
            case "addMarker":               return addMarker(command.params);
            case "setChordSymbol":          return setChordSymbol(command.params);
            case "moveChordSymbol":         return moveChordSymbol(command.params);
            case "addBreak":                return addBreak(command.params);
            case "setMeasuresPerSystem":    return setMeasuresPerSystem(command.params);
            case "findElements":            return findElements(command.params);
            case "setProperties":           return setProperties(command.params);
            case "setMeasureStretch":       return setMeasureStretch(command.params);
            case "addSectionCounts":        return addSectionCounts(command.params);
            case "addHighlight":            return addHighlight(command.params);
            case "addLabel":                return addLabel(command.params);
            case "addText":                 return addText(command.params);
            case "addArticulation":         return addArticulation(command.params);
            case "removeArticulations":     return removeArticulations(command.params);
            case "addSlur":                 return addSlur(command.params);
            case "addOrnament":             return addOrnament(command.params);
            case "setNoteHeadType":         return setNoteHeadType(command.params);
            case "setBarline":              return setBarline(command.params);
            case "addPedal":                return addPedal(command.params);
            case "addOttava":               return addOttava(command.params);
            case "addArpeggio":             return addArpeggio(command.params);
            case "addFermata":              return addFermata(command.params);
            case "ghostNotes":              return ghostNotes(command.params);
            case "beamOverRests":           return beamOverRests(command.params);
            case "removeAnnotations":       return removeAnnotations(command.params);
            case "highlightNotes":          return highlightNotes(command.params);
            case "highlightMarkings":       return highlightMarkings(command.params);
            case "highlightSymbols":        return highlightSymbols(command.params);

            // Measure numbers
            case "setMeasureNumbering":     return setMeasureNumbering(command.params);
            case "numberAsPlayed":          return numberAsPlayed(command.params);
            case "clearHighlights":         return clearHighlights(command.params);

            // Score files & parts
            case "scoreFileInfo":           return scoreFileInfo();
            case "ensureScoreId":           return ensureScoreId(command.params);
            case "saveScore":               return saveScore(command.params);
            case "saveScoreAs":             return saveScoreAs(command.params);
            case "getScorePath":            return getScorePath();
            case "exportScore":             return exportScore(command.params);
            case "openScore":               return openScore(command.params);
            case "reopenScore":             return reopenScore(command.params);
            case "removeParts":             return removeParts(command.params);

            default:
                throw new Error("Unknown command: " + command.action);
        }
    }

    // ========================================
    // UTILITY FUNCTIONS
    // ========================================

    function validateParams(params, required) {
        var missing = [];
        for (var i = 0; i < required.length; i++) {
            if (params[required[i]] === undefined) {
                missing.push(required[i]);
            }
        }
        return missing.length > 0 ? { error: "Missing required parameters: " + missing.join(", ") } : { valid: true };
    }

    // ========================================
    // MEASURE HELPERS
    // ========================================

    // Measure object for a 1-based measure number, or null when out of range.
    function getMeasure(number) {
        if (!curScore || number < 1) return null;
        var m = curScore.firstMeasure;
        for (var i = 1; m && i < number; i++) {
            m = m.nextMeasure;
        }
        return m;
    }

    function measureStartTick(m) {
        return m.firstSegment.tick;
    }

    function measureEndTick(m) {
        return m.nextMeasure ? measureStartTick(m.nextMeasure) : curScore.lastSegment.tick;
    }

    // Resolve a 1-based measure range (and optional staff range) to ticks.
    // endStaff is exclusive and defaults to the last staff.
    function measureRange(params) {
        var validation = validateParams(params, ["startMeasure"]);
        if (!validation.valid) return validation;

        var endMeasure = params.endMeasure || params.startMeasure;
        var first = getMeasure(params.startMeasure);
        var last = getMeasure(endMeasure);
        if (!first || !last || endMeasure < params.startMeasure) {
            return { error: "Invalid measure range " + params.startMeasure + "-" + endMeasure + " (score has " + curScore.nmeasures + " measures)" };
        }

        var startStaff = params.startStaff !== undefined ? params.startStaff : 0;
        var endStaff = params.endStaff !== undefined && params.endStaff !== null ? params.endStaff : curScore.nstaves;
        if (startStaff < 0 || endStaff > curScore.nstaves || startStaff >= endStaff) {
            return { error: "Invalid staff range " + startStaff + "-" + endStaff + " (score has " + curScore.nstaves + " staves, endStaff is exclusive)" };
        }

        return {
            valid: true,
            startMeasure: params.startMeasure,
            endMeasure: endMeasure,
            firstMeasure: first,
            lastMeasure: last,
            startTick: measureStartTick(first),
            endTick: measureEndTick(last),
            startStaff: startStaff,
            endStaff: endStaff
        };
    }

    // Length of one beat in ticks: the time signature's denominator (a quarter in 4/4, an eighth in 6/8).
    // The beat (1-based, to two decimals) a segment starts on in its measure, as findElements gives it.
    function beatOfSegment(seg) {
        var m = seg.parent;
        return Math.round((1 + (seg.tick - measureStartTick(m)) / beatTicks(m)) * 100) / 100;
    }

    function beatTicks(m) {
        var sig = m.timesigActual;
        return sig && sig.denominator ? 1920 / sig.denominator : 480;
    }

    // Narrow a measure range to beats: startBeat (1-based, fractions allowed) in the first measure,
    // endBeat (inclusive, the whole beat) in the last measure. Returns an error object or the range.
    function applyBeats(range, params) {
        if (params.startBeat !== undefined && params.startBeat !== null) {
            var startOffset = (params.startBeat - 1) * beatTicks(range.firstMeasure);
            if (params.startBeat < 1 || range.startTick + startOffset >= measureEndTick(range.firstMeasure)) {
                return { error: "Beat " + params.startBeat + " is outside measure " + range.startMeasure };
            }
            range.startTick += Math.round(startOffset);
        }
        if (params.endBeat !== undefined && params.endBeat !== null) {
            var lastStart = measureStartTick(range.lastMeasure);
            var endTick = lastStart + Math.round(params.endBeat * beatTicks(range.lastMeasure));
            if (params.endBeat < 1 || endTick > range.endTick) {
                return { error: "Beat " + params.endBeat + " is outside measure " + range.endMeasure };
            }
            range.endTick = endTick;
        }
        if (range.startTick >= range.endTick) return { error: "The beat range is empty" };
        return range;
    }

    // The end tick to pass to selectRange. A range that ends at the end of the score leaves the last
    // measure out (the selection is empty when that is the only one), and MuseScore then refuses actions
    // that need a selection (insert-measure, delete) or does nothing (time-delete); ending just past the
    // score's last segment takes it in.
    function selectionEndTick(endTick) {
        var scoreEnd = curScore.lastSegment.tick;
        return endTick >= scoreEnd ? scoreEnd + 1 : endTick;
    }

    function selectMeasureRange(range) {
        curScore.selection.clear();
        curScore.selection.selectRange(range.startTick, selectionEndTick(range.endTick), range.startStaff, range.endStaff);
        selectionState = {
            startStaff: range.startStaff,
            endStaff: range.endStaff,
            startTick: range.startTick,
            voice: selectionState.voice || 0,
            elements: {},
            totalDuration: range.endTick - range.startTick
        };
    }

    function executeWithUndo(operation) {
        if (!curScore) return { error: "No score open" };
        
        curScore.startCmd();
        try {
            var result = operation();
            curScore.endCmd();
            return result;
        } catch (e) {
            curScore.endCmd(true);
            return { error: e.toString() };
        }
    }

    function getNoteName(note) {
        const noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];
        return noteNames[note % 12];
    }

    function getTpcName(tpc) {
        if (tpc === -1) return "Fbb";
        var tpcNames = [
            "Cbb", "Gbb", "Dbb", "Abb", "Ebb", "Bbb", "Fb",
            "Cb",  "Gb",  "Db",  "Ab",  "Eb",  "Bb",  "F",
            "C",   "G",   "D",   "A",   "E",   "B",   "F#",
            "C#",  "G#",  "D#",  "A#",  "E#",  "B#",  "F##",
            "C##", "G##", "D##", "A##", "E##", "B##", "F###"
        ];
        if (tpc >= 0 && tpc < tpcNames.length) {
            return tpcNames[tpc];
        }
        return "Unknown";
    }

    function tpcForLetter(letter, accidental) {
        var naturalTpc = { C: 14, G: 15, D: 16, A: 17, E: 18, B: 19, F: 13 }[letter];
        return naturalTpc + 7 * accidental;
    }

    function keyNameFor(fifths, mode) {
        var major = ["Cb", "Gb", "Db", "Ab", "Eb", "Bb", "F", "C", "G", "D", "A", "E", "B", "F#", "C#"];
        var minor = ["Ab", "Eb", "Bb", "F", "C", "G", "D", "A", "E", "B", "F#", "C#", "G#", "D#", "A#"];
        return (mode === 1 ? minor : major)[fifths + 7] || "C";
    }

    function keyStateAt(tick, staffIdx) {
        var state = { fifths: 0, mode: 0 };
        var cursor = createCursor({ startTick: 0, startStaff: staffIdx || 0 });
        var segment = cursor.segment;
        while (segment && segment.tick <= tick) {
            var key = segment.elementAt((staffIdx || 0) * 4);
            if (key && key.name === "KeySig") {
                if (typeof key.key !== "undefined") state.fifths = key.key;
                if (typeof key.mode !== "undefined") state.mode = key.mode;
            }
            segment = segment.next;
        }
        return state;
    }

    function keyAwareTpc(pitch, tick, staffIdx) {
        var explicit = arguments.length > 3 ? arguments[3] : null;
        if (explicit !== null && explicit !== undefined) return explicit;
        var state = keyStateAt(tick, staffIdx);
        var tonic = keyNameFor(state.fifths, state.mode);
        var tonicLetter = tonic.charAt(0);
        var letters = ["C", "D", "E", "F", "G", "A", "B"];
        var tonicPc = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }[tonicLetter];
        var scale = [0, 2, 4, 5, 7, 9, 11];
        var letterIndex = letters.indexOf(tonicLetter);
        var minorOffset = state.mode === 1 ? 3 : 0;
        var targetPc = ((pitch % 12) + 12) % 12;
        var best = null;
        for (var i = 0; i < 7; i++) {
            var li = (letterIndex + i) % 7;
            var naturalPc = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }[letters[li]];
            var diff = ((targetPc - naturalPc) + 18) % 12 - 6;
            if (diff > 2) diff -= 12;
            if (diff < -2) diff += 12;
            var score = Math.abs(diff) + (i === 0 ? 0.25 : 0);
            if (!best || score < best.score) best = { letter: letters[li], accidental: diff, score: score };
        }
        return tpcForLetter(best.letter, best.accidental);
    }

    function getDurationName(duration) {
        const durationNames = ["LONG","BREVE","WHOLE","HALF","QUARTER","EIGHTH","16TH","32ND","64TH","128TH","256TH","512TH","1024TH","ZERO","MEASURE","INVALID"];
        return durationNames[duration] || "UNKNOWN";
    }

    // ========================================
    // CURSOR MANAGEMENT
    // ========================================

    function createCursor(params) {
        if (!curScore) throw new Error("No score open");
        
        if (!params || Object.keys(params).length === 0) {
            params = selectionState;
        }
        
        var cursor = curScore.newCursor();
        cursor.inputStateMode = Cursor.INPUT_STATE_SYNC_WITH_SCORE;
        
        // Set track
        if (params.startStaff !== undefined) cursor.staffIdx = params.startStaff;
        if (params.voice !== undefined) cursor.voice = params.voice;
        
        // Position cursor
        if (params.rewindMode !== undefined) {
            cursor.rewind(params.rewindMode);
        } else if (params.startTick !== undefined) {
            try {
                cursor.rewindToTick(params.startTick);
            } catch (e) {
                console.log("rewindToTick failed, using manual navigation");
                cursor.rewind(0);
                while (cursor.tick < params.startTick && cursor.next()) {}
            }
        } else if (params.measure !== undefined) {
            cursor.rewind(0);
            for (var i = 0; i < params.measure && cursor.nextMeasure(); i++) {}
        } else {
            cursor.rewind(0);
        }
        
        // Set duration
        if (params.duration) {
            cursor.setDuration(params.duration.numerator || 1, params.duration.denominator || 4);
        }
        
        return cursor;
    }

    function setCursorVoice(params) {
        if (params && params.voice !== undefined) {
            if (params.voice < 0 || params.voice > 3 || params.voice !== Math.floor(params.voice)) {
                return { error: "Voice must be an integer from 0 to 3" };
            }
            selectionState.voice = params.voice;
        } else if (selectionState.voice === undefined) {
            selectionState.voice = 0;
        }
        return null;
    }

    function initCursorState() {
        if (!curScore) return "No score open";
        
        return executeWithUndo(function() {
            var cursor = curScore.newCursor();
            cursor.rewind(0);

            var startTick = cursor.tick;
            cursor.next();
            var endTick = cursor.tick;
            var element = cursor.element;

            selectionState = {
                startStaff: cursor.staffIdx,
                endStaff: cursor.staffIdx + 1,
                startTick: startTick,
                elements: element ? [processElement(element)] : []
            };
            
            curScore.selection.clear();
            curScore.selection.selectRange(startTick, endTick, 0, 0);
            
            return "Initialized at " + [startTick, endTick, 0, 0].join(',');
        });
    }

    // ========================================
    // ELEMENT PROCESSING
    // ========================================

    // The pitch a note is written at: the sounding pitch minus the staff's transposition (a B flat
    // instrument's written C sounds as B flat), unless the score is shown in concert pitch.
    // Without Staff.transpose (older MuseScore), the sounding pitch.
    function writtenPitch(note) {
        try {
            if (curScore.style.value("concertPitch")) return note.pitch;
            return note.pitch - note.staff.transpose(note.fraction).chromatic;
        } catch (e) {
            return note.pitch;
        }
    }

    function processElement(element) {
        if (!element) return null;
        if (element.name === "MeasureRepeat") {
            return {
                name: element.name,
                numMeasures: element.subtype || 1,
                durationTicks: element.actualDuration ? element.actualDuration.ticks : 0
            };
        }
        if (element.name !== "Chord" && element.name !== "Rest") return null;

        var base = {
            name: element.name,
            durationTicks: element.actualDuration ? element.actualDuration.ticks : 0,
            isTie: false,  // set below: true when a note of the chord is tied to the next note
            isTuplet: element.tuplet ? true : false
        };

        if (element.lyrics && element.lyrics.length > 0) {
            base.lyrics = [];
            for (var l = 0; l < element.lyrics.length; l++) {
                var lyr = element.lyrics[l];
                if (lyr) {
                    var held = lyr.lyricTicks;
                    base.lyrics.push({
                        text: lyr.text,
                        no: lyr.no,
                        syllabic: lyr.syllabic,
                        lyricTicks: held && held.ticks ? held.ticks : 0
                    });
                }
            }
        }

        if (element.name === "Chord") {
            base.notes = [];
            var notesObj = element.notes || {};
            var keys = Object.keys(notesObj);
            for (var k = 0; k < keys.length; k++) {
                var note = notesObj[keys[k]];
                var noteData = {
                    pitchMidi: note.pitch,
                    tpc: note.tpc,
                    pitchName: getTpcName(note.tpc)
                };
                // On a transposing staff the name (tpc) is the written note's but pitch is the sounding one:
                // report the written pitch too, so the octave can follow the name
                var written = writtenPitch(note);
                if (written !== note.pitch) noteData.pitchWritten = written;
                if (note.ghost) noteData.ghost = true;
                // Ties belong to single notes, not to the chord. Like ghost, only reported when present.
                if (note.tieForward) {
                    noteData.tieForward = true;
                    base.isTie = true;
                }
                if (note.tieBack) noteData.tieBack = true;
                base.notes.push(noteData);
            }
            var arts = element.articulations || [];
            if (arts.length) {
                base.articulations = [];
                for (var a = 0; a < arts.length; a++) base.articulations.push(articulationName(arts[a].symbol));
            }
            if (element.tremoloSingleChord) base.tremolo = true;
        }
                
        return base;
    }

    // ========================================
    // CORE OPERATIONS
    // ========================================

    // Keep feature detection alongside the version information: MuseScore's
    // plugin API can expose a feature independently of its nominal version.
    function getCapabilities() {
        var applicationVersion = typeof mscoreVersion !== "undefined" ? String(mscoreVersion) : "";
        return {
            applicationVersion: applicationVersion,
            pluginVersion: String(root.version),
            capabilities: {
                repeatBarlines: !!curScore && typeof curScore.firstMeasure.repeatStart !== "undefined",
                numberBarsAsPlayed: !!curScore && typeof curScore.firstMeasure.repeatEnd !== "undefined",
                removeParts: !!curScore && typeof curScore.removeParts === "function"
            }
        };
    }

    // MuseScore 4.7 calls the undo action "action://notation/undo"; the old name "undo" is not a registered action
    // any more (cmd() only translates a few old names), so cmd("undo") did nothing. Undo is a command of its own,
    // so it also runs outside startCmd()/endCmd().
    function undo() {
        if (!curScore) return { error: "No score open" };
        cmd("action://notation/undo");
        return { success: true, message: "Undo successful" };
    }

    function redo() {
        if (!curScore) return { error: "No score open" };
        cmd("action://notation/redo");
        return { success: true, message: "Redo successful" };
    }

    function goToBeginningOfScore() {
        var response = initCursorState();
        return { 
            success: true, 
            message: response, 
            currentSelection: selectionState,
            currentScore: getScoreSummary({ includeElements: false })
        };
    }

    function playbackPlay() {
        if (!curScore) return { error: "No score open" };
        cmd("action://playback/play");
        return { success: true, action: "playbackPlay", verified: "dispatched" };
    }

    function playbackStop() {
        if (!curScore) return { error: "No score open" };
        cmd("action://playback/stop");
        return { success: true, action: "playbackStop", verified: "dispatched" };
    }

    function playbackRewind() {
        if (!curScore) return { error: "No score open" };
        cmd("action://playback/rewind-start");
        return { success: true, action: "playbackRewind", verified: "dispatched" };
    }


    function processSequence(params) {
        if (!curScore) return { error: "No score open" };
        if (!params.sequence) return { error: "No sequence specified" };

        var validCommands = [
            "getScore", "addNote", "addTie", "addTiedNote", "addRest", "addTuplet", "appendMeasure", "deleteSelection",
            "getCursorInfo", "goToMeasure", "nextElement", "prevElement", "nextStaff", "prevStaff",
            "selectCurrentMeasure", "processSequence", "insertMeasure", "goToFinalMeasure",
            "goToBeginningOfScore", "setTimeSignature", "addLyrics", "addInstrument",
             "getStaffMetadata", "setStaffVisibility", "listParts", "setTempo",
             "addDynamic", "addHairpin", "setClef", "setKeySignature", "editNote", "transposeSelectedNotes",
            "selectMeasures", "setRepeatBarlines", "addVolta", "colorRange", "deleteMeasures",
             "setStyle", "setLayout", "getLayout", "addRehearsalMark", "addMarker", "setChordSymbol", "moveChordSymbol", "addBreak", "setMeasuresPerSystem", "findElements", "setProperties", "setMeasureStretch", "addSectionCounts", "removeParts", "addHighlight", "addLabel", "clearHighlights",
             "highlightNotes", "highlightMarkings", "highlightSymbols",
             "setMeasureNumbering", "numberAsPlayed", "addText", "removeAnnotations",
             "addArticulation", "removeArticulations", "ghostNotes", "beamOverRests"
             ,"getKeySignature", "addTremolo", "addGraceNote", "addGradualTempoChange", "setGhostNote", "respellNotes", "redo"
             ,"addSlur", "addOrnament", "setNoteHeadType", "setBarline", "addPedal",
             "addOttava", "addArpeggio", "addFermata"
         ];

        try {
            for (var i = 0; i < params.sequence.length; i++) {
                var command = params.sequence[i];
                if (!validCommands.includes(command.action)) {
                    throw new Error("Invalid command: " + command.action);
                }
                // A failing step stops the sequence, so later steps don't build on it and the
                // reply doesn't claim success. Each step is its own undo command, so earlier ones stay.
                var result = processCommand(command);
                if (result && typeof result === "object" && result.error !== undefined) {
                    return {
                        error: "Step " + (i + 1) + " of " + params.sequence.length + " (" + command.action +
                               ") failed: " + result.error + ". " +
                               (i ? "Steps 1-" + i + " were applied." : "No step was applied.")
                    };
                }
            }
            return { success: true, message: "Sequence processed", currentSelection: selectionState };
        } catch (e) {
            return { error: e.toString() };
        }
    }

    // ========================================
    // NAVIGATION FUNCTIONS
    // ========================================

    function syncStateToSelection() {
        if (!curScore) return { error: "No score open" };

        try {
            var selection = curScore.selection;
            var startSegment = selection.startSegment;
            var endSegment = selection.endSegment;
            // A selection that runs to the end of the score (see selectionEndTick) has no end segment
            var endTick = endSegment ? endSegment.tick : curScore.lastSegment.tick;

            if (startSegment) {
                var cursor = createCursor({
                    startTick: startSegment.tick,
                    startStaff: selection.startStaff    
                });

                var elementsMap = {};
                for (var st = selection.startStaff; st < selection.endStaff; st++) {
                    elementsMap[`staff${st}`] = [];
                }

                var currentSegment = startSegment;
                while (currentSegment && currentSegment.tick < endTick) {
                    for (var s = selection.startStaff; s < selection.endStaff; s++) {
                        for (var v = 0; v < 4; v++) {
                            var track = s * 4 + v;
                            var el = currentSegment.elementAt(track);
                            if (el) {
                                var processed = processElement(el);
                                if (processed) {
                                    processed.voice = v;
                                    processed.startTick = currentSegment.tick;
                                    elementsMap[`staff${s}`].push(processed);
                                }
                            }
                        }
                    }
                    currentSegment = currentSegment.next;
                }

                selectionState = {
                    startStaff: selection.startStaff,
                    endStaff: selection.endStaff,
                    startTick: startSegment.tick,
                    elements: elementsMap,
                    totalDuration: endTick - startSegment.tick,
                    voice: cursor.voice
                };
            } else {
                var c = createCursor();
                if (c && c.element) {
                    var elElement = processElement(c.element);
                    elElement.startTick = c.tick;
                    var sStart = selection.startStaff || 0;
                    var singleMap = {};
                    singleMap[`staff${sStart}`] = [elElement];
                    
                    selectionState = {
                        startStaff: sStart,
                        endStaff: sStart + 1,
                        startTick: c.tick,
                        elements: singleMap,
                        totalDuration: elElement.durationTicks,
                        voice: c.voice
                    };
                } else {
                    return { error: "No valid selection or cursor elements found" };
                }
            }

            return { success: true, currentSelection: selectionState };
        } catch (e) {
            return { success: false, error: e.toString() };
        }
    }

    function getCursorInfo(params) {
        if (!curScore) return { error: "No score open" };
        
        syncStateToSelection();
        return { 
            success: true, 
            currentSelection: selectionState, 
            currentScore: params && params.verbose !== "false" ? getScoreSummary({ includeElements: false }) : null
        };
    }

    // Select one whole measure on every staff and move the cursor state to its first beat
    // (staff 0), where the next cursor action (addNote, setTimeSignature, addLyrics...) acts.
    // Selecting is not a score edit, so this runs outside startCmd()/endCmd(): inside a
    // command the new selection has no segments yet, syncStateToSelection() fell back to
    // the previous cursor position (often bar 1), and the following actions landed there.
    // The state is also set from the measure's own ticks in case the sync still disagrees.
    function selectWholeMeasure(range) {
        selectMeasureRange(range);
        var res = syncStateToSelection();
        if (res.error || selectionState.startTick !== range.startTick) {
            selectMeasureRange(range);
        }
        return {
            success: true,
            currentSelection: selectionState,
            currentScore: getScoreSummary({ includeElements: false })
        };
    }

    function goToMeasure(params) {
        var validation = validateParams(params, ["measure"]);
        if (!validation.valid) return validation;
        if (!curScore) return { error: "No score open" };
        if (params.measure < 1 || params.measure > curScore.nmeasures) {
            return { error: "Invalid measure number" };
        }

        var range = measureRange({ startMeasure: params.measure });
        if (!range.valid) return range;
        return selectWholeMeasure(range);
    }

    function nextElement(params) {
        return executeWithUndo(function() {
            syncStateToSelection();
            
            var cursor = createCursor({ 
                startTick: selectionState.startTick, 
                startStaff: selectionState.startStaff 
            });

            var numElements = params && params.numElements || 1;
            var success = true;
            for (var i = 0; i < numElements && success; i++) {
                success = cursor.next();
            }
            
            if (success) {
                var element = processElement(cursor.element);
                if (!element) {
                    return { error: "Next element is not a note, rest, or measure repeat" };
                }
                var startTick = cursor.tick;
                var staffIdx = cursor.staffIdx;

                curScore.selection.clear();
                curScore.selection.selectRange(startTick, startTick + element.durationTicks, staffIdx, staffIdx + 1);

                selectionState = {
                    startStaff: staffIdx,
                    endStaff: staffIdx + 1,
                    startTick: startTick,
                    elements: [element],
                    totalDuration: element.durationTicks,
                    voice: cursor.voice
                };
                
                return { success: true, currentSelection: selectionState };
            } else {
                // An error, not success: false, so processSequence stops and the tool fails
                return { error: "End of score reached" };
            }
        });
    }

    function prevElement(params) {
        return executeWithUndo(function() {
            syncStateToSelection();
            
            var cursor = createCursor({ 
                startTick: selectionState.startTick, 
                startStaff: selectionState.startStaff 
            });

            var endTick = cursor.tick;
            var numElements = params && params.numElements || 1;
            var success = true;
            
            for (var i = 0; i < numElements && success; i++) {
                success = cursor.prev();
            }

            if (success) {
                var element = processElement(cursor.element);
                if (!element) {
                    return { error: "Previous element is not a note, rest, or measure repeat" };
                }
                var startTick = cursor.tick;
                var staffIdx = cursor.staffIdx;
                
                curScore.selection.clear();
                curScore.selection.selectRange(startTick, endTick, staffIdx, staffIdx + 1);

                selectionState = {
                    startStaff: staffIdx,
                    endStaff: staffIdx + 1,
                    startTick: startTick,
                    elements: [element],
                    totalDuration: endTick - startTick,
                    voice: cursor.voice
                };
                
                return { success: true, currentSelection: selectionState };
            } else {
                return { error: "Beginning of score reached" };
            }
        });
    }

    function nextStaff(params) {
        return executeWithUndo(function() {
            syncStateToSelection();

            // From the first selected staff: goToMeasure selects every staff, and the cursor is on the first
            var newStaff = selectionState.startStaff + 1;
            if (newStaff >= curScore.nstaves) {
                return { error: "Already at the last staff" };
            }

            var cursor = createCursor({ 
                startTick: selectionState.startTick, 
                startStaff: newStaff 
            });

            var element = processElement(cursor.element);
            
            curScore.selection.clear();
            curScore.selection.selectRange(
                selectionState.startTick, 
                selectionState.startTick + element.durationTicks, 
                newStaff, 
                newStaff + 1
            );

            selectionState = {
                startStaff: newStaff,
                endStaff: newStaff + 1,
                startTick: selectionState.startTick,
                elements: [element],
                totalDuration: element.durationTicks,
                voice: cursor.voice
            };

            return { success: true, currentSelection: selectionState };
        });
    }

    function prevStaff(params) {
        return executeWithUndo(function() {
            syncStateToSelection();

            if (selectionState.startStaff <= 0) {
                return { error: "Already at the first staff" };
            }

            var newStaff = selectionState.startStaff - 1;
            var cursor = createCursor({ 
                startTick: selectionState.startTick, 
                startStaff: newStaff 
            });

            var element = processElement(cursor.element);
            
            curScore.selection.clear();
            curScore.selection.selectRange(
                selectionState.startTick, 
                selectionState.startTick + element.durationTicks, 
                newStaff, 
                newStaff + 1
            );

            selectionState = {
                startStaff: newStaff,
                endStaff: newStaff + 1,
                startTick: selectionState.startTick,
                elements: [element],
                totalDuration: element.durationTicks,
                voice: cursor.voice
            };

            return { success: true, currentSelection: selectionState };
        });
    }

    // The whole last measure on every staff, as goToMeasure selects a measure (also in a one-measure score).
    function goToFinalMeasure(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange({ startMeasure: curScore.nmeasures });
        if (!range.valid) return range;
        return selectWholeMeasure(range);
    }

    // ========================================
    // SELECTION FUNCTIONS
    // ========================================

    // Same stale-selection issue as goToMeasure, so it shares selectWholeMeasure().
    function selectCurrentMeasure() {
        if (!curScore) return { error: "No score open" };

        var tick = selectionState.startTick || 0;
        var number = 1;
        var m = curScore.firstMeasure;
        while (m && tick >= measureEndTick(m)) {
            m = m.nextMeasure;
            number++;
        }
        if (!m) return { error: "Invalid cursor position" };

        var result = selectWholeMeasure(measureRange({ startMeasure: number }));
        result.message = "Selected measure " + number;
        return result;
    }

    // endStaff is exclusive, as MuseScore's selection.selectRange() treats it and as the rest of this
    // plugin does (measureRange, syncStateToSelection, the range actions of processSequence): one staff
    // is startStaff = 2, endStaff = 3. The element map used to be built with an inclusive loop, so it
    // reported a staff MuseScore had not selected, and startStaff === endStaff selected nothing at all
    // while still reporting success, which sent the edits that followed to staff 0.
    function selectCustomRange(params) {
        var validation = validateParams(params, ["startTick", "endTick", "startStaff", "endStaff"]);
        if (!validation.valid) return validation;
        if (!curScore) return { error: "No score open" };
        if (params.startStaff < 0 || params.endStaff > curScore.nstaves || params.startStaff >= params.endStaff) {
            return { error: "Invalid staff range " + params.startStaff + "-" + params.endStaff + " (score has " +
                     curScore.nstaves + " staves, endStaff is exclusive)" };
        }

        return executeWithUndo(function() {
            var startTick = params.startTick;
            var endTick = params.endTick;
            var startStaff = params.startStaff;
            var endStaff = params.endStaff;

            // Visual GUI snap
            curScore.selection.clear();
            curScore.selection.selectRange(startTick, selectionEndTick(endTick), startStaff, endStaff);

            var elementsMap = {};
            for (var st = startStaff; st < endStaff; st++) {
                elementsMap[`staff${st}`] = [];
            }

            var c = createCursor({ startTick: 0, startStaff: startStaff });
            c.rewind(0);
            var currentSegment = c.segment;

            while (currentSegment && currentSegment.tick < startTick) {
                currentSegment = currentSegment.next;
            }

            while (currentSegment && currentSegment.tick < endTick) {
                for (var s = startStaff; s < endStaff; s++) {
                    for (var v = 0; v < 4; v++) {
                        var track = s * 4 + v;
                        var el = currentSegment.elementAt(track);
                        if (el) {
                            var processed = processElement(el);
                            if (processed) {
                                processed.voice = v;
                                processed.startTick = currentSegment.tick;
                                elementsMap[`staff${s}`].push(processed);
                            }
                        }
                    }
                }
                currentSegment = currentSegment.next;
            }

            selectionState = {
                startStaff: startStaff,
                endStaff: endStaff,
                startTick: startTick,
                elements: elementsMap,
                totalDuration: endTick - startTick
            };

            return { success: true, message: "Custom range mapped", currentSelection: selectionState };
        });
    }

    // ========================================
    // NOTE & MUSIC OPERATIONS
    // ========================================

    function addNote(params) {
        var validation = validateParams(params, ["pitch", "duration", "advanceCursorAfterAction"]);
        if (!validation.valid) return validation;

        if (!params.duration.numerator || !params.duration.denominator) {
            return { error: "Duration must be specified as { numerator: int, denominator: int }" };
        }

        return executeWithUndo(function() {
            syncStateToSelection();
            var voiceError = setCursorVoice(params);
            if (voiceError) return voiceError;
            
            var cursor = createCursor();
            cursor.setDuration(params.duration.numerator, params.duration.denominator);
            
            // Melody is the default. Pass addToChord: true to stack a pitch on the current chord.
            var addToChord = params.addToChord === true;
            cursor.addNote(params.pitch, addToChord);
            var writtenTpc = params.tpc;
            if (writtenTpc === undefined && params.spelling !== undefined) {
                var spelling = String(params.spelling).toUpperCase();
                var letter = spelling.charAt(0);
                var accidental = (spelling.match(/#/g) || []).length - (spelling.match(/B/g) || []).length;
                var explicitTpc = {C: 14, G: 15, D: 16, A: 17, E: 18, B: 19, F: 13}[letter];
                if (explicitTpc === undefined) return { error: "Invalid spelling: " + params.spelling };
                writtenTpc = explicitTpc + accidental * 7;
            }
            var writtenChord = createCursor({ startTick: selectionState.startTick, startStaff: cursor.staffIdx, voice: cursor.voice }).element;
            if (writtenChord && writtenChord.notes && writtenChord.notes.length) {
                var writtenNote = noteWithPitch(writtenChord, params.pitch) || writtenChord.notes[writtenChord.notes.length - 1];
                if (writtenTpc === undefined) writtenTpc = keyAwareTpc(params.pitch, selectionState.startTick, cursor.staffIdx);
                writtenNote.tpc1 = writtenTpc;
                writtenNote.tpc2 = writtenTpc;
            }
            var startTick = selectionState.startTick;
            var staffIdx = cursor.staffIdx;

            // Build the state from the position itself: reading the selection back with
            // syncStateToSelection() would give the old one, since MuseScore applies a new
            // selection only when the command ends. Advancing goes past the whole note, also
            // past the tied part of a note split at the barline (not onto it), but not past a
            // tie the chord added to already had.
            var currentSelection = params.advanceCursorAfterAction
                ? advanceCursorTo(tickAfter(startTick, staffIdx, !addToChord, cursor.voice), staffIdx, cursor.voice)
                : moveCursorTo(startTick, staffIdx, cursor.voice);
            return {
                success: true,
                message: "Note added with pitch " + params.pitch,
                currentSelection: currentSelection
            };
        });
    }

    function chordPitches(chord) {
        var pitches = [];
        var notes = chord.notes || [];
        for (var i = 0; i < notes.length; i++) pitches.push(notes[i].pitch);
        return pitches;
    }

    function noteWithPitch(chord, pitch) {
        var notes = chord.notes || [];
        for (var i = 0; i < notes.length; i++) {
            if (notes[i].pitch === pitch) return notes[i];
        }
        return null;
    }

    // Tie notes of `first` to the same pitches in `second` (the next chord in the same staff and voice).
    // MuseScore's tie command does not refuse a note without a matching pitch in the next chord: it inserts
    // a new tied note and overwrites the music after it. So only notes whose pitch is in both chords are
    // selected. Returns { error } when nothing can be tied, else the tied, already tied and skipped pitches.
    // Throws when MuseScore did not make a tie, which rolls the whole action back.
    function tieMatchingNotes(first, second, firstTick, staffIdx, requested) {
        var firstPitches = chordPitches(first);
        var secondPitches = chordPitches(second);
        var candidates = requested || firstPitches;
        var toTie = [];
        var alreadyTied = [];
        var skipped = [];
        var seen = [];
        for (var i = 0; i < candidates.length; i++) {
            var pitch = candidates[i];
            if (seen.indexOf(pitch) >= 0) continue;
            seen.push(pitch);
            var note = noteWithPitch(first, pitch);
            if (!note || secondPitches.indexOf(pitch) < 0) {
                skipped.push(pitch);
            } else if (note.tieForward) {
                alreadyTied.push(pitch);
            } else {
                toTie.push(note);
            }
        }
        if (toTie.length === 0 && alreadyTied.length === 0) {
            return {
                error: "No pitch to tie: the chord at the cursor has [" + firstPitches.join(", ") +
                    "], the next chord has [" + secondPitches.join(", ") + "]" +
                    (requested ? ", requested [" + requested.join(", ") + "]" : "")
            };
        }

        if (toTie.length > 0) {
            curScore.selection.clear();
            for (var t = 0; t < toTie.length; t++) curScore.selection.select(toTie[t], t > 0);
            cmd("tie");
        }

        // Check the result on a fresh cursor
        var check = createCursor({ startTick: firstTick, startStaff: staffIdx });
        var tied = [];
        for (var n = 0; n < toTie.length; n++) {
            var tiedNote = noteWithPitch(check.element, toTie[n].pitch);
            if (!tiedNote || !tiedNote.tieForward) {
                throw new Error("MuseScore did not tie pitch " + toTie[n].pitch);
            }
            tied.push(toTie[n].pitch);
        }
        return { tied: tied, alreadyTied: alreadyTied, skipped: skipped };
    }

    // Put the cursor on the element at `tick` and return the new cursor state. MuseScore applies a new
    // selection only when the command ends, so reading it back here (syncStateToSelection) would still give
    // the old one. The state is built directly instead, as nextElement does.
    // The tick right after the chord or rest at `tick`: past its actual duration (which counts tuplets) and,
    // with followTies, past the tied parts MuseScore splits a note into when it crosses a barline.
    function tickAfter(tick, staffIdx, followTies, voice) {
        var t = tick;
        while (true) {
            var el = createCursor({ startTick: t, startStaff: staffIdx, voice: voice }).element;
            if (!el || !el.actualDuration || el.actualDuration.ticks <= 0) return t;
            t += el.actualDuration.ticks;
            var tied = followTies && el.notes && el.notes.length > 0 && el.notes[0].tieForward;
            if (!tied) return t;
        }
    }

    // moveCursorTo for a cursor that advances: at the end of the score a measure is appended first, so the
    // next note has a place (as nextElement does at the last note) instead of overwriting the one before.
    function advanceCursorTo(tick, staffIdx, voice) {
        if (tick >= curScore.lastSegment.tick) cmd("append-measure");
        return moveCursorTo(tick, staffIdx, voice);
    }

    function moveCursorTo(tick, staffIdx, voice) {
        var cursor = createCursor({ startTick: tick, startStaff: staffIdx, voice: voice });
        var element = processElement(cursor.element);
        var ticks = element ? element.durationTicks : 0;
        curScore.selection.clear();
        if (ticks > 0) curScore.selection.selectRange(tick, tick + ticks, staffIdx, staffIdx + 1);
        if (element) element.startTick = tick;
        var staffMap = {};
        staffMap["staff" + staffIdx] = element ? [element] : [];
        selectionState = {
            startStaff: staffIdx,
            endStaff: staffIdx + 1,
            startTick: tick,
            elements: staffMap,
            totalDuration: ticks,
            voice: cursor.voice
        };
        return selectionState;
    }

    function tieMessage(result) {
        return "Tied " + (result.tied.length ? "pitch " + result.tied.join(", ") : "nothing new") +
            (result.alreadyTied.length ? " (already tied: " + result.alreadyTied.join(", ") + ")" : "");
    }

    // Tie notes of the chord at the cursor to the same pitches in the next chord (same staff and voice).
    // Afterwards the cursor is on the second chord, so another addTie continues a tie chain.
    function addTie(params) {
        params = params || {};

        return executeWithUndo(function() {
            syncStateToSelection();

            var cursor = createCursor({ startTick: selectionState.startTick, startStaff: selectionState.startStaff, voice: selectionState.voice || 0 });
            var first = cursor.element;
            var firstTick = cursor.tick;
            if (!first || first.name !== "Chord") {
                return { error: "No note or chord at the cursor to tie from" };
            }
            if (!cursor.next() || !cursor.element) {
                return { error: "No note or chord after the cursor to tie to" };
            }
            var second = cursor.element;
            var secondTick = cursor.tick;
            var staffIdx = cursor.staffIdx;
            if (second.name !== "Chord") {
                return { error: "The element after the cursor is a rest: a tie needs a note of the same pitch" };
            }

            var requested = params.pitches && params.pitches.length ? params.pitches : null;
            var result = tieMatchingNotes(first, second, firstTick, staffIdx, requested);
            if (result.error) return result;

            return {
                success: true,
                message: tieMessage(result),
                tiedPitches: result.tied,
                alreadyTied: result.alreadyTied,
                skippedPitches: result.skipped,
                currentSelection: moveCursorTo(secondTick, staffIdx, cursor.voice)
            };
        });
    }

    // Write the next note or chord at the cursor, tied to the chord before the cursor: like "+" in
    // MuseScore's note input. The new chord gets the given duration and the pitches of the chord before,
    // or only the given ones, plus extraPitches without a tie. The whole chord is written before tying:
    // MuseScore treats tied chords as one, so a pitch added to the second chord after the tie would also be
    // added (and tied) to the first. Writing and tying are one undo step; a failed tie removes the note again.
    function addTiedNote(params) {
        var validation = validateParams(params, ["duration", "advanceCursorAfterAction"]);
        if (!validation.valid) return validation;
        if (!params.duration.numerator || !params.duration.denominator) {
            return { error: "Duration must be specified as { numerator: int, denominator: int }" };
        }

        return executeWithUndo(function() {
            syncStateToSelection();
            var voiceError = setCursorVoice(params);
            if (voiceError) return voiceError;

            var cursor = createCursor({ startTick: selectionState.startTick, startStaff: selectionState.startStaff, voice: selectionState.voice || 0 });
            var tick = cursor.tick;
            var staffIdx = cursor.staffIdx;
            if (!cursor.prev() || !cursor.element || cursor.element.name !== "Chord") {
                return { error: "No note or chord before the cursor to tie from" };
            }
            var previousTick = cursor.tick;
            var previousPitches = chordPitches(cursor.element);

            var pitches = [];
            var missing = [];
            var requested = params.pitches && params.pitches.length ? params.pitches : previousPitches;
            for (var i = 0; i < requested.length; i++) {
                if (pitches.indexOf(requested[i]) >= 0) continue;
                if (previousPitches.indexOf(requested[i]) < 0) missing.push(requested[i]);
                else pitches.push(requested[i]);
            }
            if (missing.length > 0) {
                return {
                    error: "Pitch " + missing.join(", ") + " is not in the chord before the cursor [" +
                        previousPitches.join(", ") + "]: a tie needs the same pitch"
                };
            }

            var chordPitchList = pitches.slice();
            var extra = params.extraPitches || [];
            for (var x = 0; x < extra.length; x++) {
                if (chordPitchList.indexOf(extra[x]) < 0) chordPitchList.push(extra[x]);
            }

            // Write the whole new chord first, as addNote does
            var writer = createCursor({ startTick: tick, startStaff: staffIdx, voice: cursor.voice });
            writer.setDuration(params.duration.numerator, params.duration.denominator);
            writer.addNote(chordPitchList[0], false);
            for (var p = 1; p < chordPitchList.length; p++) {
                writer.rewindToTick(tick);
                writer.addNote(chordPitchList[p], true);
            }

            var previous = createCursor({ startTick: previousTick, startStaff: staffIdx, voice: cursor.voice }).element;
            var written = createCursor({ startTick: tick, startStaff: staffIdx, voice: cursor.voice }).element;
            var result = tieMatchingNotes(previous, written, previousTick, staffIdx, pitches);
            if (result.error) throw new Error(result.error);  // rolls the written chord back as well

            // Advancing skips the whole written duration: a note longer than the rest of the bar is split by
            // MuseScore into tied notes, and the cursor must not land on the second part
            var target = tick;
            if (params.advanceCursorAfterAction) {
                target = tick + 1920 * params.duration.numerator / params.duration.denominator;
            }

            return {
                success: true,
                message: "Added tied " + (chordPitchList.length > 1 ? "chord " : "note ") + chordPitchList.join(", ") +
                    (chordPitchList.length > pitches.length ? " (tied: " + pitches.join(", ") + ")" : ""),
                tiedPitches: result.tied,
                currentSelection: moveCursorTo(target, staffIdx, cursor.voice)
            };
        });
    }

    function addRest(params) {
        var validation = validateParams(params, ["duration", "advanceCursorAfterAction"]);
        if (!validation.valid) return validation;

        if (!params.duration.numerator || !params.duration.denominator) {
            return { error: "Duration must be specified as { numerator: int, denominator: int }" };
        }

        return executeWithUndo(function() {
            syncStateToSelection();
            var voiceError = setCursorVoice(params);
            if (voiceError) return voiceError;
            
            var cursor = createCursor();
            cursor.setDuration(params.duration.numerator, params.duration.denominator);
            cursor.addRest();
            cursor.rewindToTick(selectionState.startTick);

            if (params.advanceCursorAfterAction) {
                cursor.next();
            }

            var element = processElement(cursor.element);
            var startTick = cursor.tick;
            var staffIdx = cursor.staffIdx;

            curScore.selection.clear();
            curScore.selection.selectRange(startTick, startTick + element.durationTicks, staffIdx, staffIdx + 1);

            selectionState = {
                startStaff: staffIdx,
                endStaff: staffIdx + 1,
                startTick: startTick,
                elements: [element],
                totalDuration: element.durationTicks,
                voice: cursor.voice
            };

            return { success: true, message: "Rest added", currentSelection: selectionState };
        });
    }

    function addTuplet(params) {
        var validation = validateParams(params, ["ratio", "duration", "advanceCursorAfterAction"]);
        if (!validation.valid) return validation;

        if (!params.ratio.numerator || !params.ratio.denominator || 
            !params.duration.numerator || !params.duration.denominator) {
            return { error: "Ratio and duration must be specified as { numerator: int, denominator: int }" };
        }
        
        return executeWithUndo(function() {
            syncStateToSelection();
            var voiceError = setCursorVoice(params);
            if (voiceError) return voiceError;

            var cursor = createCursor();
            var startTick = cursor.tick;
            var staffIdx = cursor.staffIdx;
            cursor.setDuration(params.duration.numerator, params.duration.denominator);

            var ratio = fraction(params.ratio.numerator, params.ratio.denominator);
            var duration = fraction(params.duration.numerator, params.duration.denominator);

            cursor.addTuplet(ratio, duration);

            // Without advancing, the cursor stays on the tuplet's first slot, so the following addNotes fill it
            // slot by slot. Advancing moves past the whole tuplet (duration is its total length). The state is
            // built from the position, as in addNote, and MuseScore's selection follows it.
            var currentSelection = params.advanceCursorAfterAction
                ? advanceCursorTo(startTick + 1920 * params.duration.numerator / params.duration.denominator, staffIdx, cursor.voice)
                : moveCursorTo(startTick, staffIdx, cursor.voice);
            return {
                success: true,
                message: "Tuplet " + params.ratio.numerator + ":" + params.ratio.denominator + " added",
                currentSelection: currentSelection
            };
        });
    }

    // One entry per chord from the cursor; rests are skipped and take no entry.
    //   "Hel-"     a syllable ending in "-" is joined to the next syllable with a hyphen
    //   "" or "_"  the chord gets no syllable: the previous one is held over it (a melisma),
    //              drawn as an extender line unless that syllable is hyphenated
    // No Lyrics element is ever created with empty text: MuseScore never keeps one itself, and
    // typing "_" (the extender key) into a score holding such placeholders crashed MuseScore.
    function addLyrics(params) {
        if (!params.lyrics || !Array.isArray(params.lyrics) || params.lyrics.length === 0) {
            return { error: "Lyrics must be specified as an array of strings" };
        }

        return executeWithUndo(function() {
            syncStateToSelection();

            var cursor = createCursor({
                startTick: selectionState.startTick,
                startStaff: selectionState.startStaff
            });

            var lyricsArray = params.lyrics.slice();
            var verse = params.verse || 0;
            var addedCount = 0;
            var heldCount = 0;
            var skippedCount = 0;
            var previous = null;  // last syllable placed: { lyric, tick, hyphen }

            while (cursor.element && lyricsArray.length > 0) {
                var element = cursor.element;

                if (element.type === Element.CHORD || element.name === "Chord") {
                    var text = String(lyricsArray.shift());
                    if (text === "" || text === "_") {
                        // lyricTicks runs from the syllable to the start of the last chord it is held over
                        if (previous && !previous.hyphen) {
                            previous.lyric.lyricTicks = fraction(cursor.tick - previous.tick, 1920);
                        }
                        heldCount++;
                    } else {
                        var hyphen = text.length > 1 && text.charAt(text.length - 1) === "-";
                        if (hyphen) text = text.slice(0, -1);
                        var inWord = previous !== null && previous.hyphen;

                        var lyr = newElement(Element.LYRICS);
                        lyr.text = text;
                        lyr.verse = verse;
                        lyr.syllabic = hyphen ? (inWord ? Lyrics.MIDDLE : Lyrics.BEGIN)
                                              : (inWord ? Lyrics.END : Lyrics.SINGLE);
                        cursor.add(lyr);
                        previous = { lyric: lyr, tick: cursor.tick, hyphen: hyphen };
                        addedCount++;
                    }
                } else if (element.type === Element.REST || element.name === "Rest") {
                    skippedCount++;
                }

                if (!cursor.next()) break;
            }
            
            var finalElement = (cursor.element ? processElement(cursor.element) : null)
                || (selectionState.elements && selectionState.elements[0])
                || null;
            var finalTick = cursor.tick;
            var staffIdx = cursor.staffIdx;
            var finalDur = (finalElement && finalElement.durationTicks) || selectionState.totalDuration || 0;

            selectionState = {
                startStaff: staffIdx,
                endStaff: staffIdx + 1,
                startTick: finalTick,
                elements: finalElement ? [finalElement] : [],
                totalDuration: finalDur
            };

            curScore.selection.clear();
            if (finalDur > 0) {
                curScore.selection.selectRange(finalTick, finalTick + finalDur, staffIdx, staffIdx + 1);
            }
            
            var message = `Added ${addedCount} lyrics`;
            if (heldCount > 0) message += `, held ${heldCount} notes`;
            if (skippedCount > 0) message += `, skipped ${skippedCount} rests`;
            if (lyricsArray.length > 0) message += `, ${lyricsArray.length} lyrics remaining`;

            return {
                success: true,
                message: message,
                addedCount: addedCount,
                heldCount: heldCount,
                skippedCount: skippedCount,
                remainingLyrics: lyricsArray,
                currentSelection: selectionState
            };
        });
    }

    // ========================================
    // MEASURE OPERATIONS
    // ========================================

    function appendMeasure(params) {
        return executeWithUndo(function() {
            var count = params && params.count || 1;
            
            for (var i = 0; i < count; i++) {
                cmd("append-measure");
            }
            
            return { 
                success: true, 
                message: count + " measure(s) appended",
                currentSelection: selectionState
            };
        });
    }

    function insertMeasure(params) {
        return executeWithUndo(function() {
            cmd("insert-measure");
            syncStateToSelection();
            
            return { 
                success: true, 
                message: "Measure inserted",
                currentSelection: selectionState
            };
        });
    }

    function deleteSelection(params) {
        return executeWithUndo(function() {
            if (params && params.measure) {
                var range = measureRange({ startMeasure: params.measure });
                if (!range.valid) return range;
                selectMeasureRange(range);
            }
            
            cmd("delete");
            
            return { 
                success: true, 
                message: "Selection deleted",
                currentSelection: selectionState
            };
        });
    }

    // Remove whole measures (all staves). Runs MuseScore's own "Remove selected range"
    // action, which manages its own undo step, so it is not wrapped in executeWithUndo.
    // Delete whole measures. Measures inside a multi-measure rest can't be selected (time-delete then does
    // nothing and reports no error), so multi-measure rests are switched off meanwhile; the measure count is
    // checked afterwards.
    function deleteMeasures(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange({ startMeasure: params.startMeasure, endMeasure: params.endMeasure });
        if (!range.valid) return range;
        var before = curScore.nmeasures;
        var expected = range.endMeasure - range.startMeasure + 1;
        if (expected >= before) return { error: "A score must keep at least one measure" };

        var mmRests = curScore.style ? curScore.style.value("createMultiMeasureRests") : false;
        try {
            if (mmRests) {
                setStyle({ key: "createMultiMeasureRests", value: false });
                range = measureRange({ startMeasure: params.startMeasure, endMeasure: params.endMeasure });
            }
            selectMeasureRange(range);
            cmd("time-delete");
        } finally {
            curScore.selection.clear();
            selectionState = { startStaff: 0, endStaff: 1, startTick: 0, voice: 0, elements: {} };
            if (mmRests) setStyle({ key: "createMultiMeasureRests", value: true });
        }

        var deleted = before - curScore.nmeasures;
        if (deleted !== expected) {
            return { error: "MuseScore deleted " + deleted + " of the " + expected + " measures " + range.startMeasure +
                     "-" + range.endMeasure + " (the score now has " + curScore.nmeasures + "). Select them in " +
                     "MuseScore and press Ctrl+Del." };
        }
        return {
            success: true,
            message: "Deleted measures " + range.startMeasure + "-" + range.endMeasure +
                     "; later measures are renumbered. Cursor reset to the start of the score.",
            numMeasures: curScore.nmeasures
        };
    }

    // ========================================
    // STAFF & INSTRUMENT OPERATIONS
    // ========================================

    function addInstrument(params) {
        var validation = validateParams(params, ["instrumentId"]);
        if (!validation.valid) return validation;
        
        return executeWithUndo(function() {
            curScore.appendPart(params.instrumentId);
            return { success: true, message: "Instrument " + params.instrumentId + " added" };
        });
    }

    function staffIndex(params) {
        if (!curScore) return { error: "No score open" };
        if (params.staff === undefined || params.staff === null) return { error: "Missing required parameters: staff" };
        if (params.staff < 0 || params.staff >= curScore.nstaves || params.staff !== Math.floor(params.staff)) {
            return { error: "Invalid staff " + params.staff + " (score has " + curScore.nstaves + " staves)" };
        }
        return { valid: true, staff: curScore.staves[params.staff] };
    }

    function getStaffMetadata(params) {
        var check = staffIndex(params || {});
        if (!check.valid) return check;
        var parts = staffParts();
        var part = parts[params.staff];
        var staff = check.staff;
        return {
            success: true,
            staff: params.staff,
            name: "staff" + params.staff,
            partName: part ? (part.longName || part.partName || "") : "",
            shortName: part ? (part.shortName || "") : (staff.shortName || ""),
            instrumentId: part ? (part.instrumentId || "") : "",
            isDrums: part ? isDrumPart(part) : false,
            visible: !staff.invisible
        };
    }

    function setStaffVisibility(params) {
        var check = staffIndex(params || {});
        if (!check.valid) return check;
        if (params.visible === undefined || params.visible === null) return { error: "Missing required parameters: visible" };
        return executeWithUndo(function() {
            check.staff.invisible = !params.visible;
            return { success: true, staff: params.staff, visible: !check.staff.invisible };
        });
    }

    function listParts() {
        if (!curScore) return { error: "No score open" };
        var parts = curScore.parts || [];
        var result = [];
        for (var p = 0; p < parts.length; p++) {
            var part = parts[p];
            var staves = [];
            for (var s = Math.floor(part.startTrack / 4); s < Math.ceil(part.endTrack / 4); s++) staves.push(s);
            result.push({ index: p, name: part.longName || part.partName || "", shortName: part.shortName || "", instrumentId: part.instrumentId || "", isDrums: isDrumPart(part), staves: staves });
        }
        return { success: true, parts: result };
    }

    function setTimeSignature(params) {
        var validation = validateParams(params, ["numerator", "denominator"]);
        if (!validation.valid) return validation;
        
        return executeWithUndo(function() {
            var cursor = createCursor();
            var currTick = cursor.tick;
            var currStaff = cursor.staffIdx;

            var ts = newElement(Element.TIMESIG);
            ts.timesig = fraction(params.numerator, params.denominator);
            cursor.add(ts);

            return { 
                success: true, 
                message: "Time signature set to " + params.numerator + "/" + params.denominator
            };
        });
    }

    function notationCursor() {
        syncStateToSelection();
        return createCursor({ startTick: selectionState.startTick, startStaff: selectionState.startStaff,
                              voice: selectionState.voice || 0 });
    }

    function addDynamic(params) {
        var validation = validateParams(params, ["dynamic"]);
        if (!validation.valid) return validation;
        if (!params.dynamic || typeof params.dynamic !== "string") return { error: "Dynamic must be non-empty text" };
        return executeWithUndo(function() {
            var cursor = notationCursor();
            var dynamic = newElement(Element.DYNAMIC);
            dynamic.text = params.dynamic;
            cursor.add(dynamic);
            return { success: true, message: "Dynamic " + params.dynamic + " added" };
        });
    }

    function countHairpins() {
        var n = 0;
        var spanners = curScore.spanners || [];
        for (var i = 0; i < spanners.length; i++) {
            if (spanners[i].name === "Hairpin" || spanners[i].name === "HairPin") n++;
        }
        return n;
    }

    // Built with MuseScore's own crescendo/decrescendo actions on the selected range. Creating a Hairpin
    // with newElement() and cursor.add() makes MuseScore log "Segment::add() unknown HairPin" and leaves a
    // corrupt spanner behind (the call still "succeeded"), which is what later crashes it. The result is
    // checked by counting the score's hairpins before and after.
    function addHairpin(params) {
        var validation = validateParams(params, ["hairpin"]);
        if (!validation.valid) return validation;
        if (!curScore) return { error: "No score open" };
        if (params.hairpin !== "crescendo" && params.hairpin !== "diminuendo") {
            return { error: "Hairpin must be 'crescendo' or 'diminuendo'" };
        }
        syncStateToSelection();
        if (!curScore.selection.startSegment || !curScore.selection.endSegment) {
            return { error: "Hairpin requires a range selection of at least two notes or one whole bar: use select_custom_range or go_to_measure first" };
        }
        var before = countHairpins();
        cmd(params.hairpin === "crescendo" ? "crescendo" : "decrescendo");
        if (countHairpins() <= before) {
            return { error: "MuseScore did not add a " + params.hairpin + " hairpin to the selection" };
        }
        return { success: true, message: params.hairpin + " hairpin added", hairpins: countHairpins() };
    }

    function setClef(params) {
        var validation = validateParams(params, ["clef"]);
        if (!validation.valid) return validation;
        var ct = typeof ClefType !== "undefined" ? ClefType : {};
        var clefs = {
            treble: ct.G !== undefined ? ct.G : 0,
            treble_8vb: ct.G8_VB !== undefined ? ct.G8_VB : 1,
            treble_8va: ct.G8_VA !== undefined ? ct.G8_VA : 2,
            bass: ct.F !== undefined ? ct.F : 20,
            bass_8vb: ct.F8_VB !== undefined ? ct.F8_VB : 21,
            bass_8va: ct.F8_VA !== undefined ? ct.F8_VA : 22,
            alto: ct.C3 !== undefined ? ct.C3 : 11,
            tenor: ct.C4 !== undefined ? ct.C4 : 12,
            soprano: ct.C1 !== undefined ? ct.C1 : 9,
            mezzo_soprano: ct.C2 !== undefined ? ct.C2 : 10,
            baritone: ct.C5 !== undefined ? ct.C5 : 13,
            percussion: percussionClefValue(),
            tab: ct.TAB !== undefined ? ct.TAB : 31
        };
        if (clefs[params.clef] === undefined) return { error: "Unknown clef: " + params.clef };
        return executeWithUndo(function() {
            var cursor = notationCursor();
            var clef = newElement(Element.CLEF);
            clef.clefType = clefs[params.clef];
            cursor.add(clef);
            return { success: true, message: "Clef " + params.clef + " added" };
        });
    }

    function percussionClefValue() {
        try { return ClefType.PERCUSSION; } catch (e) { return 4; }
    }

    function setKeySignature(params) {
        var validation = validateParams(params, ["fifths"]);
        if (!validation.valid) return validation;
        if (params.fifths < -7 || params.fifths > 7 || params.fifths !== Math.floor(params.fifths)) {
            return { error: "Key signature fifths must be an integer from -7 to 7" };
        }
        if (params.mode !== undefined && params.mode !== "major" && params.mode !== "minor") {
            return { error: "Key signature mode must be 'major' or 'minor'" };
        }
        return executeWithUndo(function() {
            var cursor = notationCursor();
            var tick = cursor.tick;
            var mode = params.mode === "minor" ? 1 : 0;
            for (var s = 0; s < curScore.nstaves; s++) {
                var existing = createCursor({ startTick: tick, startStaff: s }).element;
                if (existing && existing.name === "KeySig") removeElement(existing);
                var key = newElement(Element.KEYSIG);
                key.key = params.fifths;
                try { key.concertKey = params.fifths; } catch (e1) {}
                try {
                    if (typeof KeyMode !== "undefined") key.mode = (mode === 1 ? KeyMode.MINOR : KeyMode.MAJOR);
                    else key.mode = mode;
                } catch (e2) {}
                var kc = createCursor({ startTick: tick, startStaff: s });
                try { kc.rewindToTick(tick); } catch (e3) {}
                kc.add(key);
            }
            var read = keyStateAt(tick, 0);
            // MuseScore 4 uses its own KeyMode enum for key.mode, so only the
            // fifths count is compared; mode is reported as requested.
            // keyStateAt walks segments from the first chord/rest, so it cannot
            // see a key signature at tick 0. Report a mismatch without rolling back.
            var warn = (read.fifths !== params.fifths)
                ? "Read-back could not confirm the key signature; verify it in the score." : undefined;
            return { success: true, fifths: params.fifths, mode: mode === 1 ? "minor" : "major", startTick: tick, warning: warn };
        });
    }

    function getKeySignature(params) {
        if (!curScore) return { error: "No score open" };
        var tick = selectionState.startTick || 0;
        if (params && params.measure !== undefined) {
            var range = measureRange({ startMeasure: params.measure });
            if (!range.valid) return range;
            tick = range.startTick;
        }
        var state = keyStateAt(tick, 0);
        return { success: true, fifths: state.fifths, mode: state.mode === 1 ? "minor" : "major", startTick: tick };
    }

    // Select exactly one note of the chord at the cursor, for the actions below that act on the selection.
    function selectCursorNote() {
        syncStateToSelection();
        var cursor = notationCursor();
        var chord = cursor.element;
        if (!chord || chord.name !== "Chord" || !chord.notes || chord.notes.length === 0) return null;
        curScore.selection.clear();
        curScore.selection.select(chord.notes[chord.notes.length - 1], false);
        return { chord: chord, cursor: cursor };
    }

    // Grace notes are made with MuseScore's own grace-note actions, never by constructing a chord:
    // newElement(Element.CHORD) can terminate MuseScore.
    function addGraceNote(params) {
        if (!curScore) return { error: "No score open" };
        var kind = (params && params.kind) || (params && params.slash === false ? "appoggiatura" : "acciaccatura");
        var actions = {
            acciaccatura: "acciaccatura",
            appoggiatura: "appoggiatura",
            grace4: "grace4",
            grace16: "grace16",
            grace32: "grace32",
            grace8_after: "grace8after",
            grace16_after: "grace16after",
            grace32_after: "grace32after"
        };
        var action = actions[kind];
        if (!action) return { error: "Unknown grace note kind: " + kind };
        var target = selectCursorNote();
        if (!target) return { error: "A grace note requires a chord at the cursor" };
        var tick = target.cursor.tick;
        var staffIdx = target.cursor.staffIdx;
        var voice = target.cursor.voice;
        cmd(action);
        if (params && params.pitch !== undefined && params.pitch !== null) {
            if (params.pitch < 0 || params.pitch > 127 || params.pitch !== Math.floor(params.pitch)) {
                return { error: "Grace note pitch must be an integer from 0 to 127" };
            }
            executeWithUndo(function() {
                var check = createCursor({ startTick: tick, startStaff: staffIdx, voice: voice }).element;
                if (check && check.graceNotes && check.graceNotes.length > 0) {
                    var gc = check.graceNotes[check.graceNotes.length - 1];
                    if (gc.notes && gc.notes.length > 0) {
                        var tpc = keyAwareTpc(params.pitch, tick, staffIdx);
                        gc.notes[0].pitch = params.pitch;
                        gc.notes[0].tpc1 = tpc;
                        gc.notes[0].tpc2 = tpc;
                    }
                }
                return { success: true };
            });
        }
        return { success: true, message: "Grace note (" + kind + ") added", kind: kind };
    }

    // Single-chord tremolo via Element.TREMOLO_SINGLECHORD (1-4 slashes).
    function addTremolo(params) {
        var validation = validateParams(params, ["slashes"]);
        if (!validation.valid) return validation;
        if (!curScore) return { error: "No score open" };
        if (params.slashes < 1 || params.slashes > 4 || params.slashes !== Math.floor(params.slashes)) {
            return { error: "slashes must be an integer from 1 to 4" };
        }
        var target = selectCursorNote();
        if (!target) return { error: "A tremolo requires a chord at the cursor" };
        var tt = typeof TremoloType !== "undefined" ? TremoloType : {};
        var types = {
            1: tt.R8 !== undefined ? tt.R8 : 0,
            2: tt.R16 !== undefined ? tt.R16 : 1,
            3: tt.R32 !== undefined ? tt.R32 : 2,
            4: tt.R64 !== undefined ? tt.R64 : 3
        };
        return executeWithUndo(function() {
            var trem = newElement(Element.TREMOLO_SINGLECHORD);
            trem.tremoloType = types[params.slashes];
            target.cursor.add(trem);
            return { success: true, slashes: params.slashes, kind: (params && params.kind) || "single" };
        });
    }

    function setGhostNote(params) {
        if (!curScore) return { error: "No score open" };
        var ghost = params && params.ghost !== undefined ? !!params.ghost : true;
        return executeWithUndo(function() {
            var chords = selectedChords(false);
            if (!chords.length) return { error: "No selected notes to mark" };
            var changed = 0;
            for (var c = 0; c < chords.length; c++) {
                var notes = chords[c].notes || [];
                for (var n = 0; n < notes.length; n++) {
                    notes[n].ghost = ghost;
                    changed++;
                }
            }
            return { success: true, ghost: ghost, changed: changed, message: (ghost ? "Marked " : "Unmarked ") + changed + " ghost note(s)" };
        });
    }

    function respellNotes(params) {
        if (!curScore) return { error: "No score open" };
        var mode = (params && params.mode) || "auto";
        var actions = { auto: "pitch-spell", sharps: "pitch-spell-sharps", flats: "pitch-spell-flats" };
        var action = actions[mode];
        if (!action) return { error: "Unknown respell mode: " + mode + ". Use auto, sharps, or flats" };
        syncStateToSelection();
        cmd(action);
        return { success: true, mode: mode, message: "Respelled selected notes (" + mode + ")" };
    }

    function selectedChords(single) {
        syncStateToSelection();
        var result = [];
        var endTick = selectionState.endTick || (selectionState.startTick + 1);
        var startStaff = selectionState.startStaff;
        var endStaff = selectionState.endStaff || (startStaff + 1);
        var cursor = createCursor({ startTick: 0, startStaff: startStaff });
        var segment = cursor.segment;
        while (segment && segment.tick < endTick) {
            if (segment.tick >= selectionState.startTick) {
                for (var staff = startStaff; staff < endStaff; staff++) {
                    for (var voice = 0; voice < 4; voice++) {
                        var element = segment.elementAt(staff * 4 + voice);
                        if (element && element.name === "Chord" && (!single || (result.length === 0 && staff === startStaff))) {
                            result.push(element);
                        }
                    }
                }
            }
            segment = segment.next;
        }
        return result;
    }

    function pitchTpc(pitch) {
        return [14, 21, 16, 23, 18, 13, 20, 15, 22, 17, 24, 19][pitch % 12];
    }

    function editNote(params) {
        if (params.pitch === undefined && params.duration === undefined) return { error: "Edit requires pitch or duration" };
        if (params.pitch !== undefined && (params.pitch < 0 || params.pitch > 127 || params.pitch !== Math.floor(params.pitch))) {
            return { error: "Pitch must be an integer from 0 to 127" };
        }
        if (params.duration !== undefined && (!params.duration.numerator || !params.duration.denominator)) {
            return { error: "Duration must be specified as { numerator: int, denominator: int }" };
        }
        return executeWithUndo(function() {
            var chords = selectedChords(true);
            if (chords.length !== 1) return { error: "Edit note requires exactly one selected chord" };
            var chord = chords[0];
            if (!chord.notes || chord.notes.length !== 1) return { error: "Edit note requires a single-note chord" };
            if (params.pitch !== undefined) {
                var tpc = keyAwareTpc(params.pitch, selectionState.startTick || 0, selectionState.startStaff || 0);
                chord.notes[0].pitch = params.pitch;
                chord.notes[0].tpc1 = tpc;
                chord.notes[0].tpc2 = tpc;
            }
            if (params.duration !== undefined) chord.duration = fraction(params.duration.numerator, params.duration.denominator);
            return { success: true, message: "Selected note edited" };
        });
    }

    function transposeSelectedNotes(params) {
        var validation = validateParams(params, ["semitones"]);
        if (!validation.valid) return validation;
        if (params.semitones < -127 || params.semitones > 127 || params.semitones !== Math.floor(params.semitones)) {
            return { error: "Transpose semitones must be an integer from -127 to 127" };
        }
        return executeWithUndo(function() {
            var chords = selectedChords(false);
            if (!chords.length) return { error: "Transpose requires at least one selected chord" };
            var tick = selectionState.startTick || 0;
            var staffIdx = selectionState.startStaff || 0;
            var changed = 0;
            for (var c = 0; c < chords.length; c++) {
                for (var n = 0; n < chords[c].notes.length; n++) {
                    var pitch = chords[c].notes[n].pitch + params.semitones;
                    if (pitch < 0 || pitch > 127) return { error: "Transpose would move a note outside MIDI pitch range" };
                    var tpc = keyAwareTpc(pitch, tick, staffIdx);
                    chords[c].notes[n].pitch = pitch;
                    chords[c].notes[n].tpc1 = tpc;
                    chords[c].notes[n].tpc2 = tpc;
                    changed++;
                }
            }
            return { success: true, message: "Transposed " + changed + " notes by " + params.semitones + " semitones" };
        });
    }

    function setTempo(params) {
        if (!params || (params.bpm === undefined && !params.text)) {
            return { error: "Missing required parameters: bpm or text" };
        }
        var cursorParams = undefined;
        if (params.measure !== undefined && params.measure !== null) {
            var range = measureRange({ startMeasure: params.measure, startStaff: 0, endStaff: 1 });
            if (!range.valid) return range;
            cursorParams = { startTick: range.startTick, startStaff: 0 };
        }
        var unitGlyphs = {
            quarter: "♩",
            dotted_quarter: "♩.",
            half: "𝅗𝅥",
            dotted_half: "𝅗𝅥.",
            eighth: "♪",
            dotted_eighth: "♪."
        };
        var unitMultipliers = {
            quarter: 1.0,
            dotted_quarter: 1.5,
            half: 2.0,
            dotted_half: 3.0,
            eighth: 0.5,
            dotted_eighth: 0.75
        };
        var unit = params.beatUnit || "quarter";
        var glyph = unitGlyphs[unit] || "♩";
        var mult = unitMultipliers[unit] || 1.0;

        return executeWithUndo(function() {
            var cursor = createCursor(cursorParams);
            var tempo = newElement(Element.TEMPO_TEXT);
            if (params.bpm !== undefined && params.bpm !== null) {
                tempo.tempo = (params.bpm * mult) / 60.0;
                tempo.text = (params.text ? params.text + " " : "") + glyph + " = " + params.bpm;
            } else {
                tempo.text = String(params.text);
            }
            cursor.add(tempo);
            return { success: true, message: "Tempo set to " + tempo.text };
        });
    }

    function addGradualTempoChange(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["startMeasure"]);
        if (!validation.valid) return validation;
        var staff = params.staff || 0;
        var range = measureRange({
            startMeasure: params.startMeasure,
            endMeasure: params.endMeasure || params.startMeasure,
            startStaff: staff,
            endStaff: staff + 1
        });
        if (!range.valid) return range;
        var text = (params && params.text) || "rit.";
        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: range.startTick, startStaff: staff });
            var gt = newElement(Element.GRADUAL_TEMPO_CHANGE);
            gt.beginText = text;
            gt.spannerTick = fraction(range.startTick, division * 4);
            gt.spannerTicks = fraction(Math.max(division, range.endTick - range.startTick), division * 4);
            gt.spannerTrack2 = staff * 4;
            cursor.add(gt);
            return { success: true, message: "Gradual tempo change '" + text + "' added" };
        });
    }

    // ========================================
    // ADDITIONAL NOTATION SYMBOLS
    // ========================================

    // Helper to resolve a tick/staff span from explicit measure params or current selection.
    function resolveSpannerRange(params) {
        if (params && params.startMeasure !== undefined && params.startMeasure !== null) {
            var staff = params.startStaff !== undefined ? params.startStaff : (params.staff || 0);
            var endStaff = params.endStaff !== undefined ? params.endStaff : (staff + 1);
            var r = measureRange({
                startMeasure: params.startMeasure,
                endMeasure: params.endMeasure || params.startMeasure,
                startStaff: staff,
                endStaff: endStaff
            });
            if (!r.valid) return r;
            return {
                valid: true,
                startTick: r.startTick,
                endTick: r.endTick,
                startStaff: staff,
                endStaff: endStaff
            };
        }
        syncStateToSelection();
        var sTick = selectionState.startTick || 0;
        var dur = selectionState.totalDuration || division;
        var sStaff = selectionState.startStaff || 0;
        var eStaff = selectionState.endStaff || (sStaff + 1);
        return {
            valid: true,
            startTick: sTick,
            endTick: sTick + Math.max(division, dur),
            startStaff: sStaff,
            endStaff: eStaff
        };
    }

    // Add a slur over a measure/staff range or the current selection.
    // Uses Element.SLUR spanner directly so it works on any range including the final measure.
    function addSlur(params) {
        if (!curScore) return { error: "No score open" };
        var span = resolveSpannerRange(params);
        if (!span.valid) return span;
        return executeWithUndo(function() {
            var added = 0;
            for (var s = span.startStaff; s < span.endStaff; s++) {
                // Find the first and last chord in the range on staff s
                var firstTick = null;
                var lastTick = null;
                var cur = createCursor({ startTick: span.startTick, startStaff: s });
                while (cur.segment && cur.tick < span.endTick) {
                    if (cur.element && cur.element.name === "Chord") {
                        if (firstTick === null) firstTick = cur.tick;
                        lastTick = cur.tick;
                    }
                    if (!cur.next()) break;
                }
                if (firstTick === null) continue;
                var slurStart = firstTick;
                var slurTicks = lastTick > firstTick ? (lastTick - firstTick) : division;
                var cursor = createCursor({ startTick: slurStart, startStaff: s });
                var slur = newElement(Element.SLUR);
                slur.spannerTick = fraction(slurStart, division * 4);
                slur.spannerTicks = fraction(slurTicks, division * 4);
                slur.spannerTrack2 = s * 4;
                cursor.add(slur);
                added++;
            }
            if (!added) return { error: "No chords found in range for slur" };
            return { success: true, message: "Slur added", count: added };
        });
    }

    function countSlurs() {
        var n = 0;
        var spanners = curScore.spanners || [];
        for (var i = 0; i < spanners.length; i++) {
            if (spanners[i].name === "Slur") n++;
        }
        return n;
    }

    // Add an ornament at the cursor using MuseScore 4.7 SymId enum values.
    function addOrnament(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["ornament"]);
        if (!validation.valid) return validation;
        var map = {
            trill: SymId.ornamentTrill,
            short_trill: SymId.ornamentShortTrill,
            long_trill: SymId.ornamentTrill,
            mordent: SymId.ornamentMordent,
            inverted_mordent: SymId.ornamentPrallMordent,
            upper_mordent: SymId.ornamentShortTrill,
            lower_mordent: SymId.ornamentMordent,
            turn: SymId.ornamentTurn,
            inverted_turn: SymId.ornamentTurnInverted,
            turn_slash: SymId.ornamentTurnSlash,
            shake: SymId.ornamentShake3,
            haydn: SymId.ornamentHaydn,
            tremblement: SymId.ornamentTremblement
        };
        var symbol = map[params.ornament];
        if (symbol === undefined) return { error: "Unknown ornament: " + params.ornament };
        return executeWithUndo(function() {
            var cursor = notationCursor();
            var ornament = newElement(Element.ORNAMENT);
            ornament.symbol = symbol;
            cursor.add(ornament);
            return { success: true, message: "Ornament " + params.ornament + " added" };
        });
    }

    // Set the note head group (shape) of the selected note(s).
    function setNoteHeadType(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["headType"]);
        if (!validation.valid) return validation;
        var ng = typeof NoteHeadGroup !== "undefined" ? NoteHeadGroup : {};
        var map = {
            normal: ng.HEAD_NORMAL !== undefined ? ng.HEAD_NORMAL : 0,
            cross: ng.HEAD_CROSS !== undefined ? ng.HEAD_CROSS : 1,
            x: ng.HEAD_CROSS !== undefined ? ng.HEAD_CROSS : 1,
            plus: ng.HEAD_PLUS !== undefined ? ng.HEAD_PLUS : 2,
            xcircle: ng.HEAD_XCIRCLE !== undefined ? ng.HEAD_XCIRCLE : 3,
            withx: ng.HEAD_WITHX !== undefined ? ng.HEAD_WITHX : 4,
            triangle: ng.HEAD_TRIANGLE_UP !== undefined ? ng.HEAD_TRIANGLE_UP : 5,
            triangle_up: ng.HEAD_TRIANGLE_UP !== undefined ? ng.HEAD_TRIANGLE_UP : 5,
            triangle_down: ng.HEAD_TRIANGLE_DOWN !== undefined ? ng.HEAD_TRIANGLE_DOWN : 6,
            slashed1: ng.HEAD_SLASHED1 !== undefined ? ng.HEAD_SLASHED1 : 7,
            slashed2: ng.HEAD_SLASHED2 !== undefined ? ng.HEAD_SLASHED2 : 8,
            diamond: ng.HEAD_DIAMOND !== undefined ? ng.HEAD_DIAMOND : 9,
            large_diamond: ng.HEAD_LARGE_DIAMOND !== undefined ? ng.HEAD_LARGE_DIAMOND : 16,
            circle: ng.HEAD_CIRCLED !== undefined ? ng.HEAD_CIRCLED : 11,
            circled: ng.HEAD_CIRCLED !== undefined ? ng.HEAD_CIRCLED : 11,
            slash: ng.HEAD_SLASH !== undefined ? ng.HEAD_SLASH : 15,
            heavy_x: ng.HEAD_HEAVY_CROSS !== undefined ? ng.HEAD_HEAVY_CROSS : 24,
            heavy_cross: ng.HEAD_HEAVY_CROSS !== undefined ? ng.HEAD_HEAVY_CROSS : 24,
            square: ng.HEAD_BREVIS_ALT !== undefined ? ng.HEAD_BREVIS_ALT : 14,
            rectangle: ng.HEAD_BREVIS_ALT !== undefined ? ng.HEAD_BREVIS_ALT : 14,
            sol: ng.HEAD_SOL !== undefined ? ng.HEAD_SOL : 17,
            la: ng.HEAD_LA !== undefined ? ng.HEAD_LA : 18,
            fa: ng.HEAD_FA !== undefined ? ng.HEAD_FA : 19,
            mi: ng.HEAD_MI !== undefined ? ng.HEAD_MI : 20,
            do: ng.HEAD_DO !== undefined ? ng.HEAD_DO : 21,
            re: ng.HEAD_RE !== undefined ? ng.HEAD_RE : 22,
            ti: ng.HEAD_TI !== undefined ? ng.HEAD_TI : 23
        };
        var headGroup = map[params.headType];
        if (headGroup === undefined) return { error: "Unknown note head type: " + params.headType };
        return executeWithUndo(function() {
            var chords = selectedChords(false);
            if (!chords.length) return { error: "No selected notes to change" };
            var changed = 0;
            for (var c = 0; c < chords.length; c++) {
                var notes = chords[c].notes || [];
                for (var n = 0; n < notes.length; n++) {
                    notes[n].headGroup = headGroup;
                    changed++;
                }
            }
            return { success: true, message: "Changed note head type of " + changed + " note(s) to " + params.headType, changed: changed };
        });
    }

    // Set the barline type at the end of a measure using Measure repeat flags
    // and writable BarLine.barlineType + BarLineType enum.
    function setBarline(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "barlineType"]);
        if (!validation.valid) return validation;
        var range = measureRange({ startMeasure: params.measure, startStaff: 0, endStaff: curScore.nstaves });
        if (!range.valid) return range;
        var m = range.lastMeasure;
        var kind = params.barlineType;

        if (kind === "start_repeat" || kind === "end_repeat" || kind === "end_start_repeat") {
            return executeWithUndo(function() {
                if (kind === "start_repeat" || kind === "end_start_repeat") m.repeatStart = true;
                if (kind === "end_repeat" || kind === "end_start_repeat") m.repeatEnd = true;
                return { success: true, message: "Barline " + kind + " set at measure " + params.measure };
            });
        }

        var blt = typeof BarLineType !== "undefined" ? BarLineType : {};
        var types = {
            normal: blt.NORMAL !== undefined ? blt.NORMAL : 1,
            double: blt.DOUBLE !== undefined ? blt.DOUBLE : 2,
            dashed: blt.BROKEN !== undefined ? blt.BROKEN : 8,
            final: blt.END !== undefined ? blt.END : 16,
            dotted: blt.DOTTED !== undefined ? blt.DOTTED : 64,
            reverse_end: blt.REVERSE_END !== undefined ? blt.REVERSE_END : 128,
            heavy: blt.HEAVY !== undefined ? blt.HEAVY : 256,
            double_heavy: blt.DOUBLE_HEAVY !== undefined ? blt.DOUBLE_HEAVY : 512
        };
        var targetType = types[kind];
        if (targetType === undefined) return { error: "Unknown barline type: " + kind };

        return executeWithUndo(function() {
            var bl = barlineElementAt(m);
            if (!bl) return { error: "No barline element found at measure " + params.measure };
            bl.barlineType = targetType;
            return { success: true, message: "Barline " + kind + " set at measure " + params.measure };
        });
    }

    // The BarLine element at the end of a measure (its last segment).
    function barlineElementAt(measure) {
        var seg = measure.firstSegment;
        var last = null;
        while (seg) {
            var el = seg.elementAt(0);
            if (el && el.name === "BarLine") last = el;
            seg = seg.nextInMeasure;
        }
        return last;
    }

    function barlineTypeAt(measure) {
        var last = barlineElementAt(measure);
        return last && typeof last.barlineType !== "undefined" ? last.barlineType : null;
    }

    // Add a pedal marking spanner: sustain, sostenuto, or una_corda.
    function addPedal(params) {
        if (!curScore) return { error: "No score open" };
        var kind = (params && params.pedalType) || "sustain";
        var labels = {
            sustain: "<sym>keyboardPedalPed</sym>",
            sostenuto: "Sost.",
            una_corda: "una corda"
        };
        if (!labels[kind]) return { error: "Unknown pedal type: " + kind };
        var span = resolveSpannerRange(params);
        if (!span.valid) return span;
        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: span.startTick, startStaff: span.startStaff });
            var pedal = newElement(Element.PEDAL);
            pedal.spannerTick = fraction(span.startTick, division * 4);
            pedal.spannerTicks = fraction(Math.max(division, span.endTick - span.startTick), division * 4);
            pedal.spannerTrack2 = span.startStaff * 4;
            try { pedal.beginText = labels[kind]; } catch (e1) {}
            try { pedal.endHookType = 1; } catch (e2) {}
            cursor.add(pedal);
            return { success: true, message: "Pedal " + kind + " added" };
        });
    }

    // Add an ottava spanner (8va, 8vb, 15ma, 15mb, 22ma, 22mb).
    function addOttava(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["ottava"]);
        if (!validation.valid) return validation;
        var ot = typeof OttavaType !== "undefined" ? OttavaType : {};
        var map = {
            "8va": ot.OTTAVA_8VA !== undefined ? ot.OTTAVA_8VA : 0,
            "8vb": ot.OTTAVA_8VB !== undefined ? ot.OTTAVA_8VB : 1,
            "15ma": ot.OTTAVA_15MA !== undefined ? ot.OTTAVA_15MA : 2,
            "15mb": ot.OTTAVA_15MB !== undefined ? ot.OTTAVA_15MB : 3,
            "22ma": ot.OTTAVA_22MA !== undefined ? ot.OTTAVA_22MA : 4,
            "22mb": ot.OTTAVA_22MB !== undefined ? ot.OTTAVA_22MB : 5
        };
        var ottavaType = map[params.ottava];
        if (ottavaType === undefined) return { error: "Unknown ottava: " + params.ottava };
        var span = resolveSpannerRange(params);
        if (!span.valid) return span;
        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: span.startTick, startStaff: span.startStaff });
            var ottava = newElement(Element.OTTAVA);
            ottava.ottavaType = ottavaType;
            ottava.spannerTick = fraction(span.startTick, division * 4);
            ottava.spannerTicks = fraction(Math.max(division, span.endTick - span.startTick), division * 4);
            ottava.spannerTrack2 = span.startStaff * 4;
            cursor.add(ottava);
            return { success: true, message: "Ottava " + params.ottava + " added" };
        });
    }

    // Add an arpeggio to the chord at the cursor using MuseScore 4.7 ArpeggioType values.
    function addArpeggio(params) {
        if (!curScore) return { error: "No score open" };
        var kind = (params && params.kind) || "normal";
        var at = typeof ArpeggioType !== "undefined" ? ArpeggioType : {};
        var map = {
            normal: at.NORMAL !== undefined ? at.NORMAL : 0,
            up: at.UP !== undefined ? at.UP : 1,
            down: at.DOWN !== undefined ? at.DOWN : 2,
            bracket: at.BRACKET !== undefined ? at.BRACKET : 3,
            up_straight: at.UP_STRAIGHT !== undefined ? at.UP_STRAIGHT : 4,
            down_straight: at.DOWN_STRAIGHT !== undefined ? at.DOWN_STRAIGHT : 5,
            up_down: at.UP !== undefined ? at.UP : 1,
            down_up: at.DOWN !== undefined ? at.DOWN : 2
        };
        var subtype = map[kind];
        if (subtype === undefined) return { error: "Unknown arpeggio: " + kind };
        var target = selectCursorNote();
        if (!target) return { error: "An arpeggio requires a chord at the cursor" };
        return executeWithUndo(function() {
            var arpeggio = newElement(Element.ARPEGGIO);
            arpeggio.arpeggioType = subtype;
            target.cursor.add(arpeggio);
            return { success: true, message: "Arpeggio " + kind + " added" };
        });
    }

    // Add a fermata at the cursor using MuseScore 4.7 SymId enum values.
    function addFermata(params) {
        if (!curScore) return { error: "No score open" };
        var kind = (params && params.kind) || "normal";
        var below = (params && params.placement === "below") || kind === "below";
        var aboveMap = {
            normal: SymId.fermataAbove,
            above: SymId.fermataAbove,
            short: SymId.fermataShortAbove,
            long: SymId.fermataLongAbove,
            very_long: SymId.fermataVeryLongAbove
        };
        var belowMap = {
            normal: SymId.fermataBelow,
            below: SymId.fermataBelow,
            short: SymId.fermataShortBelow,
            long: SymId.fermataLongBelow,
            very_long: SymId.fermataVeryLongBelow
        };
        var sym = below ? belowMap[kind] : aboveMap[kind];
        if (sym === undefined) return { error: "Unknown fermata: " + kind };
        return executeWithUndo(function() {
            var cursor = notationCursor();
            var fermata = newElement(Element.FERMATA);
            fermata.symbol = sym;
            if (below) {
                try { fermata.placement = Placement.BELOW; } catch (e) {}
            }
            cursor.add(fermata);
            return { success: true, message: "Fermata " + kind + " added" };
        });
    }

    // ========================================
    // REPEATS & FORMATTING
    // ========================================

    function selectMeasuresAction(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;

        selectMeasureRange(range);
        return {
            success: true,
            message: "Selected measures " + range.startMeasure + "-" + range.endMeasure +
                     ", staves " + range.startStaff + "-" + (range.endStaff - 1),
            startTick: range.startTick,
            endTick: range.endTick,
            startStaff: range.startStaff,
            endStaff: range.endStaff
        };
    }

    // measure.repeatStart / repeatEnd are writable from plugins only in MuseScore 4.6+.
    // On older versions the bars are selected so the user can apply the palette items.
    function setRepeatBarlines(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange({ startMeasure: params.startMeasure, endMeasure: params.endMeasure });
        if (!range.valid) return range;

        var playCount = params.playCount || 2;
        var clear = params.clear === true;
        var label = "measures " + range.startMeasure + "-" + range.endMeasure;

        if (typeof range.firstMeasure.repeatStart === "undefined") {
            selectMeasureRange(range);
            return {
                success: false,
                fallback: "manual",
                message: "This MuseScore version does not let plugins set repeat barlines (needs MuseScore 4.6+). " +
                         label + " are now selected: in the Repeats & jumps palette click the start repeat sign, " +
                         "then the end repeat sign." +
                         (playCount !== 2 ? " Then set the play count to " + playCount + " in the measure properties." : "")
            };
        }

        return executeWithUndo(function() {
            range.firstMeasure.repeatStart = !clear;
            range.lastMeasure.repeatEnd = !clear;
            range.lastMeasure.repeatCount = clear ? 2 : playCount;
            return {
                success: true,
                message: clear
                    ? "Repeat barlines removed from " + label
                    : "Repeat barlines set around " + label + " (played " + playCount + " times)"
            };
        });
    }

    // Experimental: plugins have no dedicated volta API, so this builds the spanner by hand
    // and adds it through Cursor.add. Falls back to selecting the bars for the palette.
    function addVolta(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange({ startMeasure: params.startMeasure, endMeasure: params.endMeasure, startStaff: 0, endStaff: 1 });
        if (!range.valid) return range;

        var endings = params.endings && params.endings.length ? params.endings : [1];
        var text = params.text || (endings.join(", ") + ".");
        var label = "measures " + range.startMeasure + "-" + range.endMeasure;

        var result = executeWithUndo(function() {
            var volta = newElement(Element.VOLTA);
            volta.spannerTick = fraction(range.startTick, 1920);
            volta.spannerTicks = fraction(range.endTick - range.startTick, 1920);
            volta.beginText = text;
            try {
                volta.volta_ending = endings;
            } catch (e) {
                console.log("Could not set volta endings: " + e.toString());
            }

            var cursor = curScore.newCursor();
            cursor.staffIdx = 0;
            cursor.voice = 0;
            cursor.rewindToTick(range.startTick);
            cursor.add(volta);
            return { success: true };
        });

        selectMeasureRange(range);
        if (result && result.error) {
            return {
                success: false,
                fallback: "manual",
                message: "Could not add the volta from the plugin (" + result.error + "). " + label +
                         " are now selected: click the matching volta in the Repeats & jumps palette, then edit its text to '" + text + "'."
            };
        }
        return {
            success: true,
            experimental: true,
            message: "Volta '" + text + "' requested over " + label + ". This uses an experimental plugin route: " +
                     "check the score. If no volta appears, press Ctrl+Z and, with the bars still selected, " +
                     "click the volta in the Repeats & jumps palette."
        };
    }

    function setColor(element, color) {
        if (!element) return 0;
        try {
            element.color = color;
            return 1;
        } catch (e) {
            return 0;
        }
    }

    // Color a chord (notes, accidentals, dots, ties, stem, hook, beam) or a rest. Returns the number of notes/rests colored.
    function paintElement(element, color) {
        if (element.name === "Rest" || element.name === "MeasureRepeat") return setColor(element, color);
        if (element.name !== "Chord") return 0;

        var count = 0;
        var notesObj = element.notes || {};
        var keys = Object.keys(notesObj);
        for (var k = 0; k < keys.length; k++) {
            var note = notesObj[keys[k]];
            count += setColor(note, color);
            setColor(note.accidental, color);
            setColor(note.tieForward, color);
            var dots = note.dots || [];
            for (var d = 0; d < dots.length; d++) {
                setColor(dots[d], color);
            }
        }
        setColor(element.stem, color);
        setColor(element.stemSlash, color);
        setColor(element.hook, color);
        setColor(element.beam, color);
        // Grace notes, e.g. the small slashed note of a flam, belong to the main chord
        var graces = element.graceNotes || [];
        for (var g = 0; g < graces.length; g++) {
            count += paintElement(graces[g], color);
        }
        return count;
    }

    function colorRange(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        range = applyBeats(range, params);
        if (range.error) return range;

        var color = params.color || "#000000";
        var voices = params.voices && params.voices.length ? params.voices : [0, 1, 2, 3];

        return executeWithUndo(function() {
            var count = 0;
            var seg = range.firstMeasure.firstSegment;
            while (seg && seg.tick < range.startTick) {
                seg = seg.next;
            }
            while (seg && seg.tick < range.endTick) {
                for (var s = range.startStaff; s < range.endStaff; s++) {
                    for (var i = 0; i < voices.length; i++) {
                        var el = seg.elementAt(s * 4 + voices[i]);
                        if (el) count += paintElement(el, color);
                    }
                }
                seg = seg.next;
            }
            return {
                success: true,
                colored: count,
                message: "Colored " + count + " note(s)/rest(s) " + color + " in measures " +
                         range.startMeasure + "-" + range.endMeasure +
                         (params.startBeat || params.endBeat ? " (beats " + (params.startBeat || 1) + " to " + (params.endBeat || "end") + ")" : "") +
                         ", staves " + range.startStaff + "-" + (range.endStaff - 1)
            };
        });
    }

    function setStyle(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["key", "value"]);
        if (!validation.valid) return validation;

        // setValue ignores a key MuseScore doesn't have (e.g. a removed one), so check it first and
        // report the value read back rather than the one asked for.
        if (curScore.style.value(params.key) === undefined) return { error: "Unknown style key: " + params.key };

        return executeWithUndo(function() {
            curScore.style.setValue(params.key, params.value);
            var value = curScore.style.value(params.key);
            return { success: true, key: params.key, value: value, message: "Style " + params.key + " is " + value };
        });
    }

    // Layout controls are deliberately a small alias over the existing style API.
    // This avoids guessing at MuseScore properties that are not exposed by QML.
    function getLayout(params) {
        var keys = (params && params.keys) || ["pageWidth", "pageHeight", "staffDistance", "systemDistance", "minMeasureWidth"];
        return getStyle({ keys: keys });
    }

    function setLayout(params) {
        if (!params || !params.styles) return { error: "Missing required parameters: styles" };
        return setStyle({ key: Object.keys(params.styles)[0], value: params.styles[Object.keys(params.styles)[0]] });
    }

    // Engraved pages for the render tool: the score as <path>.pdf, and each measure's box on its page
    // in staff spaces (the unit of pagePos and bbox), which the server uses to crop bars. A PDF, not
    // PNG: the PNG export writes every page at the preferences' resolution (1200 DPI by default).
    // A measure inside a multi-measure rest is not laid out and gets null.
    function renderScore(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["path"]);
        if (!validation.valid) return validation;

        if (!writeScore(curScore, params.path + ".pdf", "pdf")) return { error: "MuseScore could not write the score as PDF" };
        var measures = [];
        var pageSize = null;
        for (var m = curScore.firstMeasure; m; m = m.nextMeasure) {
            var system = m.parent;
            var page = system && system.name === "System" ? system.parent : null;
            if (!page || page.name !== "Page" || !m.bbox || m.bbox.width <= 0) {
                measures.push(null);
                continue;
            }
            if (!pageSize) pageSize = page.bbox;
            var box = {
                page: page.pagenumber,
                x: m.pagePos.x + m.bbox.x,
                y: m.pagePos.y + m.bbox.y,
                width: m.bbox.width,
                height: m.bbox.height
            };
            box.content = contentBoxOf(m, box, true);
            box.notes = contentBoxOf(m, box, false);
            measures.push(box);
        }
        return {
            success: true,
            pages: curScore.npages,
            pageWidth: pageSize ? pageSize.width : null,
            pageHeight: pageSize ? pageSize.height : null,
            measures: measures,
            numbers: displayedNumbers()
        };
    }

    // The box, in staff spaces on the page, around the measure and everything attached to it that
    // may stick out of it: markers and jumps (a To Coda sign past the barline), chord symbols, texts
    // and other annotations, notes on ledger lines, lyrics. The render tool crops to it. Without
    // attachments, only the staves, notes, rests and stems: where the neighbouring systems stop a crop.
    function contentBoxOf(measure, box, attachments) {
        var r = { x0: box.x, y0: box.y, x1: box.x + box.width, y1: box.y + box.height };
        function add(e) {
            if (!e || !e.bbox || !e.pagePos || (e.bbox.width <= 0 && e.bbox.height <= 0)) return;
            var x = e.pagePos.x + e.bbox.x, y = e.pagePos.y + e.bbox.y;
            r.x0 = Math.min(r.x0, x); r.y0 = Math.min(r.y0, y);
            r.x1 = Math.max(r.x1, x + e.bbox.width); r.y1 = Math.max(r.y1, y + e.bbox.height);
        }
        var els = attachments ? (measure.elements || []) : [];
        for (var i = 0; i < els.length; i++) {
            if (els[i].type !== Element.LAYOUT_BREAK) add(els[i]);
        }
        var end = measureEndTick(measure);
        for (var seg = measure.firstSegment; seg && seg.tick < end; seg = seg.next) {
            var annotations = attachments ? (seg.annotations || []) : [];
            for (var a = 0; a < annotations.length; a++) add(annotations[a]);
            for (var t = 0; t < curScore.ntracks; t++) {
                var el = seg.elementAt(t);
                if (!el) continue;
                add(el);
                var notes = el.notes || [];
                for (var n = 0; n < notes.length; n++) add(notes[n]);
                var lyrics = attachments ? (el.lyrics || []) : [];
                for (var l = 0; l < lyrics.length; l++) add(lyrics[l]);
            }
        }
        return { x: r.x0, y: r.y0, width: r.x1 - r.x0, height: r.y1 - r.y0 };
    }

    function getStyle(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["keys"]);
        if (!validation.valid) return validation;

        var styles = {};
        var unknown = [];
        for (var i = 0; i < params.keys.length; i++) {
            var value = curScore.style.value(params.keys[i]);
            if (value === undefined) unknown.push(params.keys[i]);
            else styles[params.keys[i]] = value;
        }
        return { success: true, styles: styles, unknown: unknown };
    }

    // Highlighter band: a thick, semi-transparent text line behind one staff's notes over a range of
    // measures (or beats); it follows the bars across system breaks. A line's drawn segments only exist
    // after layout, so the score is laid out mid-command and the segments are then moved onto the staff
    // with automatic placement off (otherwise MuseScore pushes the band above the notes).
    function addHighlight(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        range = applyBeats(range, params);
        if (range.error) return range;

        var color = params.color || "#59FFE600";
        var width = params.width !== undefined ? params.width : 5.0;          // spatium: the 4-space staff plus 0.5 above and below
        var offsetY = params.offsetY !== undefined ? params.offsetY : bandOffsetY(2);   // centers the band on the staff

        return executeWithUndo(function() {
            var lines = [];
            for (var s = range.startStaff; s < range.endStaff; s++) {
                var line = newElement(Element.TEXTLINE);
                line.spannerTick = fraction(range.startTick, 1920);
                line.spannerTicks = fraction(range.endTick - range.startTick, 1920);
                line.spannerTrack2 = s * 4;
                line.lineWidth = width;
                line.lineColor = color;
                line.autoplace = false;
                line.z = 1;

                var cursor = curScore.newCursor();
                cursor.staffIdx = s;
                cursor.voice = 0;
                cursor.rewindToTick(range.startTick);
                cursor.add(line);
                lines.push(line);
            }

            curScore.doLayout(fraction(range.startTick, 1920), fraction(range.endTick, 1920));
            var placed = 0;
            for (var i = 0; i < lines.length; i++) {
                var segments = lines[i].spannerSegments || [];
                for (var j = 0; j < segments.length; j++) {
                    segments[j].autoplace = false;
                    segments[j].offset = Qt.point(0, offsetY);
                    placed++;
                }
            }
            return {
                success: true,
                experimental: true,
                added: lines.length,
                placedSegments: placed,
                message: "Highlighted measures " + range.startMeasure + "-" + range.endMeasure +
                         " on staves " + range.startStaff + "-" + (range.endStaff - 1)
            };
        });
    }

    // Offset that puts the center of a highlight line (autoplace off) at centerY spaces below the staff's top
    // line. Measured by rendering with the default text line style (textLinePosAbove = (0, -1)), where the
    // offset equals the center; adjusted if the score changes that style.
    function bandOffsetY(centerY) {
        var pos = curScore.style ? curScore.style.value("textLinePosAbove") : null;
        var y = pos && typeof pos.y === "number" && Math.abs(pos.y) < 20 ? pos.y : -1;
        return centerY + (-1 - y);
    }

    // Page y of a staff's top line in a measure: the y of that staff's barline, else the measure's own y.
    function staffTopY(m, staff) {
        for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
            var el = seg.elementAt(staff * 4);
            if (el && el.name === "BarLine") return el.pagePos.y;
        }
        return m.pagePos.y;
    }

    // Extent of a laid-out element: x on the page, y relative to its staff's top line, in spaces.
    function elementExtent(el, staffTop) {
        var p = el.pagePos;
        var b = el.bbox;
        return { x0: p.x + b.x, x1: p.x + b.x + b.width, y0: p.y + b.y - staffTop, y1: p.y + b.y + b.height - staffTop };
    }

    function extentFor(el, m, staff, pad) {
        var top = staffTopY(m, staff);
        var e = elementExtent(el, top);
        return { measure: m, staff: staff, systemY: top, x0: e.x0 - pad, x1: e.x1 + pad, y0: e.y0 - pad, y1: e.y1 + pad };
    }

    // Merge extents that overlap (or nearly touch) horizontally on the same staff and system.
    function mergeExtents(extents, gap) {
        extents.sort(function(a, b) { return a.staff - b.staff || a.systemY - b.systemY || a.x0 - b.x0; });
        var merged = [];
        for (var i = 0; i < extents.length; i++) {
            var e = extents[i];
            var last = merged.length ? merged[merged.length - 1] : null;
            if (last && last.staff === e.staff && Math.abs(last.systemY - e.systemY) < 0.01 && e.x0 <= last.x1 + gap) {
                last.x1 = Math.max(last.x1, e.x1);
                last.y0 = Math.min(last.y0, e.y0);
                last.y1 = Math.max(last.y1, e.y1);
            } else {
                merged.push({ measure: e.measure, staff: e.staff, systemY: e.systemY, x0: e.x0, x1: e.x1, y0: e.y0, y1: e.y1 });
            }
        }
        return merged;
    }

    // Translucent boxes covering page x-ranges over the full staff height (plus margin), stretched further
    // to cover the box's elements when they stick out of the staff (y0/y1, relative to the top line).
    // A text line per box, anchored to the box's measure, then (after a mid-command layout) moved and
    // resized to the exact range. Call inside a command.
    function addColumnBoxes(boxes, color, margin) {
        for (var k = 0; k < boxes.length; k++) {
            var b = boxes[k];
            b.top = Math.min(-margin, b.y0 !== undefined ? b.y0 : 0);
            b.bottom = Math.max(4 + margin, b.y1 !== undefined ? b.y1 : 4);
        }
        var lines = [];
        var minTick = -1, maxTick = 0;
        for (var i = 0; i < boxes.length; i++) {
            var m = boxes[i].measure;
            var start = measureStartTick(m);
            var end = measureEndTick(m);
            var line = newElement(Element.TEXTLINE);
            line.spannerTick = fraction(start, 1920);
            line.spannerTicks = fraction(end - start, 1920);
            line.spannerTrack2 = boxes[i].staff * 4;
            line.lineWidth = boxes[i].bottom - boxes[i].top;
            line.lineColor = color;
            line.autoplace = false;
            line.z = 1;
            var cursor = curScore.newCursor();
            cursor.staffIdx = boxes[i].staff;
            cursor.voice = 0;
            cursor.rewindToTick(start);
            cursor.add(line);
            lines.push(line);
            if (minTick < 0 || start < minTick) minTick = start;
            if (end > maxTick) maxTick = end;
        }
        if (!lines.length) return 0;

        curScore.doLayout(fraction(minTick, 1920), fraction(maxTick, 1920));
        var placed = 0;
        for (var j = 0; j < lines.length; j++) {
            var segments = lines[j].spannerSegments || [];
            if (!segments.length) continue;
            var seg = segments[0];
            var startX = seg.pagePos.x;
            var length = seg.pos2.x;
            seg.autoplace = false;
            seg.offset = Qt.point(boxes[j].x0 - startX, bandOffsetY((boxes[j].top + boxes[j].bottom) / 2));
            seg.userOff2 = Qt.point((boxes[j].x1 - boxes[j].x0) - length, 0);
            placed++;
        }
        return placed;
    }

    // Full-height boxes around individual notes (e.g. only the crash of a kick+crash chord). Hits whose
    // boxes would touch are merged into one box.
    function highlightNotes(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        range = applyBeats(range, params);
        if (range.error) return range;

        var color = params.color || "#73FFD600";
        var pitches = params.pitches && params.pitches.length ? params.pitches : null;
        var voices = params.voices && params.voices.length ? params.voices : [0, 1, 2, 3];
        var pad = params.padding !== undefined ? params.padding : 0.2;
        var margin = params.margin !== undefined ? params.margin : 0.5;

        var extents = [];
        var hits = 0;
        for (var m = range.firstMeasure; m; m = m.nextMeasure) {
            for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                if (seg.tick < range.startTick || seg.tick >= range.endTick) continue;
                for (var s = range.startStaff; s < range.endStaff; s++) {
                    for (var v = 0; v < voices.length; v++) {
                        var el = seg.elementAt(s * 4 + voices[v]);
                        if (!el || el.name !== "Chord") continue;
                        var notes = el.notes || [];
                        for (var n = 0; n < notes.length; n++) {
                            if (pitches && pitches.indexOf(notes[n].pitch) === -1) continue;
                            extents.push(extentFor(notes[n], m, s, pad));
                            hits++;
                        }
                    }
                }
            }
            if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
        }
        if (!hits) return { success: true, highlighted: 0, boxes: 0, message: "No matching notes in the range" };

        var boxes = mergeExtents(extents, 2 * pad);
        return executeWithUndo(function() {
            var placed = addColumnBoxes(boxes, color, margin);
            return { success: true, highlighted: hits, boxes: placed,
                     message: "Highlighted " + hits + " note(s) with " + placed + " box(es)" };
        });
    }

    function isRepeatBarline(barline) {
        var type = barline.barlineType;
        return (type & (4 | 8 | 64)) !== 0;  // start repeat, end repeat, end-start repeat
    }

    // Time signatures, repeat barlines and measure-repeat signs in a range: highlighted with full-height
    // boxes (mode "highlight") or recolored (mode "color"; clear resets them to black).
    function highlightSymbols(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        var kinds = params.kinds && params.kinds.length ? params.kinds : ["time_signatures", "repeat_barlines", "measure_repeats"];
        var mode = params.mode || "highlight";
        var color = params.color || (mode === "color" ? "#5DADE2" : "#99A7D8F0");
        if (params.clear) color = "#000000";
        var pad = params.padding !== undefined ? params.padding : 0.25;
        var margin = params.margin !== undefined ? params.margin : 0.5;

        var found = [];
        var counts = { time_signatures: 0, repeat_barlines: 0, measure_repeats: 0 };
        for (var m = range.firstMeasure; m; m = m.nextMeasure) {
            for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                for (var s = range.startStaff; s < range.endStaff; s++) {
                    var el = seg.elementAt(s * 4);
                    if (!el) continue;
                    var kind = null;
                    if (el.name === "TimeSig") kind = "time_signatures";
                    else if (el.name === "BarLine" && isRepeatBarline(el)) kind = "repeat_barlines";
                    else if (el.name === "MeasureRepeat") kind = "measure_repeats";
                    if (!kind || kinds.indexOf(kind) === -1) continue;
                    found.push({ element: el, measure: m, staff: s });
                    counts[kind]++;
                }
            }
            if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
        }
        if (!found.length) return { success: true, found: counts, message: "No matching symbols in the range" };

        return executeWithUndo(function() {
            if (mode === "color") {
                for (var i = 0; i < found.length; i++) found[i].element.color = color;
                return { success: true, found: counts, message: (params.clear ? "Reset " : "Colored ") + found.length + " symbol(s)" };
            }
            var extents = [];
            for (var j = 0; j < found.length; j++) {
                extents.push(extentFor(found[j].element, found[j].measure, found[j].staff, pad));
            }
            var placed = addColumnBoxes(mergeExtents(extents, 0), color, margin);
            return { success: true, found: counts, boxes: placed, message: "Highlighted " + found.length + " symbol(s) with " + placed + " box(es)" };
        });
    }

    // A translucent box behind markings such as dynamics, set on each marking's own text frame.
    function highlightMarkings(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        var types = params.types && params.types.length ? params.types : ["Dynamic"];
        var color = params.color || "#8CFFD600";
        var clear = params.clear === true;

        return executeWithUndo(function() {
            var count = 0;
            var found = forEachMarking(range, types, function(marking) {
                if (clear) {
                    if (isMarkingHighlight(marking)) {
                        marking.frameType = 0;
                        count++;
                    }
                } else {
                    marking.frameType = 1;
                    marking.frameBgColor = color;
                    marking.frameFgColor = "#00000000";
                    count++;
                }
            });
            return {
                success: true,
                found: found,
                changed: count,
                message: (clear ? "Removed the highlight from " : "Highlighted ") + count + " of " + found +
                         " marking(s) (" + types.join(", ") + ")"
            };
        });
    }

    // Call fn for each annotation of the given types (Dynamic, StaffText, Tempo, ...) in the range; returns how many.
    function forEachMarking(range, types, fn) {
        var found = 0;
        var seg = range.firstMeasure.firstSegment;
        while (seg && seg.tick < range.endTick) {
            for (var s = range.startStaff; s < range.endStaff; s++) {
                for (var v = 0; v < 4; v++) {
                    var structural = seg.elementAt(s * 4 + v);
                    if (structural && (types.indexOf(structural.name) !== -1 ||
                            (structural.name === "Clef" && types.indexOf("Clef") !== -1) ||
                            (structural.name === "KeySig" && types.indexOf("KeySig") !== -1))) {
                        found++;
                        fn(structural, seg);
                    }
                }
            }
            var annotations = seg.annotations || [];
            for (var a = 0; a < annotations.length; a++) {
                var ann = annotations[a];
                var staff = Math.floor(ann.track / 4);
                if (types.indexOf(ann.name) !== -1 && staff >= range.startStaff && staff < range.endStaff) {
                    found++;
                    fn(ann, seg);
                }
            }
            seg = seg.next;
        }
        var spanners = curScore.spanners || [];
        for (var p = 0; p < spanners.length; p++) {
            var spanner = spanners[p];
            var spanTick = spanner.spannerTick && spanner.spannerTick.ticks !== undefined ? spanner.spannerTick.ticks : -1;
            var spanTrack = spanner.track !== undefined ? spanner.track : spanner.spannerTrack;
            var spanStaff = spanTrack !== undefined ? Math.floor(spanTrack / 4) : range.startStaff;
            if (spanTick >= range.startTick && spanTick < range.endTick && spanStaff >= range.startStaff && spanStaff < range.endStaff &&
                    (types.indexOf(spanner.name) !== -1 || (spanner.name === "Hairpin" && types.indexOf("Hairpin") !== -1) ||
                     (spanner.name === "HairPin" && types.indexOf("HairPin") !== -1))) {
                found++;
                fn(spanner, { tick: spanTick });
            }
        }
        return found;
    }

    function isTranslucent(color) {
        return color && color.a !== undefined && color.a < 1;
    }

    function isMarkingHighlight(marking) {
        return marking.frameType && isTranslucent(marking.frameBgColor);
    }

    // A staff text in a colored box, e.g. a section tag.
    function addLabel(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "text"]);
        if (!validation.valid) return validation;
        var staff = params.staff || 0;
        var range = measureRange({ startMeasure: params.measure, startStaff: staff, endStaff: staff + 1 });
        if (!range.valid) return range;

        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: range.startTick, startStaff: staff });
            var label = newElement(Element.STAFF_TEXT);
            label.text = params.text;
            label.frameType = 1;  // square frame
            label.frameBgColor = params.background || "#FFF2A8";
            label.frameFgColor = params.border || "#000000";
            if (params.color) label.color = params.color;
            cursor.add(label);
            return { success: true, message: "Label '" + params.text + "' added at measure " + params.measure + ", staff " + staff };
        });
    }

    // Free text at a measure (and beat) with its own look: size in points, bold/italic, color, above/below.
    // Supported kinds: staff (default), expression, system, fingering, sticking, playing_technique, figured_bass.
    function addText(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "text"]);
        if (!validation.valid) return validation;
        var staff = params.staff || 0;
        var range = measureRange({ startMeasure: params.measure, startStaff: staff, endStaff: staff + 1 });
        if (!range.valid) return range;
        range = applyBeats(range, { startBeat: params.beat });
        if (range.error) return range;

        var kind = (params && params.kind) || "staff";
        var elementTypes = {
            staff: Element.STAFF_TEXT,
            expression: Element.EXPRESSION,
            system: Element.SYSTEM_TEXT,
            fingering: Element.FINGERING,
            sticking: Element.STICKING,
            playing_technique: Element.PLAYTECH_ANNOTATION,
            figured_bass: Element.FIGURED_BASS
        };
        var elType = elementTypes[kind];
        if (elType === undefined) return { error: "Unknown text kind: " + kind };

        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: range.startTick, startStaff: staff });
            var text = newElement(elType);
            cursor.add(text);
            text.text = params.text;
            try { if (params.fontSize !== undefined) text.fontSize = params.fontSize; } catch (e) { throw new Error("fontSize: " + e); }
            try {
                if (params.bold !== undefined || params.italic !== undefined) text.fontStyle = (params.bold ? 1 : 0) | (params.italic ? 2 : 0);
                if (params.color) text.color = params.color;
                if (params.placement) text.placement = params.placement === "below" ? 1 : 0;
            } catch (e) { throw new Error("text styling: " + e); }
            if (kind === "staff" || kind === "expression" || kind === "system") {
                var found = matchingElements({ startMeasure: params.measure, endMeasure: params.measure, startStaff: staff, endStaff: staff + 1, kinds: ["texts"], contains: params.text, exact: true });
                if (found.error || !found.length) throw new Error("Text read-back was empty");
            }
            return { success: true, kind: kind, message: "Text '" + params.text + "' added at measure " + params.measure + ", staff " + staff };
        });
    }

    // Remove texts and marks in a range. kinds: "texts" (staff/expression text without a box: add_text),
    // "labels" (boxed staff text: add_label), "rehearsal_marks", "tempo", "voltas", "markers" (Segno, Coda,
    // To Coda, Fine), "jumps" (D.C., D.S.…), "chord_symbols" and "breaks" (system, page and section breaks);
    // markers, jumps and breaks belong to the measure, not to a staff.
    // `contains` limits text-based kinds to elements whose text contains that string (e.g. "*"), or equals
    // it when `exact` is true.
    function removeAnnotations(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        var kinds = params.kinds && params.kinds.length ? params.kinds : ["texts"];
        var contains = params.contains || "";
        var exact = params.exact === true;
        // beat: only what is on this beat of each measure; markers, jumps, voltas and breaks have none
        var beat = params.beat !== undefined && params.beat !== null ? params.beat : null;
        var removed = { dynamics: 0, hairpins: 0, clefs: 0, key_signatures: 0, lyrics: 0,
                        texts: 0, labels: 0, rehearsal_marks: 0, tempo: 0, voltas: 0, markers: 0, jumps: 0,
                        chord_symbols: 0, breaks: 0 };
        var targets = [];

        var semantic = matchingElements({ startMeasure: params.startMeasure, endMeasure: params.endMeasure,
                                          startStaff: range.startStaff, endStaff: range.endStaff,
                                          kinds: kinds, beat: beat, contains: contains, exact: exact });
        if (semantic.error) return semantic;
        for (var se = 0; se < semantic.length; se++) {
            targets.push(semantic[se].element);
            removed[semantic[se].kind]++;
        }
        if (kinds.indexOf("voltas") !== -1 && beat === null) {
            var spanners = curScore.spanners || [];
            for (var i = 0; i < spanners.length; i++) {
                var sp = spanners[i];
                var tick = sp.spannerTick ? sp.spannerTick.ticks : -1;
                if (sp.name === "Volta" && tick >= range.startTick && tick < range.endTick) {
                    targets.push(sp);
                    removed.voltas++;
                }
            }
        }
        // Markers and jumps are already collected by matchingElements; only breaks are measure-only here.
        if (beat === null && kinds.indexOf("breaks") !== -1) {
            for (var m = range.firstMeasure; m; m = m.nextMeasure) {
                var els = m.elements || [];
                for (var e = 0; e < els.length; e++) {
                    if (els[e].type === Element.LAYOUT_BREAK) {
                        targets.push(els[e]);
                        removed.breaks++;
                    }
                }
                if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
            }
        }
        if (!targets.length) return { success: true, removed: removed, message: "Nothing to remove" };

        var result = executeWithUndo(function() {
            for (var t = 0; t < targets.length; t++) removeElement(targets[t]);
            return { success: true };
        });
        if (result && result.error) return result;
        return { success: true, removed: removed, message: "Removed " + targets.length + " element(s)" };
    }

    // Articulation names used by the tools, as SMuFL symbols (the hi-hat ones are MuseScore's palette symbols)
    function articulationSymbols() {
        return {
            half_open: SymId.pictHalfOpen2,
            open: SymId.brassMuteOpen,
            closed: SymId.brassMuteClosed,
            accent: SymId.articAccentAbove,
            marcato: SymId.articMarcatoAbove,
            staccato: SymId.articStaccatoAbove,
            staccatissimo: SymId.articStaccatissimoAbove,
            tenuto: SymId.articTenutoAbove,
            portato: SymId.articTenutoStaccatoAbove,
            sforzato: SymId.articMarcatoStaccatoAbove,
            up_bow: SymId.stringsUpBow,
            down_bow: SymId.stringsDownBow,
            snap_pizzicato: SymId.pluckedSnapPizzicatoAbove,
            harmonic: SymId.stringsHarmonic
        };
    }

    function articulationName(symbol) {
        var symbols = articulationSymbols();
        for (var name in symbols) {
            if (symbols[name] === symbol) return name;
        }
        return "symbol " + symbol;
    }

    // Call fn(chord, segment, staff) for each chord starting in the range (beats applied) on the given voices.
    function forEachChord(range, voices, fn) {
        for (var m = range.firstMeasure; m; m = m.nextMeasure) {
            for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                if (seg.tick < range.startTick || seg.tick >= range.endTick) continue;
                for (var s = range.startStaff; s < range.endStaff; s++) {
                    for (var v = 0; v < voices.length; v++) {
                        var el = seg.elementAt(s * 4 + voices[v]);
                        if (el && el.name === "Chord") fn(el, seg, s);
                    }
                }
            }
            if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
        }
    }

    function chordHasPitch(chord, pitches) {
        if (!pitches) return true;
        var notes = chord.notes || [];
        for (var n = 0; n < notes.length; n++) {
            if (pitches.indexOf(notes[n].pitch) !== -1) return true;
        }
        return false;
    }

    // Beam across rests inside a beat group (a dotted quarter in 6/8, 9/8, 12/8; a beat otherwise), as drum
    // charts write them: MuseScore breaks the beam at every rest left on "auto" beaming. A rest is beamed over
    // when beamable notes (shorter than a quarter) come before and after it in the same group. `clear` puts
    // the rests in the range back on "auto".
    function beamOverRests(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        // engraving BeamMode values (types.h: INVALID -1, AUTO, NONE, BEGIN, BEGIN16, BEGIN32, MID, END);
        // the plugin API has no BeamMode enum in 4.7
        var mid = 5, auto = 0;
        var clear = params.clear === true;

        return executeWithUndo(function() {
            var changed = 0;
            for (var m = range.firstMeasure; m; m = m.nextMeasure) {
                var start = measureStartTick(m);
                var sig = m.timesigActual;
                var compound = sig && sig.denominator === 8 && sig.numerator > 3 && sig.numerator % 3 === 0;
                var group = compound ? 720 : beatTicks(m);
                for (var s = range.startStaff; s < range.endStaff; s++) {
                    for (var v = 0; v < 4; v++) {
                        var items = [];
                        for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                            var el = seg.elementAt(s * 4 + v);
                            if (el && (el.name === "Chord" || el.name === "Rest")) items.push({ tick: seg.tick - start, cr: el });
                        }
                        for (var i = 0; i < items.length; i++) {
                            var item = items[i];
                            if (item.cr.name !== "Rest") continue;
                            if (clear) {
                                if (item.cr.beamMode !== auto) { item.cr.beamMode = auto; changed++; }
                                continue;
                            }
                            var g = Math.floor(item.tick / group);
                            var before = false, after = false;
                            for (var b = i - 1; b >= 0 && Math.floor(items[b].tick / group) === g; b--) {
                                if (items[b].cr.name === "Chord") { before = beamable(items[b].cr); break; }
                            }
                            for (var a = i + 1; a < items.length && Math.floor(items[a].tick / group) === g; a++) {
                                if (items[a].cr.name === "Chord") { after = beamable(items[a].cr); break; }
                            }
                            if (before && after && beamable(item.cr) && item.cr.beamMode !== mid) {
                                item.cr.beamMode = mid;
                                changed++;
                            }
                        }
                    }
                }
                if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
            }
            return { success: true, changed: changed,
                     message: (clear ? "Reset beaming of " : "Beamed over ") + changed + " rest(s)" };
        });
    }

    function beamable(chordRest) {
        return chordRest.actualDuration && chordRest.actualDuration.ticks < 480;
    }

    // Add an articulation (e.g. the half-open hi-hat symbol) to every chord in the range that contains one of
    // `pitches` (all chords if none). Chords that already have it are left alone.
    function addArticulation(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        range = applyBeats(range, params);
        if (range.error) return range;
        var symbol = articulationSymbols()[params.symbol || "half_open"];
        if (symbol === undefined) return { error: "Unknown articulation " + params.symbol };
        var pitches = params.pitches && params.pitches.length ? params.pitches : null;
        var voices = params.voices && params.voices.length ? params.voices : [0, 1, 2, 3];

        return executeWithUndo(function() {
            var added = 0;
            forEachChord(range, voices, function(chord) {
                if (!chordHasPitch(chord, pitches)) return;
                var arts = chord.articulations || [];
                for (var a = 0; a < arts.length; a++) {
                    if (arts[a].symbol === symbol) return;
                }
                var art = newElement(Element.ARTICULATION);
                art.symbol = symbol;
                chord.add(art);
                added++;
            });
            return { success: true, added: added, message: "Added '" + (params.symbol || "half_open") + "' to " + added + " chord(s)" };
        });
    }

    // Remove articulations by name (default: the hi-hat symbols) from chords in the range containing `pitches`.
    function removeArticulations(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        range = applyBeats(range, params);
        if (range.error) return range;
        var names = params.symbols && params.symbols.length ? params.symbols : ["half_open", "open", "closed"];
        var symbols = articulationSymbols();
        var wanted = [];
        for (var i = 0; i < names.length; i++) {
            if (symbols[names[i]] === undefined) return { error: "Unknown articulation " + names[i] };
            wanted.push(symbols[names[i]]);
        }
        var pitches = params.pitches && params.pitches.length ? params.pitches : null;

        return executeWithUndo(function() {
            var targets = [];
            forEachChord(range, [0, 1, 2, 3], function(chord) {
                if (!chordHasPitch(chord, pitches)) return;
                var arts = chord.articulations || [];
                for (var a = 0; a < arts.length; a++) {
                    if (wanted.indexOf(arts[a].symbol) !== -1) targets.push(arts[a]);
                }
            });
            for (var t = 0; t < targets.length; t++) removeElement(targets[t]);
            return { success: true, removed: targets.length };
        });
    }

    // List (mode "list") or remove (mode "remove") ghost notes in the range. A chord made only of ghost notes
    // becomes a rest.
    function ghostNotes(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        var pitches = params.pitches && params.pitches.length ? params.pitches : null;
        var found = [];
        forEachChord(range, [0, 1, 2, 3], function(chord, seg, staff) {
            var notes = chord.notes || [];
            var ghosts = [];
            for (var n = 0; n < notes.length; n++) {
                if (notes[n].ghost && (!pitches || pitches.indexOf(notes[n].pitch) !== -1)) ghosts.push(notes[n]);
            }
            if (ghosts.length) found.push({ chord: chord, ghosts: ghosts, all: ghosts.length === notes.length, tick: seg.tick, staff: staff });
        });

        var bars = {};
        var numbers = [];
        for (var f = 0; f < found.length; f++) {
            var m = 1;
            for (var mm = curScore.firstMeasure; mm && measureEndTick(mm) <= found[f].tick; mm = mm.nextMeasure) m++;
            if (!bars[m]) { bars[m] = 0; numbers.push(m); }
            bars[m] += found[f].ghosts.length;
        }
        var count = 0;
        for (var b = 0; b < numbers.length; b++) count += bars[numbers[b]];
        var perBar = [];
        for (var c = 0; c < numbers.length; c++) perBar.push({ measure: numbers[c], ghostNotes: bars[numbers[c]] });
        if (params.mode !== "remove" || !found.length) {
            return { success: true, ghostNotes: count, bars: perBar };
        }

        return executeWithUndo(function() {
            for (var i = 0; i < found.length; i++) {
                if (found[i].all) {
                    removeElement(found[i].chord);
                } else {
                    for (var g = 0; g < found[i].ghosts.length; g++) removeElement(found[i].ghosts[g]);
                }
            }
            return { success: true, removed: count, bars: perBar };
        });
    }

    function isHighlightLine(spanner) {
        return spanner.name === "TextLine" && spanner.autoplace === false && isTranslucent(spanner.lineColor);
    }

    function isNoteHighlight(element) {
        return element.name === "Symbol" && isTranslucent(element.color);
    }

    // Remove what the highlight tools added in a range: bands (addHighlight), note boxes (highlightNotes),
    // marking boxes (highlightMarkings) and boxed labels (addLabel).
    function clearHighlights(params) {
        if (!curScore) return { error: "No score open" };
        var range = measureRange(params);
        if (!range.valid) return range;
        var kinds = params.kinds && params.kinds.length ? params.kinds : ["highlights", "notes", "markings", "labels"];
        var targets = [];
        var removedNotes = 0;
        var clearedMarkings = 0;

        if (kinds.indexOf("highlights") !== -1) {
            var spanners = curScore.spanners || [];
            for (var i = 0; i < spanners.length; i++) {
                var sp = spanners[i];
                var tick = sp.spannerTick ? sp.spannerTick.ticks : -1;
                var staffIdx = Math.floor(sp.track / 4);
                if (tick >= range.startTick && tick < range.endTick &&
                        staffIdx >= range.startStaff && staffIdx < range.endStaff && isHighlightLine(sp)) {
                    targets.push(sp);
                }
            }
        }
        if (kinds.indexOf("labels") !== -1) {
            forEachMarking(range, ["StaffText"], function(ann) {
                if (ann.frameType && !isTranslucent(ann.frameBgColor)) targets.push(ann);
            });
        }

        var result = executeWithUndo(function() {
            for (var t = 0; t < targets.length; t++) {
                removeElement(targets[t]);
            }
            if (kinds.indexOf("notes") !== -1) {
                var seg = range.firstMeasure.firstSegment;
                while (seg && seg.tick < range.endTick) {
                    for (var s = range.startStaff; s < range.endStaff; s++) {
                        for (var v = 0; v < 4; v++) {
                            var el = seg.elementAt(s * 4 + v);
                            if (!el || el.name !== "Chord") continue;
                            var notes = el.notes || [];
                            for (var n = 0; n < notes.length; n++) {
                                var children = notes[n].elements || [];
                                var boxes = [];
                                for (var c = 0; c < children.length; c++) {
                                    if (isNoteHighlight(children[c])) boxes.push(children[c]);
                                }
                                for (var b = 0; b < boxes.length; b++) {
                                    notes[n].remove(boxes[b]);
                                    removedNotes++;
                                }
                            }
                        }
                    }
                    seg = seg.next;
                }
            }
            if (kinds.indexOf("markings") !== -1) {
                forEachMarking(range, ["Dynamic", "StaffText", "SystemText", "Tempo", "Expression"], function(ann) {
                    if (isMarkingHighlight(ann)) {
                        ann.frameType = 0;
                        clearedMarkings++;
                    }
                });
            }
            return { success: true };
        });
        if (result && result.error) return result;

        var removed = targets.length + removedNotes + clearedMarkings;
        return {
            success: true,
            removed: removed,
            message: removed ? "Removed " + targets.length + " band(s)/label(s), " + removedNotes + " note box(es), " +
                               clearedMarkings + " marking highlight(s)" : "Nothing to remove"
        };
    }

    // Experimental, like addVolta: rehearsal marks have no dedicated API, so they go through Cursor.add.
    function addRehearsalMark(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "text"]);
        if (!validation.valid) return validation;
        var range = measureRange({ startMeasure: params.measure, startStaff: 0, endStaff: 1 });
        if (!range.valid) return range;

        return executeWithUndo(function() {
            var cursor = createCursor({ startTick: range.startTick, startStaff: 0 });
            var mark = newElement(Element.REHEARSAL_MARK);
            mark.text = params.text;
            cursor.add(mark);
            return { success: true, experimental: true, message: "Rehearsal mark '" + params.text + "' added at measure " + params.measure };
        });
    }

    // Repeat markers and jumps, by the names add_marker takes. A jump's type can't be set from a plugin:
    // MuseScore derives it from jumpTo, playUntil and continueAt, which name the markers' labels (Segno
    // "segno", To Coda "coda", Coda "codab", Fine "fine"), so they are set as MuseScore's palette does.
    function markerKinds() {
        return {
            segno: { marker: MarkerType.SEGNO, name: "Segno" },
            coda: { marker: MarkerType.CODA, name: "Coda" },
            to_coda: { marker: MarkerType.TOCODA, name: "To Coda" },
            to_coda_symbol: { marker: MarkerType.TOCODASYM, name: "To Coda (symbol)" },
            fine: { marker: MarkerType.FINE, name: "Fine" },
            dc: { text: "D.C.", jumpTo: "start", playUntil: "end", continueAt: "" },
            dc_al_fine: { text: "D.C. al Fine", jumpTo: "start", playUntil: "fine", continueAt: "" },
            dc_al_coda: { text: "D.C. al Coda", jumpTo: "start", playUntil: "coda", continueAt: "codab" },
            ds: { text: "D.S.", jumpTo: "segno", playUntil: "end", continueAt: "" },
            ds_al_fine: { text: "D.S. al Fine", jumpTo: "segno", playUntil: "fine", continueAt: "" },
            ds_al_coda: { text: "D.S. al Coda", jumpTo: "segno", playUntil: "coda", continueAt: "codab" }
        };
    }

    // The markers a jump needs that the score doesn't have yet, by name.
    function missingMarkers(kind) {
        var needs = [];
        if (kind.jumpTo === "segno") needs.push({ name: "Segno", types: [MarkerType.SEGNO, MarkerType.VARSEGNO] });
        if (kind.playUntil === "coda") needs.push({ name: "To Coda", types: [MarkerType.TOCODA, MarkerType.TOCODASYM] });
        if (kind.continueAt === "codab") needs.push({ name: "Coda", types: [MarkerType.CODA, MarkerType.VARCODA] });
        if (kind.playUntil === "fine") needs.push({ name: "Fine", types: [MarkerType.FINE] });
        var present = [];
        for (var m = curScore.firstMeasure; m; m = m.nextMeasure) {
            var els = m.elements || [];
            for (var i = 0; i < els.length; i++) {
                if (els[i].type === Element.MARKER) present.push(els[i].markerType);
            }
        }
        var missing = [];
        for (var n = 0; n < needs.length; n++) {
            var found = false;
            for (var t = 0; t < needs[n].types.length; t++) {
                if (present.indexOf(needs[n].types[t]) !== -1) found = true;
            }
            if (!found) missing.push(needs[n].name);
        }
        return missing;
    }

    // params: measure (1-based), marker (a markerKinds name). Segno and Coda belong at the start of the bar,
    // To Coda, Fine and the jumps at its end; MuseScore places each by its type. A marker the bar already has
    // is refused. A jump's reply lists the markers it needs that the score doesn't have yet.
    function addMarker(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "marker"]);
        if (!validation.valid) return validation;
        var kind = markerKinds()[params.marker];
        if (!kind) return { error: "Unknown marker '" + params.marker + "'" };
        var range = measureRange({ startMeasure: params.measure, startStaff: 0, endStaff: 1 });
        if (!range.valid) return range;

        var isJump = kind.marker === undefined;
        var els = range.firstMeasure.elements || [];
        for (var i = 0; i < els.length; i++) {
            var same = isJump
                ? els[i].type === Element.JUMP && els[i].jumpTo === kind.jumpTo && els[i].playUntil === kind.playUntil
                  && els[i].continueAt === kind.continueAt
                : els[i].type === Element.MARKER && els[i].markerType === kind.marker;
            if (same) return { error: "Measure " + params.measure + " already has a " + (isJump ? kind.text : kind.name) };
        }

        var result = executeWithUndo(function() {
            var cursor = createCursor({ startTick: range.startTick, startStaff: 0 });
            cursor.track = 0;
            var e;
            if (isJump) {
                e = newElement(Element.JUMP);
                e.text = kind.text;
                e.jumpTo = kind.jumpTo;
                e.playUntil = kind.playUntil;
                e.continueAt = kind.continueAt;
            } else {
                e = newElement(Element.MARKER);
                e.markerType = kind.marker;
            }
            cursor.add(e);
            return { success: true, added: e.subtypeName() };
        });
        if (!result || result.error) return result;
        result.message = "Added " + result.added + " at measure " + params.measure;
        if (isJump) {
            result.missing = missingMarkers(kind);
            if (result.missing.length) {
                result.warning = kind.text + " needs " + result.missing.join(", ")
                    + ", which the score doesn't have yet: add them with add_marker, or ask the user where they go.";
            }
        }
        return result;
    }

    // Where a chord symbol at a measure and beat (1-based, fractions allowed) on a staff goes: the chord
    // symbol already there, if any, and whether a new one can be added. MuseScore holds chord symbols on beats
    // where no note starts (inside a half note) on segments of their own, but a plugin's cursor only stops
    // where a note or rest starts, so a new one can only go there. noPlace says so, with the beats that have one.
    function chordSymbolPlace(measure, beat, staff) {
        var range = measureRange({ startMeasure: measure, startStaff: staff, endStaff: staff + 1 });
        if (!range.valid) return range;
        range = applyBeats(range, { startBeat: beat });
        if (range.error) return range;

        var m = range.firstMeasure;
        var start = measureStartTick(m);
        var end = measureEndTick(m);
        var beatLength = beatTicks(m);
        var beats = [], canAdd = false, harmony = null;
        for (var seg = m.firstSegment; seg && seg.tick < end; seg = seg.next) {
            if (seg.tick === range.startTick) {
                var anns = seg.annotations || [];
                for (var a = 0; a < anns.length; a++) {
                    if (anns[a].name === "Harmony" && Math.floor(anns[a].track / 4) === staff) harmony = anns[a];
                }
            }
            var hasChordRest = false;
            for (var v = 0; v < 4; v++) {
                var el = seg.elementAt(staff * 4 + v);
                if (el && (el.name === "Chord" || el.name === "Rest")) hasChordRest = true;
            }
            if (!hasChordRest) continue;
            var label = Math.round((1 + (seg.tick - start) / beatLength) * 100) / 100;
            if (beats.indexOf(label) === -1) beats.push(label);
            if (seg.tick === range.startTick) canAdd = true;
        }
        return {
            valid: true, tick: range.startTick, harmony: harmony, canAdd: canAdd,
            noPlace: "No note or rest starts on beat " + beat + " of measure " + measure + " (staff " + staff + "), and a "
                + "plugin can only add a chord symbol where one does: notes or rests start on "
                + (beats.length === 1 ? "beat " : "beats ") + beats.join(", ")
                + ". The user can add it there in MuseScore by hand."
        };
    }

    // The text is set after the chord symbol is added: setting it on a new, unattached Harmony crashes
    // MuseScore 4.7 (it parses the name against the score's style).
    function addChordSymbolAt(tick, staff, text) {
        var cursor = createCursor({ startTick: tick, startStaff: staff });
        var harmony = newElement(Element.HARMONY);
        cursor.add(harmony);
        harmony.text = text;
        return harmony;
    }

    // params: measure, beat (default 1), chord, staff (default 0). Changes the chord symbol on that beat, or
    // adds one. MuseScore parses the name as it does when typed (e.g. "Bb7", "F#m7b5", "C/E").
    function setChordSymbol(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "chord"]);
        if (!validation.valid) return validation;
        var beat = params.beat || 1, staff = params.staff || 0;
        var place = chordSymbolPlace(params.measure, beat, staff);
        if (!place.valid) return place;
        if (!place.harmony && !place.canAdd) return { error: place.noPlace };

        return executeWithUndo(function() {
            var where = " on beat " + beat + " of measure " + params.measure;
            if (place.harmony) {
                var old = String(place.harmony.text || "");
                place.harmony.text = params.chord;
                return { success: true, chord: place.harmony.text, replaced: old || "(name not readable)",
                         message: "Changed " + (old || "the chord symbol") + " to " + place.harmony.text + where };
            }
            var harmony = addChordSymbolAt(place.tick, staff, params.chord);
            return { success: true, chord: harmony.text, message: "Added " + harmony.text + where };
        });
    }

    // params: measure, beat (default 1), toMeasure, toBeat (default 1), staff (default 0). There is no way
    // to move a chord symbol to another tick, so it is deleted and added again with the same name. A chord
    // symbol imported from MusicXML has no readable name until the score is saved, closed and opened again
    // (MuseScore fills in the name only when it loads the file), so it is
    // refused; so is a target beat that already has one.
    function moveChordSymbol(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure", "toMeasure"]);
        if (!validation.valid) return validation;
        var beat = params.beat || 1, toBeat = params.toBeat || 1, staff = params.staff || 0;
        var from = chordSymbolPlace(params.measure, beat, staff);
        if (!from.valid) return from;
        var where = "beat " + beat + " of measure " + params.measure;
        if (!from.harmony) return { error: "There is no chord symbol on " + where + " (staff " + staff + ")" };
        var text = String(from.harmony.text || "");
        if (!text) {
            return { error: "The chord symbol on " + where + " has no readable name: it was imported from MusicXML "
                + "and becomes readable only after the score is saved, closed and opened again (saving alone is not "
                + "enough). Ask the user for its name, then set it "
                + "at the new place with set_chord_symbol and remove this one with remove_annotations "
                + "(kinds chord_symbols, this measure and beat " + beat + ")." };
        }
        var to = chordSymbolPlace(params.toMeasure, toBeat, staff);
        if (!to.valid) return to;
        var toWhere = "beat " + toBeat + " of measure " + params.toMeasure;
        if (to.harmony) {
            return { error: "There is already a chord symbol (" + (to.harmony.text || "name not readable") + ") on "
                + toWhere + ": change it with set_chord_symbol" };
        }
        if (!to.canAdd) return { error: to.noPlace };

        return executeWithUndo(function() {
            removeElement(from.harmony);
            var harmony = addChordSymbolAt(to.tick, staff, text);
            return { success: true, chord: harmony.text, message: "Moved " + harmony.text + " from " + where + " to " + toWhere };
        });
    }

    function breakTypes() {
        return { line: LayoutBreak.LINE, page: LayoutBreak.PAGE, section: LayoutBreak.SECTION };
    }

    // The layout breaks on a measure, optionally only those of one type
    function breaksOn(measure, type) {
        var found = [];
        var els = measure.elements || [];
        for (var i = 0; i < els.length; i++) {
            if (els[i].type === Element.LAYOUT_BREAK && (type === undefined || els[i].layoutBreakType === type)) {
                found.push(els[i]);
            }
        }
        return found;
    }

    // params: measure (1-based), kind ("line", "page" or "section"; default "line"). The break goes at the end
    // of the measure, as from the palette. A break of that kind the measure already has is refused.
    function addBreak(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure"]);
        if (!validation.valid) return validation;
        var kind = params.kind || "line";
        var type = breakTypes()[kind];
        if (type === undefined) return { error: "Unknown break '" + kind + "'" };
        var range = measureRange({ startMeasure: params.measure, startStaff: 0, endStaff: 1 });
        if (!range.valid) return range;
        var existing = breaksOn(range.firstMeasure, type);
        if (existing.length) {
            return { error: "Measure " + params.measure + " already has a " + existing[0].subtypeName() };
        }

        var result = executeWithUndo(function() {
            var lb = newElement(Element.LAYOUT_BREAK);
            lb.layoutBreakType = type;  // before adding: the measure takes its break flags from the type
            range.firstMeasure.add(lb);
            return { success: true };
        });
        if (!result || result.error) return result;
        var added = breaksOn(range.firstMeasure, type);
        if (!added.length) return { error: "MuseScore did not add the break to measure " + params.measure };
        result.added = added[0].subtypeName();
        result.message = "Added a " + result.added + " at the end of measure " + params.measure;
        return result;
    }

    // The systems the measures in a range stand on, as laid out now: [{firstMeasure, lastMeasure}], measures
    // by position. Measures inside a multi-measure rest have no system of their own and are left out.
    function systemsOf(range) {
        var systems = [], current = null, key = null, position = 0;
        for (var m = curScore.firstMeasure; m; m = m.nextMeasure) {
            position++;
            if (position < range.startMeasure) continue;
            if (position > range.endMeasure) break;
            var system = m.parent;
            if (!system || system.name !== "System" || !m.pagePos) continue;
            var page = system.parent && system.parent.name === "Page" ? system.parent.pagenumber : 0;
            var here = page + ":" + Math.round(m.pagePos.y * 10);
            if (here !== key) {
                current = { firstMeasure: position, lastMeasure: position };
                systems.push(current);
                key = here;
            } else {
                current.lastMeasure = position;
            }
        }
        return systems;
    }

    // params: startMeasure, endMeasure (1-based, inclusive), perSystem, method ("locks", the default, or
    // "breaks"). Lays out the range perSystem measures to a system:
    // - "locks": system locks, as Format > Measures per system makes them; the systems keep their measures
    //   when measures before them change.
    // - "breaks": a system break after every perSystem measures (none after the score's last measure).
    // Either way the range's system breaks and the system locks there are removed first, so the result is exactly
    // perSystem measures to a system; perSystem 0 only removes them, back to MuseScore's own layout. Page and
    // section breaks stay. The reply gives the systems as laid out afterwards.
    function setMeasuresPerSystem(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["startMeasure", "perSystem"]);
        if (!validation.valid) return validation;
        var range = measureRange(params);
        if (!range.valid) return range;
        var n = params.perSystem;
        var method = params.method || "locks";
        if (method !== "locks" && method !== "breaks") return { error: "Unknown method '" + method + "'" };
        if (n < 0) return { error: "perSystem must be 0 or more" };

        // addRemoveSystemLocks acts on the selected measures, and only sees a selection made before the undo
        // step starts. A range ending at the score's end tick leaves the last measure out, so it ends past it.
        var selectEnd = range.lastMeasure.nextMeasure ? range.endTick : range.lastMeasure.lastSegment.tick + 1;
        curScore.selection.selectRange(range.startTick, selectEnd, 0, curScore.nstaves);
        var result = executeWithUndo(function() {
            var removed = 0;
            var measures = [];
            for (var m = range.firstMeasure; m; m = m.nextMeasure) {
                measures.push(m);
                if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
            }
            for (var i = 0; i < measures.length; i++) {
                var lines = breaksOn(measures[i], LayoutBreak.LINE);
                for (var b = 0; b < lines.length; b++) {
                    measures[i].remove(lines[b]);
                    removed++;
                }
            }
            // With lock false, the locks in the selection are removed, then one is added every n measures
            curScore.addRemoveSystemLocks(method === "locks" ? n : 0, false);
            curScore.selection.clear();
            if (method === "breaks" && n > 0) {
                for (var j = n - 1; j < measures.length; j += n) {
                    if (!measures[j].nextMeasure) break;
                    var lb = newElement(Element.LAYOUT_BREAK);
                    lb.layoutBreakType = LayoutBreak.LINE;
                    measures[j].add(lb);
                }
            }
            return { success: true, removed_breaks: removed };
        });
        if (!result || result.error) return result;
        result.systems = systemsOf(range);
        return result;
    }

    // The kind of an element, by the names find_elements and remove_annotations use; "" for other elements.
    // Texts and labels are staff or expression texts, labels being the boxed ones (add_label).
    function elementKind(e) {
        if (e.type === Element.MARKER) return "markers";
        if (e.type === Element.JUMP) return "jumps";
        switch (e.name) {
            case "Harmony": return "chord_symbols";
            case "Dynamic": return "dynamics";
            case "Hairpin": case "HairPin": return "hairpins";
            case "Clef": return "clefs";
            case "KeySig": return "key_signatures";
            case "Lyrics": return "lyrics";
            case "RehearsalMark": return "rehearsal_marks";
            case "Tempo": case "TempoText": return "tempo";
            case "StaffText": case "Expression": case "SystemText":
            case "PlayTechAnnotation": case "Sticking": case "FiguredBass":
                return e.frameType && !isTranslucent(e.frameBgColor) ? "labels" : "texts";
        }
        return "";
    }

    function elementText(e) {
        if (e.type === Element.MARKER) return e.subtypeName();
        if (e.name === "Dynamic" && typeof e.subtypeName === "function") return e.subtypeName();
        if (e.name === "Hairpin" || e.name === "HairPin") return e.hairpinType === HairpinType.DIMINUENDO ? "diminuendo" : "crescendo";
        if (e.name === "Clef" && typeof e.subtypeName === "function") return e.subtypeName();
        if (e.name === "KeySig") return String(e.key !== undefined ? e.key : e.keySig !== undefined ? e.keySig : "");
        return String(e.text || "").replace(/<[^>]*>/g, "");
    }

    // The elements of the given kinds in a range of measures and staves, optionally only on one beat or with a
    // text containing (or, with exact, equal to) `contains`: [{element, measure (position), beat, staff, kind,
    // text}]. Markers and jumps belong to the measure; they are found on every staff range that holds staff 0
    // and have no beat.
    function matchingElements(params) {
        var range = measureRange(params);
        if (!range.valid) return range;
        var kinds = params.kinds && params.kinds.length ? params.kinds
            : ["chord_symbols", "dynamics", "hairpins", "clefs", "key_signatures", "lyrics",
               "markers", "jumps", "texts", "labels", "rehearsal_marks", "tempo"];
        var contains = params.contains || "";
        var exact = params.exact === true;
        var found = [];
        function keep(e, kind, text) {
            if (kinds.indexOf(kind) === -1) return false;
            if (contains && (exact ? text !== contains : text.indexOf(contains) === -1)) return false;
            return true;
        }
        var position = params.startMeasure;
        for (var m = range.firstMeasure; m; m = m.nextMeasure, position++) {
            var start = measureStartTick(m), end = measureEndTick(m), beatLength = beatTicks(m);
            var els = m.elements || [];
            if (range.startStaff === 0) {
                for (var i = 0; i < els.length; i++) {
                    var kind = elementKind(els[i]);
                    if (kind && keep(els[i], kind, elementText(els[i]))) {
                        found.push({ element: els[i], measure: position, staff: 0, kind: kind, text: elementText(els[i]) });
                    }
                }
            }
            for (var seg = m.firstSegment; seg && seg.tick < end; seg = seg.next) {
                var beat = Math.round((1 + (seg.tick - start) / beatLength) * 100) / 100;
                if (params.beat && beat !== params.beat) continue;
                for (var st = range.startStaff; st < range.endStaff; st++) {
                    for (var v = 0; v < 4; v++) {
                        var segmentElement = seg.elementAt(st * 4 + v);
                        var segmentKind = segmentElement ? elementKind(segmentElement) : "";
                        if (segmentKind && ["clefs", "key_signatures"].indexOf(segmentKind) !== -1 && keep(segmentElement, segmentKind, elementText(segmentElement))) {
                            found.push({ element: segmentElement, measure: position, beat: beat, staff: st, kind: segmentKind, text: elementText(segmentElement) });
                        }
                        if (segmentElement && segmentElement.name === "Chord") {
                            var lyrics = segmentElement.lyrics || [];
                            for (var ly = 0; ly < lyrics.length; ly++) {
                                if (lyrics[ly] && keep(lyrics[ly], "lyrics", elementText(lyrics[ly]))) {
                                    found.push({ element: lyrics[ly], measure: position, beat: beat, staff: st, kind: "lyrics", text: elementText(lyrics[ly]) });
                                }
                            }
                        }
                    }
                }
                var anns = seg.annotations || [];
                for (var a = 0; a < anns.length; a++) {
                    var staff = Math.floor(anns[a].track / 4);
                    if (staff < range.startStaff || staff >= range.endStaff) continue;
                    var k = elementKind(anns[a]);
                    var text = elementText(anns[a]);
                    if (k && keep(anns[a], k, text)) {
                        found.push({ element: anns[a], measure: position, beat: beat, staff: staff, kind: k, text: text });
                    }
                }
            }
            var spanners = curScore.spanners || [];
            for (var sp = 0; sp < spanners.length; sp++) {
                var span = spanners[sp];
                var tick = span.spannerTick && span.spannerTick.ticks !== undefined ? span.spannerTick.ticks : -1;
                var track = span.track !== undefined ? span.track : span.spannerTrack;
                var staffOfSpan = track !== undefined ? Math.floor(track / 4) : range.startStaff;
                var spanKind = elementKind(span);
                if (spanKind !== "hairpins" || staffOfSpan < range.startStaff || staffOfSpan >= range.endStaff || tick < start || tick >= end) continue;
                var spanBeat = Math.round((1 + (tick - start) / beatLength) * 100) / 100;
                if (params.beat && spanBeat !== params.beat || !keep(span, spanKind, elementText(span))) continue;
                found.push({ element: span, measure: position, beat: spanBeat, staff: staffOfSpan, kind: spanKind, text: elementText(span) });
            }
            if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
        }
        return found;
    }

    // What find_elements reports about an element: where it is and the properties set_properties changes, as
    // the element has them now (its own value, or its style's).
    function describeElement(f) {
        var e = f.element;
        var d = { measure: f.measure, staff: f.staff, kind: f.kind, text: f.text };
        if (f.beat !== undefined) d.beat = f.beat;
        d.placement = e.placement === Placement.BELOW ? "below" : "above";
        var align = e.align;
        d.align = align && align.length ? (["left", "right", "center"][align[0]] || String(align[0])) : null;
        d.fontSize = e.fontSize;
        d.offset = e.offset ? [Math.round(e.offset.x * 100) / 100, Math.round(e.offset.y * 100) / 100] : null;
        d.autoplace = e.autoplace;
        return d;
    }

    // params: startMeasure, endMeasure, startStaff, endStaff, kinds, beat, contains, exact
    function findElements(params) {
        if (!curScore) return { error: "No score open" };
        var found = matchingElements(params);
        if (found.error) return found;
        var elements = [];
        for (var i = 0; i < found.length; i++) elements.push(describeElement(found[i]));
        return { success: true, count: elements.length, elements: elements };
    }

    // params: the selection findElements takes, and what to change: placement ("above"/"below"), align
    // ("left"/"center"/"right"), fontSize (points), offset ([x, y] in staff spaces, replacing the current one),
    // moveBy ([dx, dy] in staff spaces, added to the current offset; y grows downwards) and reset (names of
    // these properties to put back to the style's value). The reply lists the elements as they are afterwards.
    function setProperties(params) {
        if (!curScore) return { error: "No score open" };
        var changes = ["placement", "align", "fontSize", "offset", "moveBy", "reset"];
        var any = false;
        for (var c = 0; c < changes.length; c++) if (params[changes[c]] !== undefined && params[changes[c]] !== null) any = true;
        if (!any) return { error: "Nothing to change: give placement, align, fontSize, offset, moveBy or reset" };
        if (params.align && ["left", "center", "right"].indexOf(params.align) === -1) {
            return { error: "Unknown align '" + params.align + "' (left, center or right)" };
        }
        var found = matchingElements(params);
        if (found.error) return found;
        if (!found.length) return { error: "No elements match; check them with find_elements" };
        for (var u = 0; u < found.length; u++) {
            if ((found[u].kind === "lyrics" || found[u].kind === "clefs" || found[u].kind === "key_signatures") &&
                    (params.placement || params.align || params.fontSize || params.offset || params.moveBy || (params.reset && params.reset.length))) {
                return { error: "Unsupported: setProperties cannot safely edit visual properties of " + found[u].kind + " through the MuseScore plugin API" };
            }
        }

        // The plugin reads align as [h, v] (internal values) but writes it as an Align bitmask
        var hAlign = { left: Align.LEFT, right: Align.RIGHT, center: Align.HCENTER };
        var vAlign = [Align.TOP, Align.VCENTER, Align.BOTTOM, Align.BASELINE];
        var reset = params.reset || [];
        var result = executeWithUndo(function() {
            for (var i = 0; i < found.length; i++) {
                var e = found[i].element;
                if (params.placement) e.placement = params.placement === "below" ? Placement.BELOW : Placement.ABOVE;
                if (params.align) {
                    var current = e.align;
                    var v = current && current.length > 1 ? vAlign[current[1]] : Align.BASELINE;
                    e.align = hAlign[params.align] | v;
                }
                if (params.fontSize) e.fontSize = params.fontSize;
                if (params.offset) e.offset = Qt.point(params.offset[0], params.offset[1]);
                if (params.moveBy) {
                    var o = e.offset || { x: 0, y: 0 };
                    e.offset = Qt.point(o.x + params.moveBy[0], o.y + params.moveBy[1]);
                }
                for (var r = 0; r < reset.length; r++) {
                    var name = reset[r] === "moveBy" ? "offset" : reset[r];
                    if (["placement", "align", "fontSize", "offset"].indexOf(name) !== -1) e[name] = undefined;
                }
            }
            return { success: true };
        });
        if (!result || result.error) return result;
        var elements = [];
        for (var j = 0; j < found.length; j++) elements.push(describeElement(found[j]));
        return { success: true, count: elements.length, elements: elements };
    }

    // params: startMeasure, endMeasure (inclusive), stretch (1 is MuseScore's own width, 1.5 half as wide again;
    // more than 0). Sets each measure's layout stretch, as Format > Stretch does.
    function setMeasureStretch(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["startMeasure", "stretch"]);
        if (!validation.valid) return validation;
        if (!(params.stretch > 0)) return { error: "stretch must be more than 0" };
        var range = measureRange(params);
        if (!range.valid) return range;

        var result = executeWithUndo(function() {
            for (var m = range.firstMeasure; m; m = m.nextMeasure) {
                m.userStretch = params.stretch;
                if (measureStartTick(m) >= measureStartTick(range.lastMeasure)) break;
            }
            return { success: true };
        });
        if (!result || result.error) return result;
        var measures = [], position = range.startMeasure;
        for (var mm = range.firstMeasure; mm; mm = mm.nextMeasure, position++) {
            measures.push({ measure: position, stretch: mm.userStretch });
            if (measureStartTick(mm) >= measureStartTick(range.lastMeasure)) break;
        }
        return { success: true, measures: measures };
    }

    // Bar counts of the sections, e.g. "2x4+2". mode "label" (default, the user's choice) writes the count in
    // parentheses in the measure's rehearsal mark: "Chorus 1 (2x4)", placed and spaced by MuseScore with the label. mode "beside" adds a staff text right of the rehearsal mark, at
    // the mark's height: its autoplace is off and its offset is set from the mark's laid-out position, so it
    // stays level with the label wherever the system starts and other texts don't push it around.
    // counts: [{measure, text}]. Counts added before at those measures, in either form (a "(...)" count at the
    // end of the label, bold staff texts made only of digits, "x" and "+"), are replaced; clear: true only
    // removes them. clearAll: true first removes such staff texts anywhere on the first staff (counts left on
    // other bars by earlier edits).
    function addSectionCounts(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["counts"]);
        if (!validation.valid) return validation;
        var color = params.color || "#d62728";
        var fontSize = params.fontSize || 12;
        var gap = params.gap !== undefined ? params.gap : 0.8;  // spaces between the label's box and the count
        var inLabel = (params.mode || "label") === "label";

        return executeWithUndo(function() {
            var placed = [], skipped = [], removed = 0, labelled = [];
            if (params.clearAll) {
                var stale = [];
                for (var sm = curScore.firstMeasure; sm; sm = sm.nextMeasure) {
                    for (var ss = sm.firstSegment; ss; ss = ss.nextInMeasure) {
                        var anns = ss.annotations || [];
                        for (var sa = 0; sa < anns.length; sa++) {
                            if (Math.floor(anns[sa].track / 4) === 0 && isSectionCount(anns[sa])) stale.push(anns[sa]);
                        }
                    }
                }
                for (var st = 0; st < stale.length; st++) removeElement(stale[st]);
                removed += stale.length;
            }
            var minTick = -1, maxTick = 0;
            for (var i = 0; i < params.counts.length; i++) {
                var c = params.counts[i];
                var m = getMeasure(c.measure);
                if (!m) { skipped.push({ measure: c.measure, reason: "no such measure" }); continue; }
                var start = measureStartTick(m), end = measureEndTick(m);
                var mark = null, old = [];
                for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                    var annotations = seg.annotations || [];
                    for (var a = 0; a < annotations.length; a++) {
                        var ann = annotations[a];
                        if (Math.floor(ann.track / 4) !== 0) continue;
                        if (ann.name === "RehearsalMark" && !mark) mark = ann;
                        if (isSectionCount(ann)) old.push(ann);
                    }
                }
                for (var o = 0; o < old.length; o++) removeElement(old[o]);
                removed += old.length;
                if (mark) {
                    var base = labelWithoutCount(mark.text);
                    if (base !== String(mark.text)) { mark.text = base; removed++; }
                }
                if (params.clear) continue;
                if (inLabel) {
                    if (!mark) { skipped.push({ measure: c.measure, reason: "no section label" }); continue; }
                    mark.text = labelWithoutCount(mark.text) + " (" + countText(c.text) + ")";
                    labelled.push(c.measure);
                    continue;
                }

                var cursor = createCursor({ startTick: start, startStaff: 0 });
                var text = newElement(Element.STAFF_TEXT);
                text.text = countText(c.text);
                text.fontSize = fontSize;
                text.fontStyle = 1;  // bold
                text.color = color;
                text.placement = 0;  // above
                if (mark) text.autoplace = false;
                cursor.add(text);
                placed.push({ measure: c.measure, text: text, mark: mark });
                if (minTick < 0 || start < minTick) minTick = start;
                if (end > maxTick) maxTick = end;
            }
            if (placed.length) {
                curScore.doLayout(fraction(minTick, 1920), fraction(maxTick, 1920));
                for (var j = 0; j < placed.length; j++) {
                    var p = placed[j];
                    if (!p.mark) continue;
                    var mp = p.mark.pagePos, mb = p.mark.bbox, tp = p.text.pagePos, tb = p.text.bbox;
                    var dx = (mp.x + mb.x + mb.width + gap) - (tp.x + tb.x);
                    var dy = (mp.y + mb.y + mb.height / 2) - (tp.y + tb.y + tb.height / 2);
                    // Clear what is already there: past texts (e.g. the tempo) to the right, above notes and
                    // symbols (e.g. hi-hat signs at that height)
                    var obstacles = countObstacles(p.measure, p.text, p.mark);
                    for (var tries = 0; tries < 12; tries++) {
                        var box = { x0: tp.x + tb.x + dx, x1: tp.x + tb.x + tb.width + dx,
                                    y0: tp.y + tb.y + dy, y1: tp.y + tb.y + tb.height + dy };
                        var hit = null;
                        for (var h = 0; h < obstacles.length && !hit; h++) {
                            var ob = obstacles[h];
                            if (ob.x0 < box.x1 && ob.x1 > box.x0 && ob.y0 < box.y1 && ob.y1 > box.y0) hit = ob;
                        }
                        if (!hit) break;
                        if (hit.text) dx += hit.x1 + gap - box.x0;
                        else dy -= box.y1 - (hit.y0 - 0.3);
                    }
                    var off = p.text.offset;
                    p.text.offset = Qt.point(off.x + dx, off.y + dy);
                    // Autoplace stays off: turned back on, MuseScore pushed counts into the notes. So the count is
                    // not part of the system's outline and the system above isn't kept clear of it: mode "label"
                    // has no such problem.
                }
            }
            var noLabel = [];
            for (var k = 0; k < placed.length; k++) if (!placed[k].mark) noLabel.push(placed[k].measure);
            var added = placed.length + labelled.length;
            var result = { success: true, added: added, removed: removed,
                           message: params.clear ? "Removed " + removed + " count(s)" : "Added " + added + " count(s)" };
            if (noLabel.length) result.withoutSectionLabel = noLabel;
            if (skipped.length) result.skipped = skipped;
            return result;
        });
    }

    // Laid-out boxes (page coordinates, spaces) near a section count on staff 1: texts in its measure and the
    // next one (text: true), and the notes and articulations of their chords.
    function countObstacles(measureNumber, self, mark) {
        var out = [];
        function add(el, isText) {
            if (!el || sameElement(el, self) || sameElement(el, mark)) return;
            var pp = el.pagePos, bb = el.bbox;
            if (!bb || bb.width <= 0 || bb.height <= 0) return;
            out.push({ x0: pp.x + bb.x, x1: pp.x + bb.x + bb.width, y0: pp.y + bb.y, y1: pp.y + bb.y + bb.height, text: isText });
        }
        var m = getMeasure(measureNumber);
        for (var n = 0; m && n < 2; n++, m = m.nextMeasure) {
            for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                var annotations = seg.annotations || [];
                for (var a = 0; a < annotations.length; a++) {
                    if (Math.floor(annotations[a].track / 4) === 0) add(annotations[a], true);
                }
                for (var v = 0; v < 4; v++) {
                    var el = seg.elementAt(v);
                    if (!el || el.name !== "Chord") continue;
                    var notes = el.notes || [];
                    for (var k = 0; k < notes.length; k++) add(notes[k], false);
                    var arts = el.articulations || [];
                    for (var r = 0; r < arts.length; r++) add(arts[r], false);
                }
            }
        }
        return out;
    }

    function sameElement(a, b) {
        if (!a || !b) return false;
        return typeof a.is === "function" ? a.is(b) : a === b;
    }

    // A rehearsal mark's text without a trailing bar count in parentheses ("Chorus 1 (2x4)" -> "Chorus 1")
    function labelWithoutCount(text) {
        return String(text || "").replace(/\s*\((?:<[^>]*>)*[0-9][0-9x+ ]*(?:<[^>]*>)*\)\s*$/, "");
    }

    // A count as written: "2x4+2" (brackets around it are dropped: the label mode adds its own)
    function countText(text) {
        return String(text).replace(/^\s*\(\s*/, "").replace(/\s*\)\s*$/, "");
    }

    function isSectionCount(el) {
        if (el.name !== "StaffText" || el.frameType) return false;
        var plain = String(el.text || "").replace(/<[^>]*>/g, "").trim();
        return /^\(?\s*[0-9][0-9x+ ]*\)?$/.test(plain) && (el.fontStyle & 1) === 1;
    }

    // ========================================
    // SCORE FILES & PARTS
    // ========================================

    // staff index -> Part, from each part's track range (4 tracks per staff, endTrack exclusive)
    function staffParts() {
        var map = {};
        var parts = curScore.parts || [];
        for (var p = 0; p < parts.length; p++) {
            var part = parts[p];
            for (var s = Math.floor(part.startTrack / 4); s < Math.ceil(part.endTrack / 4); s++) {
                map[s] = part;
            }
        }
        return map;
    }

    function isDrumPart(part) {
        if (part.hasDrumStaff) return true;
        return (part.instrumentId || "").indexOf("drum.") === 0;
    }

    // The plugin API has no fileName or saveAs, so whether a score has a file cannot be read here: the server
    // finds the file by the score ID (see ensureScoreId) and decides.
    function scoreFileInfo() {
        if (!curScore) return { error: "No score open" };
        return {
            success: true,
            scoreId: curScore.metaTag("mcpScoreId") || "",
            scoreName: curScore.scoreName || "",
            title: curScore.title || "",
            numMeasures: curScore.nmeasures,
            numStaves: curScore.nstaves
        };
    }

    // The plugin API does not expose a score's file path. The server finds the file by an ID stored in the
    // score's metadata: give the open score one (a new one with renew, e.g. for a copy of another score).
    function ensureScoreId(params) {
        if (!curScore) return { error: "No score open" };
        var id = curScore.metaTag("mcpScoreId");
        if (id && !(params && params.renew)) return { success: true, scoreId: id, created: false };
        id = "mcp-" + Date.now().toString(36) + "-" + Math.floor(Math.random() * 2176782336).toString(36);
        curScore.startCmd();
        curScore.setMetaTag("mcpScoreId", id);
        curScore.endCmd();
        return { success: true, scoreId: id, created: true };
    }

    // Saves the score to the file it is bound to. On a score that has never been saved, MuseScore opens its
    // modal Save dialog and the plugin waits for a person to answer it, so the server calls this only once it
    // has found the score's file by its ID (save_score creates one for a new score without any dialog).
    function saveScore(params) {
        if (!curScore) return { error: "No score open" };
        if (!params || params.fileKnown !== true) {
            return { error: "Refusing to save: MuseScore would open its Save dialog for a score without a file. Use the save_score tool, which creates the file first.", code: "SAVE_NEEDS_FILE" };
        }
        cmd("file-save");
        return { success: true, message: "Score saved" };
    }

    function getScorePath() {
        if (!curScore) return { error: "No score open" };
        return { success: true, path: "", saved: false, note: "The plugin API does not expose the file path; use the get_score_path tool, which looks the file up by score ID." };
    }

    function saveScoreAs(params) {
        return { error: "The plugin API cannot save to a new path; use the save_score tool.", code: "UNSUPPORTED" };
    }

    // Export a copy without saving the score (no Save dialog, no corruption check). writeScore() works for
    // export formats such as MusicXML (.mxl) but not for MuseScore's own .mscz/.mscx in 4.7.
    function exportScore(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["path"]);
        if (!validation.valid) return validation;
        var ext = params.path.split(".").pop().toLowerCase();
        var supported = ["pdf", "svg", "png", "mxl", "musicxml"];
        if (supported.indexOf(ext) === -1) return { error: "Unsupported export format: " + ext + ". Use PDF, SVG, PNG, MXL, or MusicXML" };
        if (!writeScore(curScore, params.path, ext)) return { error: "MuseScore could not export " + params.path };
        return { success: true, path: params.path, format: ext };
    }

    function openedScoreResult(opened, path) {
        if (!opened || !curScore) return { error: "MuseScore could not open " + path };
        selectionState = { startStaff: 0, endStaff: 1, startTick: 0, voice: 0, elements: {} };
        return {
            success: true,
            path: path,
            scoreName: curScore.scoreName || "",
            numMeasures: curScore.nmeasures,
            numStaves: curScore.nstaves
        };
    }

    function openScore(params) {
        var validation = validateParams(params, ["path"]);
        if (!validation.valid) return validation;
        return openedScoreResult(readScore(params.path), params.path);
    }

    // Close the current score and open `path` in its place (MuseScore 4 would open a second score in a new
    // window, out of the plugin's reach). Save first: closing a modified score would show a dialog.
    // If `path` cannot be opened, `fallbackPath` (usually the score just closed) is opened again.
    function reopenScore(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["path"]);
        if (!validation.valid) return validation;
        closeScore(curScore);
        var opened = readScore(params.path);
        if (!opened && params.fallbackPath) {
            var restored = readScore(params.fallbackPath);
            return { error: "MuseScore could not open " + params.path + (restored ? "; reopened " + params.fallbackPath : "") };
        }
        return openedScoreResult(opened, params.path);
    }

    // Remove every part that has none of the given staves (MuseScore 4.7+).
    function removeParts(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["keepStaves"]);
        if (!validation.valid) return validation;
        if (typeof curScore.removeParts !== "function") {
            return { error: "This MuseScore version cannot remove instruments from a plugin (needs 4.7+). Remove them in the Instruments panel." };
        }

        var parts = curScore.parts;
        var remove = [];
        var kept = [];
        for (var p = 0; p < parts.length; p++) {
            var part = parts[p];
            var keep = false;
            for (var s = Math.floor(part.startTrack / 4); s < Math.ceil(part.endTrack / 4); s++) {
                if (params.keepStaves.indexOf(s) !== -1) keep = true;
            }
            if (keep) kept.push(part.longName || part.partName || ""); else remove.push(part);
        }
        if (kept.length === 0) return { error: "None of the staves " + params.keepStaves.join(", ") + " exist" };

        return executeWithUndo(function() {
            curScore.removeParts(remove);
            return { success: true, removed: remove.length, kept: kept, numStaves: curScore.nstaves };
        });
    }

    // ========================================
    // MEASURE NUMBERS
    // ========================================

    // Displayed measure numbers, by position (index 0 = measure 1), following MuseScore's layout rule:
    // add each measure's "add to measure number" offset, then count it unless it is excluded.
    function displayedNumbers() {
        var numbers = [];
        var count = 0;
        for (var m = curScore.firstMeasure; m; m = m.nextMeasure) {
            count += m.noOffset || 0;
            numbers.push(count + 1);
            if (!m.irregular) count++;
        }
        return numbers;
    }

    // The printed numbers and which measures are left out of the count, by position: the server
    // turns the bar numbers users give into positions with them.
    function barNumbers() {
        if (!curScore) return { error: "No score open" };
        var excluded = [];
        for (var m = curScore.firstMeasure; m; m = m.nextMeasure) excluded.push(!!m.irregular);
        return { success: true, numbers: displayedNumbers(), excluded: excluded };
    }

    // Set "Add to measure number" and/or "Exclude from measure count" on one measure.
    function setMeasureNumbering(params) {
        if (!curScore) return { error: "No score open" };
        var validation = validateParams(params, ["measure"]);
        if (!validation.valid) return validation;
        var m = getMeasure(params.measure);
        if (!m) return { error: "Invalid measure number " + params.measure };

        return executeWithUndo(function() {
            if (params.addToNumber !== undefined && params.addToNumber !== null) m.noOffset = params.addToNumber;
            if (params.excludeFromCount !== undefined && params.excludeFromCount !== null) m.irregular = params.excludeFromCount;
            return { success: true, displayedNumber: displayedNumbers()[params.measure - 1],
                     message: "Measure " + params.measure + " now shows number " + displayedNumbers()[params.measure - 1] };
        });
    }

    // Number measures as they are played: after a passage between repeat barlines played N times, the next
    // measure's offset is (N - 1) x the passage length. Every other measure's offset is reset to 0, so the
    // result does not depend on earlier runs. Optional `exclude` lists measures to leave out of the count.
    // Voltas are not taken into account (they are reported).
    function numberAsPlayed(params) {
        if (!curScore) return { error: "No score open" };
        params = params || {};
        var first = curScore.firstMeasure;
        if (first && typeof first.repeatEnd === "undefined") {
            return { error: "Reading repeat barlines needs MuseScore 4.6 or newer" };
        }

        var measures = [];
        for (var m = first; m; m = m.nextMeasure) measures.push(m);
        var offsets = [];
        for (var i = 0; i < measures.length; i++) offsets.push(0);

        var sectionStart = 0;
        var repeats = [];
        for (var j = 0; j < measures.length; j++) {
            if (measures[j].repeatStart) sectionStart = j;
            if (measures[j].repeatEnd) {
                var count = measures[j].repeatCount || 2;
                var length = j - sectionStart + 1;
                if (count > 1 && j + 1 < measures.length) offsets[j + 1] += (count - 1) * length;
                repeats.push({ start: sectionStart + 1, end: j + 1, playCount: count });
                sectionStart = j + 1;
            }
        }

        var voltas = 0;
        var spanners = curScore.spanners || [];
        for (var v = 0; v < spanners.length; v++) {
            if (spanners[v].name === "Volta") voltas++;
        }

        var exclude = params.exclude || [];
        var reset = params.reset === true;
        return executeWithUndo(function() {
            for (var k = 0; k < measures.length; k++) {
                measures[k].noOffset = reset ? 0 : offsets[k];
                if (reset) measures[k].irregular = false;
                else if (exclude.indexOf(k + 1) !== -1) measures[k].irregular = true;
            }
            if (reset) {
                var plain = displayedNumbers();
                return { success: true, reset: true, lastMeasureNumber: plain[plain.length - 1],
                         message: "Bar numbers reset to 1-" + plain[plain.length - 1] };
            }
            var numbers = displayedNumbers();
            var changed = [];
            for (var n = 0; n < measures.length; n++) {
                if (offsets[n]) changed.push({ measure: n + 1, addToNumber: offsets[n], displayedNumber: numbers[n] });
            }
            var result = {
                success: true,
                repeats: repeats,
                offsets: changed,
                lastMeasureNumber: numbers[numbers.length - 1],
                message: "Numbered " + measures.length + " measures as played; the last one shows " + numbers[numbers.length - 1]
            };
            if (voltas) result.warning = voltas + " volta(s) in the score: 1st/2nd endings are not taken into account";
            return result;
        });
    }

    // ========================================
    // SCORE ANALYSIS
    // ========================================

    function getScore(params) {
        if (!curScore) return { error: "No score open" };

        try {
            return { success: true, analysis: getScoreSummary(params) };
        } catch (e) {
            return { error: e.toString() };
        }
    }

    // The measure's own elements: markers (Segno, Coda, To Coda, Fine), jumps (D.S. al Coda…) and
    // line, page and section breaks. They hang on the measure, not on a segment, so the annotation
    // loop never sees them. A marker's text is a symbol (<sym>coda</sym>), so the type's name is used.
    function measureElementsOf(measure) {
        var found = [];
        var els = measure.elements || [];
        for (var i = 0; i < els.length; i++) {
            var e = els[i];
            if (e.type !== Element.MARKER && e.type !== Element.JUMP && e.type !== Element.LAYOUT_BREAK) continue;
            var text = String(e.text || "").replace(/<[^>]*>/g, "");
            var name = typeof e.subtypeName === "function" ? e.subtypeName() : "";
            found.push({ name: e.name, text: e.type === Element.JUMP && text ? text : (name || text) });
        }
        return found;
    }

    // Read score-level notation only when the QML object exposes the property.
    // Element enums and property names differ between MuseScore plugin versions;
    // never turn an absent property into a guessed clef or key signature.
    function scoreMetadata(firstMeasure, lastMeasure, firstNumber, staffIndices) {
        var metadata = {
            timeSignatures: [],
            clefs: [],
            keySignatures: [],
            warnings: [],
            unsupported: []
        };
        var clefs = [], keys = [], sawClef = false, sawKey = false;
        var lastTime = "";
        var measureNumber = firstNumber;
        for (var m = firstMeasure; m; m = m.nextMeasure, measureNumber++) {
            var sig = m.timesigActual;
            var timeValue = sig ? { numerator: sig.numerator, denominator: sig.denominator } : null;
            var timeKey = timeValue ? timeValue.numerator + "/" + timeValue.denominator : "unknown";
            if (timeKey !== lastTime) {
                metadata.timeSignatures.push({ measure: measureNumber, startTick: measureStartTick(m), value: timeValue });
                lastTime = timeKey;
            }
            for (var s = 0; s < staffIndices.length; s++) {
                var staff = staffIndices[s];
                for (var seg = m.firstSegment; seg; seg = seg.nextInMeasure) {
                    var el = seg.elementAt(staff * 4);
                    if (!el) continue;
                    if (el.name === "Clef") {
                        sawClef = true;
                        var clefValue = typeof el.clefType !== "undefined" ? el.clefType
                                      : (typeof el.clef !== "undefined" ? el.clef : null);
                        clefs.push({ staff: staff, startTick: seg.tick, value: clefValue });
                    } else if (el.name === "KeySig") {
                        sawKey = true;
                        var keyValue = typeof el.key !== "undefined" ? el.key
                                     : (typeof el.keySig !== "undefined" ? el.keySig : null);
                        keys.push({ staff: staff, startTick: seg.tick, value: keyValue });
                    }
                }
            }
            if (measureStartTick(m) >= measureStartTick(lastMeasure)) break;
        }
        if (sawClef) metadata.clefs = clefs;
        if (sawKey) metadata.keySignatures = keys;
        return metadata;
    }

    // opts: startMeasure / endMeasure (1-based, inclusive), staves (list of staff indices),
    // includeElements (false returns only measure positions, which navigation uses).
    function getScoreSummary(opts) {
        if (!curScore) return { error: "No score open" };

        opts = opts || {};
        var total = curScore.nmeasures;
        var numbers = displayedNumbers();
        var first = Math.max(1, opts.startMeasure || 1);
        var last = Math.min(total, opts.endMeasure || total);
        var includeElements = opts.includeElements !== false;

        var staffIndices = [];
        if (opts.staves && opts.staves.length) {
            for (var s = 0; s < opts.staves.length; s++) {
                if (opts.staves[s] >= 0 && opts.staves[s] < curScore.nstaves) staffIndices.push(opts.staves[s]);
            }
        } else {
            for (var a = 0; a < curScore.nstaves; a++) staffIndices.push(a);
        }

        var score = {
            title: curScore.metaTag("workTitle") || curScore.title || "",
            numMeasures: total,
            startMeasure: first,
            endMeasure: last,
            measures: [],
            staves: [],
            metadata: null
        };

        var partOf = staffParts();
        for (var i = 0; i < staffIndices.length; i++) {
            var idx = staffIndices[i];
            var staff = curScore.staves && curScore.staves[idx] ||
                       (typeof curScore.staff === "function" ? curScore.staff(idx) : null);
            var part = partOf[idx];
            score.staves.push({
                name: `staff${idx}`,
                index: idx,
                partName: part ? (part.longName || part.partName || "") : "",
                shortName: part ? (part.shortName || "") : (staff ? staff.shortName : ""),
                instrumentId: part ? (part.instrumentId || "") : "",
                isDrums: part ? isDrumPart(part) : false,
                visible: staff ? !staff.invisible : true
            });
        }

        var m = getMeasure(first);
        score.metadata = scoreMetadata(m, getMeasure(last), first, staffIndices);
        for (var n = first; m && n <= last; n++, m = m.nextMeasure) {
            var startTick = measureStartTick(m);
            var endTick = measureEndTick(m);
            var sig = m.timesigActual;
            var entry = { measure: n, number: numbers[n - 1], startTick: startTick, durationTicks: endTick - startTick,
                          timeSignature: sig ? { numerator: sig.numerator, denominator: sig.denominator } : null };
            if (m.repeatStart) entry.repeatStart = true;
            if (m.repeatEnd) entry.repeatEnd = m.repeatCount || 2;
            if (m.irregular) entry.irregular = true;  // excluded from the bar count (e.g. a count-in bar)

            if (includeElements) {
                entry.numElements = 0;
                entry.elements = {};
                for (var j = 0; j < staffIndices.length; j++) {
                    entry.elements[`staff${staffIndices[j]}`] = [];
                }

                entry.markings = [];
                var seg = m.firstSegment;
                while (seg && seg.tick < endTick) {
                    for (var k = 0; k < staffIndices.length; k++) {
                        for (var v = 0; v < 4; v++) {
                            var processed = processElement(seg.elementAt(staffIndices[k] * 4 + v));
                            if (processed) {
                                processed.startTick = seg.tick;
                                processed.voice = v;
                                entry.elements[`staff${staffIndices[k]}`].push(processed);
                                entry.numElements++;
                            }
                        }
                    }
                    var annotations = seg.annotations || [];
                    for (var a = 0; a < annotations.length; a++) {
                        var ann = annotations[a];
                        var annStaff = Math.floor(ann.track / 4);
                        if (staffIndices.indexOf(annStaff) === -1) continue;
                        entry.markings.push({
                            name: ann.name,
                            text: typeof ann.subtypeName === "function" && ann.name === "Dynamic" ? ann.subtypeName()
                                  : String(ann.text || "").replace(/<[^>]*>/g, ""),
                            staff: annStaff,
                            startTick: seg.tick,
                            highlighted: isMarkingHighlight(ann) ? true : false
                        });
                    }
                    seg = seg.next;
                }
                var scoreSpanners = curScore.spanners || [];
                for (var si = 0; si < scoreSpanners.length; si++) {
                    var scoreSpanner = scoreSpanners[si];
                    var scoreTick = scoreSpanner.spannerTick && scoreSpanner.spannerTick.ticks !== undefined ? scoreSpanner.spannerTick.ticks : -1;
                    var scoreTrack = scoreSpanner.track !== undefined ? scoreSpanner.track : scoreSpanner.spannerTrack;
                    var scoreStaff = scoreTrack !== undefined ? Math.floor(scoreTrack / 4) : -1;
                    var spannerNames = ["Hairpin", "HairPin", "Slur", "Volta", "Pedal", "Ottava", "Glissando", "TextLine", "Trill", "GradualTempoChange"];
                    if (scoreStaff >= 0 && staffIndices.indexOf(scoreStaff) !== -1 && scoreTick >= startTick && scoreTick < endTick &&
                            spannerNames.indexOf(scoreSpanner.name) !== -1) {
                        entry.markings.push({ name: scoreSpanner.name, text: elementText(scoreSpanner), staff: scoreStaff,
                                              startTick: scoreTick, highlighted: isMarkingHighlight(scoreSpanner) });
                    }
                }
                entry.measureElements = measureElementsOf(m);
            }
            score.measures.push(entry);
        }
        return score;
    }

    // ========================================
    // INITIALIZATION
    // ========================================

    onRun: {
        console.log("Starting MuseScore API Server (Clean Version) on port 8765");
        bindWebsocketServer();

        if (curScore) {
            initCursorState();
        }
    }
}
