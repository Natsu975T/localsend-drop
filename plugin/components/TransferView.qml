pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "utils.js" as Utils

// Progress, cancellation and final result of the current transfer.
Column {
    id: view

    required property var controller
    property var transfer: null

    readonly property var t: transfer
    readonly property bool running: Utils.isRunning(t)
    readonly property bool success: !!t && t.state === "done"
    readonly property bool failed: !!t && !running && !success && t.state !== "cancelled"
    readonly property real progress: t && t.total > 0 ? Math.min(1, t.sent / t.total) : 0

    spacing: Theme.spacingM

    DCard {
        width: parent.width
        height: body.implicitHeight + pad * 2

        Column {
            id: body
            width: parent.width
            spacing: Theme.spacingS

            Row {
                width: parent.width
                spacing: Theme.spacingM

                Item {
                    width: Theme.iconSizeLarge
                    height: Theme.iconSizeLarge

                    DSpinner {
                        anchors.centerIn: parent
                        visible: view.running && view.t.state !== "sending"
                        size: Theme.iconSizeLarge
                    }

                    DIcon {
                        anchors.centerIn: parent
                        visible: !view.running || view.t.state === "sending"
                        name: view.success ? "check_circle" : view.failed ? "error"
                            : view.t && view.t.state === "cancelled" ? "cancel" : "upload"
                        filled: !view.running
                        size: Theme.iconSizeLarge
                        color: view.success ? Theme.success : view.failed ? Theme.error : Theme.primary
                    }
                }

                Column {
                    width: parent.width - Theme.iconSizeLarge - Theme.spacingM
                    anchors.verticalCenter: parent.verticalCenter

                    StyledText {
                        width: parent.width
                        text: view.controller.stateText(view.t)
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightMedium
                        color: Theme.onSurface
                        wrapMode: Text.WordWrap
                    }

                    StyledText {
                        width: parent.width
                        visible: text.length > 0
                        text: {
                            const t = view.t;
                            if (!t)
                                return "";
                            if (t.state === "waiting")
                                return I18n.trFor("localSendDrop", "Confirm on the receiving device");
                            if (view.failed && t.message && t.state === "error")
                                return t.message;
                            if (t.state === "sending" || t.state === "done")
                                return I18n.trFor("localSendDrop", "%1 of %2 files").arg(t.filesDone).arg(t.files);
                            return "";
                        }
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.onSurfaceVariant
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // progress bar
            Rectangle {
                visible: !!view.t && (view.t.state === "sending" || view.success)
                width: parent.width
                height: Theme.spacingXS + Theme.spacingXXS
                radius: height / 2
                color: Theme.withAlpha(Theme.primary, 0.18)

                Rectangle {
                    width: parent.width * view.progress
                    height: parent.height
                    radius: parent.radius
                    color: view.success ? Theme.success : Theme.primary

                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.longDuration
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }

            Item {
                visible: !!view.t && view.t.state === "sending"
                width: parent.width
                height: sizes.implicitHeight

                StyledText {
                    id: sizes
                    anchors.left: parent.left
                    text: view.t ? Utils.formatBytes(view.t.sent) + " / " + Utils.formatBytes(view.t.total) : ""
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.onSurfaceVariant
                }

                StyledText {
                    anchors.right: parent.right
                    text: view.t && view.t.speed > 0 ? Utils.formatBytes(view.t.speed) + "/s" : ""
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.onSurfaceVariant
                }
            }

            StyledText {
                visible: !!view.t && view.t.state === "sending" && !!view.t.current
                width: parent.width
                text: view.t && view.t.current ? view.t.current : ""
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
                elide: Text.ElideMiddle
            }

            StyledText {
                visible: !!view.t && view.t.skipped && view.t.skipped.length > 0
                width: parent.width
                wrapMode: Text.WordWrap
                text: view.t && view.t.skipped ? I18n.trFor("localSendDrop", "Not accepted by the receiver: %1").arg(view.t.skipped.join(", ")) : ""
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.warning
            }
        }
    }

    Row {
        anchors.right: parent.right
        spacing: Theme.spacingS

        DButton {
            visible: view.running
            variant: "tonal"
            danger: true
            iconName: "close"
            enabled: !!view.t && view.t.state !== "cancelling"
            text: I18n.trFor("localSendDrop", "Cancel transfer")
            onClicked: view.controller.backend_cancel()
        }

        DButton {
            visible: !!view.t && view.t.state === "pin_required"
            variant: "tonal"
            iconName: "pin"
            text: I18n.trFor("localSendDrop", "Enter PIN")
            onClicked: view.controller.backToConfirm(true)
        }

        DButton {
            visible: view.failed && view.t.state !== "pin_required" && view.controller.pendingPaths.length > 0
            variant: "outlined"
            iconName: "refresh"
            text: I18n.trFor("localSendDrop", "Retry")
            onClicked: view.controller.backToConfirm(false)
        }

        DButton {
            visible: !view.running
            variant: "filled"
            text: I18n.trFor("localSendDrop", "Close")
            onClicked: view.controller.finishAndClose()
        }
    }
}
