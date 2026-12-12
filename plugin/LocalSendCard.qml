pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./components"
import "./components/utils.js" as Utils

// Overview card: receive switch, incoming requests, transfer progress.
// Click opens the LocalSend tab; files dropped on the card go there too.
DashCardComponent {
    id: card

    title: "LocalSend"
    clickable: true

    readonly property var t: backend.transfer
    readonly property bool sending: Utils.isRunning(t)

    BackendClient {
        id: backend
    }

    Column {
        width: parent.width
        spacing: Theme.spacingS

        ReceivePanel {
            width: parent.width
            backend: backend
            compact: true
        }

        // outgoing transfer
        Column {
            visible: !!card.t
            width: parent.width
            spacing: Theme.spacingXS

            StyledText {
                width: parent.width
                text: !card.t ? "" : card.t.state === "sending" ? I18n.trFor("localSendDrop", "Sending to %1").arg(card.t.device.alias) + " · " + Math.round(100 * card.t.sent / Math.max(1, card.t.total)) + "%"
                      : card.t.state === "done" ? I18n.trFor("localSendDrop", "Sent to %1").arg(card.t.device.alias)
                      : card.t.state === "waiting" ? I18n.trFor("localSendDrop", "Waiting for %1 to accept…").arg(card.t.device.alias)
                      : I18n.trFor("localSendDrop", "Transfer: %1").arg(card.t.state)
                font.pixelSize: Theme.fontSizeSmall
                color: card.contentColor
                elide: Text.ElideRight
            }

            Rectangle {
                visible: card.sending
                width: parent.width
                height: 4
                radius: 2
                color: Theme.withAlpha(card.accentColor, 0.2)
                Rectangle {
                    width: parent.width * (card.t && card.t.total > 0 ? card.t.sent / card.t.total : 0)
                    height: parent.height
                    radius: parent.radius
                    color: card.accentColor
                }
            }
        }

        StyledText {
            visible: !card.t && !backend.incoming
            width: parent.width
            text: I18n.trFor("localSendDrop", "Drag files onto the Island to send them.")
            font.pixelSize: Theme.fontSizeSmall
            color: card.mutedColor
            wrapMode: Text.WordWrap
        }
    }

    DropArea {
        anchors.fill: parent
        onEntered: drag => drag.accept(Qt.CopyAction)
        onDropped: drop => {
            const paths = (drop.urls || []).map(u => Utils.urlToPath(u)).filter(p => p.length > 0);
            if (paths.length === 0)
                return;
            drop.accept(Qt.CopyAction);
            const merged = PluginService.getGlobalVar("localSendDrop", "pendingPaths", []).slice();
            paths.forEach(p => {
                if (merged.indexOf(p) < 0)
                    merged.push(p);
            });
            PluginService.setGlobalVar("localSendDrop", "pendingPaths", merged);
            card.clicked();
        }
    }
}
