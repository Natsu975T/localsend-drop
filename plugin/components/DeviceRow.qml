import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "utils.js" as Utils

// A LocalSend device: name, model / address and availability.
DListItem {
    id: row

    required property var modelData
    property bool selectable: true
    property bool selected: false
    readonly property bool online: modelData.online

    signal picked(string id)

    height: Theme.listItemHeight
    isSelected: selected
    enabled: !selectable || online
    Accessible.name: modelData.alias
    onClicked: if (row.selectable && row.online) row.picked(row.modelData.id)

    DIcon {
        id: glyph
        anchors.left: parent.left
        anchors.leftMargin: Theme.spacingM
        anchors.verticalCenter: parent.verticalCenter
        name: Utils.deviceIcon(row.modelData)
        size: Theme.iconSize
        color: row.online ? row.contentColor : row.supportingContentColor
    }

    Column {
        anchors.left: glyph.right
        anchors.leftMargin: Theme.spacingM
        anchors.right: trailing.left
        anchors.rightMargin: Theme.spacingS
        anchors.verticalCenter: parent.verticalCenter

        StyledText {
            width: parent.width
            text: row.modelData.local ? row.modelData.alias + " " + I18n.trFor("localSendDrop", "(this PC)") : row.modelData.alias
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            color: row.online ? row.contentColor : row.supportingContentColor
            elide: Text.ElideRight
        }

        StyledText {
            width: parent.width
            text: {
                const d = row.modelData;
                const parts = [];
                if (d.deviceModel)
                    parts.push(d.deviceModel);
                parts.push(d.ip);
                parts.push(d.online ? I18n.trFor("localSendDrop", "Available") : I18n.trFor("localSendDrop", "Offline"));
                return parts.join(" · ");
            }
            font.pixelSize: Theme.fontSizeSmall
            color: row.supportingContentColor
            elide: Text.ElideRight
        }
    }

    Item {
        id: trailing
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacingM
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.iconSize
        height: Theme.iconSize

        Rectangle {
            anchors.centerIn: parent
            visible: !row.selected
            width: Theme.spacingS
            height: Theme.spacingS
            radius: width / 2
            color: row.online ? Theme.success : Theme.withAlpha(Theme.onSurfaceVariant, 0.5)
        }

        DIcon {
            anchors.centerIn: parent
            visible: row.selected
            name: "check_circle"
            filled: true
            size: Theme.iconSize
            color: Theme.primary
        }
    }
}
