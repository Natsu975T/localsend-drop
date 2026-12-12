pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import "utils.js" as Utils

// Send workflow shared by the dash tab and card: dropped paths (a plugin global
// variable, so a drop on the island reaches the tab), device choice, confirmation.
QtObject {
    id: c

    required property var backend
    property var popoutService: null

    readonly property string pid: "localSendDrop"
    property var pendingPaths: PluginService.getGlobalVar("localSendDrop", "pendingPaths", [])
    property var summary: null
    property bool inspecting: false
    property string selectedId: ""
    property bool confirming: false
    property bool needPin: false
    property string pin: ""

    readonly property var transfer: backend.transfer
    readonly property bool running: Utils.isRunning(transfer)
    readonly property var selectedDevice: {
        const list = backend.devices;
        for (let i = 0; i < list.length; i++)
            if (list[i].id === selectedId)
                return list[i];
        return null;
    }

    property Connections _globals: Connections {
        target: PluginService
        function onGlobalVarChanged(pluginId, varName) {
            if (pluginId === "localSendDrop" && varName === "pendingPaths") {
                c.pendingPaths = PluginService.getGlobalVar("localSendDrop", "pendingPaths", []);
                c.confirming = false;
                c.refreshSummary();
            }
        }
    }

    property Connections _link: Connections {
        target: c.backend
        function onLinkUpChanged() {
            if (c.backend.linkUp && c.pendingPaths.length > 0)
                c.refreshSummary();
        }
    }

    function setPaths(paths) {
        PluginService.setGlobalVar("localSendDrop", "pendingPaths", paths);
    }

    function addPaths(paths) {
        const merged = pendingPaths.slice();
        paths.forEach(p => {
            if (merged.indexOf(p) < 0)
                merged.push(p);
        });
        setPaths(merged);
    }

    function stateText(t) {
        if (!t)
            return "";
        const a = t.device ? t.device.alias : "";
        switch (t.state) {
        case "preparing":
            return I18n.trFor("localSendDrop", "Preparing…");
        case "waiting":
            return I18n.trFor("localSendDrop", "Waiting for %1 to accept…").arg(a);
        case "sending":
            return I18n.trFor("localSendDrop", "Sending to %1").arg(a);
        case "cancelling":
            return I18n.trFor("localSendDrop", "Cancelling…");
        case "done":
            return I18n.trFor("localSendDrop", "Sent to %1").arg(a);
        case "cancelled":
            return I18n.trFor("localSendDrop", "Transfer cancelled");
        case "rejected":
            return I18n.trFor("localSendDrop", "%1 declined the transfer").arg(a);
        case "pin_required":
            return I18n.trFor("localSendDrop", "%1 requires a PIN").arg(a);
        case "busy":
            return I18n.trFor("localSendDrop", "%1 is busy, try again shortly").arg(a);
        case "unreachable":
            return I18n.trFor("localSendDrop", "%1 is not reachable").arg(a);
        case "timeout":
            return I18n.trFor("localSendDrop", "%1 did not answer in time").arg(a);
        default:
            return t.message || I18n.trFor("localSendDrop", "Transfer failed");
        }
    }

    function refreshSummary() {
        if (pendingPaths.length === 0) {
            summary = null;
            return;
        }
        inspecting = true;
        backend.inspect(pendingPaths, r => {
            inspecting = false;
            summary = r.ok ? r : null;
        });
    }

    function removePath(path) {
        const rest = pendingPaths.filter(p => p !== path);
        if (rest.length === 0)
            resetCompose();
        else
            setPaths(rest);
    }

    function resetCompose() {
        setPaths([]);
        summary = null;
        selectedId = "";
        confirming = false;
        needPin = false;
        pin = "";
    }

    function confirmSend() {
        if (!selectedDevice)
            return;
        backend.sendFiles(selectedId, pendingPaths, needPin ? pin : "", r => {
            if (!r.ok)
                ToastService.showError(r.message || I18n.trFor("localSendDrop", "Transfer failed"));
        });
    }

    function backend_cancel() {
        backend.cancel(r => {
            if (!r.ok && r.error !== "idle")
                ToastService.showError(r.message || I18n.trFor("localSendDrop", "Transfer failed"));
        });
    }

    function backToConfirm(askPin) {
        backend.clear();
        needPin = askPin;
        confirming = true;
    }

    function finishAndClose() {
        backend.clear();
        resetCompose();
    }

    function closePopout() {
        // in the dash there is nothing to close: just return to the idle view
    }

    Component.onCompleted: refreshSummary()
}
