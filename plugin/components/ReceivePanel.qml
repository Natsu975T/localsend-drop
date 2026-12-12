pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import "utils.js" as Utils

// Receiving: on/off, incoming request (accept / decline), progress, history.
Column {
    id: panel

    required property var backend
    property bool compact: false

    readonly property var rx: backend.receive || ({})
    readonly property var inc: backend.incoming
    readonly property bool pending: !!inc && inc.state === "pending"
    readonly property bool receiving: !!inc && inc.state === "receiving"
    readonly property bool finished: !!inc && !pending && !receiving
    readonly property real progress: inc && inc.total > 0 ? Math.min(1, inc.received / inc.total) : 0

    function statusText() {
        if (!backend.linkUp)
            return I18n.trFor("localSendDrop", "LocalSendDrop service is not running");
        if (!rx.enabled)
            return I18n.trFor("localSendDrop", "Receiving is off");
        if (rx.error === "app_running")
            return I18n.trFor("localSendDrop", "The LocalSend app is open: it receives instead");
        if (rx.error === "port_busy")
            return I18n.trFor("localSendDrop", "Port %1 is used by another program").arg(rx.port);
        if (rx.error)
            return rx.error;
        return I18n.trFor("localSendDrop", "Visible as %1").arg(backend.alias);
    }

    function resultText() {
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
            return inc.message === "Cancelled by the sender" ? I18n.trFor("localSendDrop", "Cancelled by the sender") : I18n.trFor("localSendDrop", "Transfer cancelled");
        default:
            return inc.message || I18n.trFor("localSendDrop", "Transfer failed");
        }
    }

    spacing: Theme.spacingS

    Item {
        width: parent.width
        height: Math.max(toggle.implicitHeight, title.implicitHeight)

        Column {
            id: title
            anchors.left: parent.left
            anchors.right: toggle.left
            anchors.verticalCenter: parent.verticalCenter

            StyledText {
                text: I18n.trFor("localSendDrop", "Receive")
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightMedium
                color: Theme.surfaceText
            }

            StyledText {
                width: parent.width
                text: panel.statusText()
                font.pixelSize: Theme.fontSizeSmall
                color: panel.rx.error && panel.rx.enabled ? Theme.warning : Theme.surfaceVariantText
                elide: Text.ElideRight
            }
        }

        DToggle {
            id: toggle
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            hideText: true
            checked: !!panel.rx.enabled
            enabled: panel.backend.linkUp
            onToggled: checked => panel.backend.setReceive(checked)
        }
    }

    // incoming request / progress / result
    DCard {
        visible: !!panel.inc
        width: parent.width
        height: incCol.implicitHeight + pad * 2
        tone: panel.pending ? "primary" : ""

        Column {
            id: incCol
            width: parent.width
            spacing: Theme.spacingS

            Row {
                width: parent.width
                spacing: Theme.spacingS

                DIcon {
                    name: panel.pending ? "move_to_inbox" : panel.receiving ? "download" : panel.inc && panel.inc.state === "done" ? "check_circle" : "info"
                    size: Theme.iconSize
                    color: Theme.primary
                    anchors.verticalCenter: parent.verticalCenter
                }

                StyledText {
                    width: parent.width - Theme.iconSize - Theme.spacingS
                    anchors.verticalCenter: parent.verticalCenter
                    text: !panel.inc ? "" : panel.pending ? I18n.trFor("localSendDrop", "%1 wants to send you").arg(panel.inc.sender.alias)
                          : panel.receiving ? I18n.trFor("localSendDrop", "Receiving from %1").arg(panel.inc.sender.alias) : panel.resultText()
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Theme.fontWeightMedium
                    color: Theme.onSurface
                    wrapMode: Text.WordWrap
                }
            }

            StyledText {
                visible: !!panel.inc
                width: parent.width
                text: !panel.inc ? "" : I18n.trFor("localSendDrop", "%1 files, %2").arg(panel.inc.files).arg(Utils.formatBytes(panel.inc.total))
                      + (panel.compact ? "" : "\n" + panel.inc.names.slice(0, 4).join("\n") + (panel.inc.names.length > 4 ? "\n…" : ""))
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
                wrapMode: Text.WordWrap
                maximumLineCount: panel.compact ? 1 : 6
                elide: Text.ElideRight
            }

            Rectangle {
                visible: panel.receiving || (!!panel.inc && panel.inc.state === "done")
                width: parent.width
                height: Theme.spacingXS + Theme.spacingXXS
                radius: height / 2
                color: Theme.withAlpha(Theme.primary, 0.18)

                Rectangle {
                    width: parent.width * panel.progress
                    height: parent.height
                    radius: parent.radius
                    color: Theme.primary
                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.longDuration
                        }
                    }
                }
            }

            StyledText {
                visible: panel.receiving
                width: parent.width
                text: panel.inc ? Utils.formatBytes(panel.inc.received) + " / " + Utils.formatBytes(panel.inc.total)
                      + (panel.inc.speed > 0 ? " · " + Utils.formatBytes(panel.inc.speed) + "/s" : "") : ""
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
            }

            Row {
                anchors.right: parent.right
                spacing: Theme.spacingS

                DButton {
                    visible: panel.pending
                    variant: "outlined"
                    text: I18n.trFor("localSendDrop", "Decline")
                    onClicked: panel.backend.decline(panel.inc.id)
                }
                DButton {
                    visible: panel.pending
                    variant: "filled"
                    iconName: "check"
                    text: I18n.trFor("localSendDrop", "Accept")
                    onClicked: panel.backend.accept(panel.inc.id)
                }
                DButton {
                    visible: panel.receiving
                    variant: "tonal"
                    danger: true
                    iconName: "close"
                    text: I18n.trFor("localSendDrop", "Cancel")
                    onClicked: panel.backend.receiveCancel()
                }
                DButton {
                    visible: panel.finished && panel.inc.state === "done"
                    variant: "tonal"
                    iconName: "folder_open"
                    text: I18n.trFor("localSendDrop", "Open folder")
                    onClicked: Quickshell.execDetached(["xdg-open", panel.inc.dir])
                }
                DButton {
                    visible: panel.finished
                    variant: "outlined"
                    text: I18n.trFor("localSendDrop", "Close")
                    onClicked: panel.backend.receiveClear()
                }
            }
        }
    }

    // recent
    Repeater {
        model: panel.compact ? [] : panel.backend.history.slice(0, 5)

        delegate: DListItem {
            id: hrow
            required property var modelData
            width: panel.width
            height: Theme.listItemHeight
            onClicked: Quickshell.execDetached(["xdg-open", hrow.modelData.dir])

            DIcon {
                id: hicon
                anchors.left: parent.left
                anchors.leftMargin: Theme.spacingM
                anchors.verticalCenter: parent.verticalCenter
                name: "download_done"
                size: Theme.iconSize
                color: hrow.contentColor
            }

            Column {
                anchors.left: hicon.right
                anchors.leftMargin: Theme.spacingM
                anchors.right: parent.right
                anchors.rightMargin: Theme.spacingM
                anchors.verticalCenter: parent.verticalCenter

                StyledText {
                    width: parent.width
                    text: hrow.modelData.names.join(", ")
                    font.pixelSize: Theme.fontSizeMedium
                    color: hrow.contentColor
                    elide: Text.ElideRight
                }
                StyledText {
                    width: parent.width
                    text: I18n.trFor("localSendDrop", "From %1").arg(hrow.modelData.sender) + " · " + Utils.formatBytes(hrow.modelData.size)
                    font.pixelSize: Theme.fontSizeSmall
                    color: hrow.supportingContentColor
                    elide: Text.ElideRight
                }
            }
        }
    }
}
