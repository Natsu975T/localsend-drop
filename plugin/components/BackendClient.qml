pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// Connection to localsend-dropd (JSON lines over a Unix socket, see IPC.md).
// Quickshell's Socket cannot redial after a failed attempt, so every attempt
// gets a fresh Socket instance through a Loader.
Item {
    id: root

    readonly property int supportedIpc: 1

    property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000") + "/localsend-drop.sock"
    property bool active: true

    property bool linkUp: false
    property bool compatible: true
    property string backendVersion: ""
    property bool multicast: true
    property var devices: []
    property bool discovering: false
    property var transfer: null
    property string alias: ""
    property var receive: ({ enabled: false, running: false, error: null, dir: "" })
    property var incoming: null
    property var history: []
    // options editable from the settings page: { values: {...}, custom: [keys], file }
    property var settings: ({ values: {}, custom: [], file: "" })

    property int _attempt: 0
    property int _req: 0
    property var _callbacks: ({})
    property bool _startRequested: false

    signal transferFinished(var transfer)

    function send(cmd, args, callback) {
        const socket = loader.item;
        if (!socket || !linkUp) {
            if (callback)
                callback({ ok: false, error: "offline", message: "Backend not running" });
            return;
        }
        _req += 1;
        const req = String(_req);
        if (callback)
            _callbacks[req] = callback;
        socket.write(JSON.stringify(Object.assign({ cmd: cmd, req: req }, args || {})) + "\n");
        socket.flush();
    }

    function discover() { send("discover"); }
    function inspect(paths, cb) { send("inspect", { paths: paths }, cb); }
    function sendFiles(deviceId, paths, pin, cb) { send("send", { device: deviceId, paths: paths, pin: pin || null }, cb); }
    function cancel(cb) { send("cancel", {}, cb); }
    function clear() { send("clear"); }
    function setReceive(on) { send("set_receive", { enabled: on }); }
    function accept(id) { send("accept", { id: id }); }
    function decline(id) { send("decline", { id: id }); }
    function receiveCancel() { send("receive_cancel"); }
    function receiveClear() { send("receive_clear"); }
    function setSettings(patch, cb) { send("set_settings", { settings: patch }, cb); }

    // Ask systemd to start the backend once if it is not reachable.
    function startBackend() {
        if (_startRequested)
            return;
        _startRequested = true;
        Quickshell.execDetached(["systemctl", "--user", "start", "localsend-dropd.service"]);
    }

    function _handle(line) {
        if (!line)
            return;
        let ev;
        try {
            ev = JSON.parse(line);
        } catch (e) {
            console.warn("LocalSendDrop: bad message from backend", line.substring(0, 120));
            return;
        }
        if (ev.req && _callbacks[ev.req]) {
            const cb = _callbacks[ev.req];
            delete _callbacks[ev.req];
            cb(ev);
        }
        switch (ev.event) {
        case "status":
            backendVersion = ev.version || "";
            compatible = ev.ipc === supportedIpc;
            multicast = ev.multicast !== false;
            transfer = ev.transfer && ev.transfer.id ? ev.transfer : null;
            alias = ev.alias || "";
            if (ev.receive)
                receive = ev.receive;
            incoming = ev.incoming && ev.incoming.id ? ev.incoming : null;
            history = ev.history || [];
            if (ev.settings)
                settings = ev.settings;
            // fall through: status carries the device list too
        case "devices":
            devices = ev.devices || [];
            discovering = !!ev.discovering;
            break;
        case "receive":
            receive = ev;
            break;
        case "incoming":
            incoming = ev.id ? ev : null;
            break;
        case "settings":
            settings = ev;
            if (ev.values && ev.values.alias)
                alias = ev.values.alias;
            break;
        case "history":
            history = ev.items || [];
            break;
        case "transfer": {
            const t = ev.id ? ev : null;
            const wasRunning = transfer && ["preparing", "waiting", "sending", "cancelling"].indexOf(transfer.state) >= 0;
            transfer = t;
            if (t && t.finishedAt && wasRunning)
                transferFinished(t);
            break;
        }
        }
    }

    function _failPending() {
        const cbs = _callbacks;
        _callbacks = {};
        for (const k in cbs)
            cbs[k]({ ok: false, error: "offline", message: "Backend disconnected" });
    }

    function _restart() {
        loader.active = false;
        loader.active = root.active;
    }

    function _scheduleReconnect() {
        const base = Math.min(500 * Math.pow(2, Math.min(_attempt, 5)), 15000);
        retry.interval = base;
        retry.restart();
        _attempt += 1;
        if (_attempt === 2)
            startBackend();
    }

    onActiveChanged: _restart()
    Component.onCompleted: _restart()

    Loader {
        id: loader
        active: false
        onLoaded: item.connected = true

        sourceComponent: Socket {
            path: root.socketPath
            parser: SplitParser {
                onRead: line => root._handle(line)
            }

            onConnectionStateChanged: {
                root.linkUp = connected;
                if (connected) {
                    root._attempt = 0;
                    root._startRequested = false;
                    root.send("hello");
                    return;
                }
                root._failPending();
                if (root.active)
                    root._scheduleReconnect();
            }

            onError: err => {
                if (root.active && !root.linkUp)
                    root._scheduleReconnect();
            }
        }
    }

    Timer {
        id: retry
        repeat: false
        onTriggered: if (root.active && !root.linkUp) root._restart()
    }
}
