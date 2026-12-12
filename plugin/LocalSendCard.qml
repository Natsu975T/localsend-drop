pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.Modals.FileBrowser
import qs.DCommon.Widgets
import "./components"
import "./components/utils.js" as Utils

// Overview card. One view at a time, the most urgent first:
//   incoming request → Accept / Decline
//   transfer in progress (in or out) → progress + cancel
//   finished incoming → Open folder / Close
//   idle → "Send files" button + receive switch
// Files dropped on the card, or picked with "Send files", open the LocalSend tab.
DashCardComponent {
    id: card

    title: "LocalSend"
    clickable: false

    readonly property var inc: backend.incoming
    readonly property var out: backend.transfer
    readonly property var rx: backend.receive || ({})
    readonly property string view: {
        if (!backend.linkUp)
            return "offline";
        if (inc && inc.state === "pending")
            return "request";
        if (inc && inc.state === "receiving")
            return "receiving";
        if (out && Utils.isRunning(out))
            return "sending";
        if (inc)
            return "received";
        if (out)
            return "sent";
        return "idle";
    }

    // Resized large in the dashboard editor, the card becomes the full LocalSend panel
    // (the Island's dashboard lists no plugin tabs, but it shows plugin cards).
    readonly property bool full: width >= 560 && height >= 300

    tone: view === "request" && !full ? "primary" : ""

    // look for devices when the full panel becomes visible
    onLiveChanged: if (live && full && backend.linkUp) backend.discover()
    onFullChanged: if (live && full && backend.linkUp) backend.discover()

    function openTab(paths) {
        if (paths && paths.length > 0)
            PluginService.setGlobalVar("localSendDrop", "pendingPaths", paths);
        // The Island's dashboard only lists Dux Shell's own tabs, so the LocalSend tab
        // lives in the regular dashboard: leave the Island face, then open that one.
        PopoutService.dankIslandRouter?.closeDash?.();
        const ps = card.popoutService || PopoutService;
        Qt.callLater(() => ps.openDankDash("plugin_localSendDrop"));
    }

    function receiveLine() {
        if (!rx.enabled)
            return I18n.trFor("localSendDrop", "Receiving is off");
        if (rx.error === "app_running")
            return I18n.trFor("localSendDrop", "The LocalSend app is open: it receives instead");
        if (rx.error === "port_busy")
            return I18n.trFor("localSendDrop", "Port %1 is used by another program").arg(rx.port);
        return I18n.trFor("localSendDrop", "Visible as %1").arg(backend.alias);
    }

    function sentLine() {
        if (!out || !out.device)
            return "";
        switch (out.state) {
        case "done":
            return I18n.trFor("localSendDrop", "Sent to %1").arg(out.device.alias);
        case "rejected":
            return I18n.trFor("localSendDrop", "%1 declined the transfer").arg(out.device.alias);
        case "cancelled":
            return I18n.trFor("localSendDrop", "Transfer cancelled");
        default:
            return out.message || I18n.trFor("localSendDrop", "Transfer failed");
        }
    }

    function receivedLine() {
        if (!inc)
            return "";
        switch (inc.state) {
        case "done":
            return I18n.trFor("localSendDrop", "Received from %1").arg(inc.sender.alias);
        case "declined":
            return I18n.trFor("localSendDrop", "Declined");
        case "expired":
            return I18n.trFor("localSendDrop", "Request expired");
        case "cancelled":
            return I18n.trFor("localSendDrop", "Transfer cancelled");
        default:
            return inc.message || I18n.trFor("localSendDrop", "Transfer failed");
        }
    }

    BackendClient {
        id: backend
    }

    FileBrowserModal {
        id: picker
        browserTitle: I18n.trFor("localSendDrop", "Choose files to send")
        multiple: true
        startPath: Quickshell.env("HOME")
        onAccepted: paths => card.openTab(paths.map(p => String(p).startsWith("/") ? String(p) : Utils.urlToPath(p)).filter(p => p.length > 0))
    }

    Loader {
        active: card.full
        visible: active
        anchors.fill: parent
        sourceComponent: Flickable {
            clip: true
            contentHeight: fullRow.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            SendController {
                id: controller
                backend: backend
                popoutService: card.popoutService
            }

            Row {
                id: fullRow
                width: parent.width
                spacing: Theme.spacingL
                readonly property real colWidth: (width - spacing) / 2

                SendPanel {
                    width: fullRow.colWidth
                    controller: controller
                    backend: backend
                }

                ReceivePanel {
                    width: fullRow.colWidth
                    backend: backend
                }
            }
        }
    }

    Column {
        visible: !card.full
        width: parent.width
        spacing: Theme.spacingS

        // ---- headline: icon + main text + supporting text
        Row {
            width: parent.width
            spacing: Theme.spacingM

            Rectangle {
                width: 40
                height: 40
                radius: 20
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.withAlpha(card.accentColor, card.view === "request" ? 0.25 : 0.14)

                DIcon {
                    anchors.centerIn: parent
                    size: Theme.iconSize
                    color: card.accentColor
                    name: {
                        switch (card.view) {
                        case "request":
                            return "move_to_inbox";
                        case "receiving":
                            return "download";
                        case "sending":
                            return "upload";
                        case "received":
                            return card.inc && card.inc.state === "done" ? "download_done" : "info";
                        case "sent":
                            return card.out && card.out.state === "done" ? "check_circle" : "info";
                        case "offline":
                            return "cloud_off";
                        default:
                            return card.rx.enabled ? "wifi_tethering" : "portable_wifi_off";
                        }
                    }
                }
            }

            Column {
                width: parent.width - 40 - openButton.width - Theme.spacingM * 2
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                StyledText {
                    width: parent.width
                    elide: Text.ElideRight
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Theme.fontWeightMedium
                    color: card.contentColor
                    text: {
                        switch (card.view) {
                        case "request":
                            return I18n.trFor("localSendDrop", "%1 wants to send you").arg(card.inc.sender.alias);
                        case "receiving":
                            return I18n.trFor("localSendDrop", "Receiving from %1").arg(card.inc.sender.alias);
                        case "sending":
                            return I18n.trFor("localSendDrop", "Sending to %1").arg(card.out.device.alias);
                        case "received":
                            return card.receivedLine();
                        case "sent":
                            return card.sentLine();
                        case "offline":
                            return I18n.trFor("localSendDrop", "LocalSendDrop service is not running");
                        default:
                            return card.rx.enabled ? I18n.trFor("localSendDrop", "Ready to receive") : I18n.trFor("localSendDrop", "Receiving is off");
                        }
                    }
                }

                StyledText {
                    width: parent.width
                    elide: Text.ElideRight
                    font.pixelSize: Theme.fontSizeSmall
                    color: card.mutedColor
                    text: {
                        switch (card.view) {
                        case "request":
                        case "received":
                            return I18n.trFor("localSendDrop", "%1 files, %2").arg(card.inc.files).arg(Utils.formatBytes(card.inc.total)) + " · " + card.inc.names.join(", ");
                        case "receiving":
                            return Utils.formatBytes(card.inc.received) + " / " + Utils.formatBytes(card.inc.total) + (card.inc.speed > 0 ? " · " + Utils.formatBytes(card.inc.speed) + "/s" : "");
                        case "sending":
                            return card.out.state === "waiting" ? I18n.trFor("localSendDrop", "Waiting for %1 to accept…").arg(card.out.device.alias) : Utils.formatBytes(card.out.sent) + " / " + Utils.formatBytes(card.out.total) + (card.out.speed > 0 ? " · " + Utils.formatBytes(card.out.speed) + "/s" : "");
                        case "offline":
                            return "systemctl --user start localsend-dropd";
                        case "sent":
                            return "";
                        default:
                            return card.receiveLine();
                        }
                    }
                }
            }

            DIconButton {
                id: openButton
                anchors.verticalCenter: parent.verticalCenter
                iconName: "open_in_full"
                iconColor: card.accentColor
                tooltipText: I18n.trFor("localSendDrop", "Open LocalSend")
                onClicked: card.openTab([])
            }
        }

        // ---- progress
        Rectangle {
            visible: card.view === "receiving" || card.view === "sending"
            width: parent.width
            height: 6
            radius: 3
            color: Theme.withAlpha(card.accentColor, 0.2)

            Rectangle {
                height: parent.height
                radius: parent.radius
                color: card.accentColor
                width: {
                    const t = card.view === "receiving" ? card.inc : card.out;
                    if (!t || !t.total)
                        return 0;
                    return parent.width * Math.min(1, (card.view === "receiving" ? t.received : t.sent) / t.total);
                }
                Behavior on width {
                    NumberAnimation {
                        duration: 250
                    }
                }
            }
        }

        // ---- actions
        Row {
            anchors.right: parent.right
            spacing: Theme.spacingS

            // incoming request
            DButton {
                visible: card.view === "request"
                variant: "outlined"
                text: I18n.trFor("localSendDrop", "Decline")
                onClicked: backend.decline(card.inc.id)
            }
            DButton {
                visible: card.view === "request"
                variant: "filled"
                iconName: "check"
                text: I18n.trFor("localSendDrop", "Accept")
                onClicked: backend.accept(card.inc.id)
            }

            // in progress
            DButton {
                visible: card.view === "receiving" || card.view === "sending"
                variant: "tonal"
                danger: true
                iconName: "close"
                text: I18n.trFor("localSendDrop", "Cancel")
                onClicked: card.view === "receiving" ? backend.receiveCancel() : backend.cancel()
            }

            // finished
            DButton {
                visible: card.view === "received" && card.inc.state === "done"
                variant: "tonal"
                iconName: "folder_open"
                text: I18n.trFor("localSendDrop", "Open folder")
                onClicked: Quickshell.execDetached(["xdg-open", card.inc.dir])
            }
            DButton {
                visible: card.view === "received" || card.view === "sent"
                variant: "outlined"
                text: I18n.trFor("localSendDrop", "Close")
                onClicked: card.view === "received" ? backend.receiveClear() : backend.clear()
            }

            // idle
            DIconButton {
                visible: card.view === "idle"
                anchors.verticalCenter: parent.verticalCenter
                iconName: card.rx.enabled ? "download" : "file_download_off"
                iconColor: card.rx.enabled ? card.accentColor : card.mutedColor
                tooltipText: card.rx.enabled ? I18n.trFor("localSendDrop", "Turn receiving off") : I18n.trFor("localSendDrop", "Turn receiving on")
                onClicked: backend.setReceive(!card.rx.enabled)
            }
            DButton {
                visible: card.view === "idle" || card.view === "sent"
                variant: "filled"
                iconName: "upload_file"
                text: I18n.trFor("localSendDrop", "Send files")
                onClicked: picker.open()
            }
        }
    }

    // drop files on the card
    DropArea {
        anchors.fill: parent
        onEntered: drag => {
            if (drag.hasUrls)
                drag.accept(Qt.CopyAction);
        }
        onDropped: drop => {
            const paths = (drop.urls || []).map(u => Utils.urlToPath(u)).filter(p => p.length > 0);
            if (paths.length === 0)
                return;
            drop.accept(Qt.CopyAction);
            card.openTab(paths);
        }
    }
}
