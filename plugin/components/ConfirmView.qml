pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "utils.js" as Utils

// Mandatory confirmation step before anything is sent.
Column {
    id: view

    required property var controller
    property var summary: null

    readonly property var device: controller.selectedDevice

    spacing: Theme.spacingM

    DCard {
        width: parent.width
        height: body.implicitHeight + pad * 2

        Column {
            id: body
            width: parent.width
            spacing: Theme.spacingS

            DIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: Utils.deviceIcon(view.device)
                size: Theme.iconSizeLarge
                color: Theme.primary
            }

            StyledText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: view.device ? I18n.trFor("localSendDrop", "Send to %1?").arg(view.device.alias) : ""
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Theme.fontWeightMedium
                color: Theme.onSurface
            }

            StyledText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: {
                    const s = view.summary;
                    if (!s)
                        return "";
                    const names = s.items.filter(i => !i.error).map(i => i.name);
                    const shown = names.slice(0, 3).join(", ") + (names.length > 3 ? " …" : "");
                    return I18n.trFor("localSendDrop", "%1 files, %2").arg(s.files).arg(Utils.formatBytes(s.size)) + "\n" + shown;
                }
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
            }

            StyledText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: !!view.device && !view.device.online
                text: I18n.trFor("localSendDrop", "This device went offline.")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.error
            }
        }
    }

    DTextField {
        id: pinField
        visible: view.controller.needPin
        width: parent.width
        labelText: I18n.trFor("localSendDrop", "PIN")
        placeholderText: I18n.trFor("localSendDrop", "PIN shown on the receiving device")
        echoMode: TextInput.Password
        showPasswordToggle: true
        text: view.controller.pin
        onTextChanged: view.controller.pin = text
    }

    Row {
        anchors.right: parent.right
        spacing: Theme.spacingS

        DButton {
            variant: "outlined"
            iconName: "arrow_back"
            text: I18n.trFor("localSendDrop", "Back")
            onClicked: view.controller.confirming = false
        }

        DButton {
            variant: "filled"
            iconName: "send"
            text: I18n.trFor("localSendDrop", "Send")
            enabled: !!view.device && view.device.online && (!view.controller.needPin || view.controller.pin.length > 0)
            onClicked: view.controller.confirmSend()
        }
    }
}
