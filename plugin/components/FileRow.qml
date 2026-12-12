import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "utils.js" as Utils

// One dropped item (file or folder) with its size, or the reason it cannot be sent.
DListItem {
    id: row

    required property var modelData
    readonly property bool failed: !!modelData.error

    signal removeRequested(string path)

    height: Theme.listItemHeight
    Accessible.name: modelData.name

    DIcon {
        id: glyph
        anchors.left: parent.left
        anchors.leftMargin: Theme.spacingM
        anchors.verticalCenter: parent.verticalCenter
        name: row.failed ? "error" : (row.modelData.isDir ? "folder" : "description")
        size: Theme.iconSize
        color: row.failed ? Theme.error : row.contentColor
    }

    Column {
        anchors.left: glyph.right
        anchors.leftMargin: Theme.spacingM
        anchors.right: remove.left
        anchors.rightMargin: Theme.spacingS
        anchors.verticalCenter: parent.verticalCenter

        StyledText {
            width: parent.width
            text: row.modelData.name
            font.pixelSize: Theme.fontSizeMedium
            color: row.contentColor
            elide: Text.ElideMiddle
        }

        StyledText {
            width: parent.width
            text: {
                const m = row.modelData;
                if (row.failed)
                    return I18n.trFor("localSendDrop", "Cannot be sent: %1").arg(m.error);
                let s = Utils.formatBytes(m.size);
                if (m.isDir)
                    s = I18n.trFor("localSendDrop", "%1 files").arg(m.files) + " · " + s;
                if (m.warnings > 0)
                    s += " · " + I18n.trFor("localSendDrop", "%1 unreadable, skipped").arg(m.warnings);
                return s;
            }
            font.pixelSize: Theme.fontSizeSmall
            color: row.failed ? Theme.error : row.supportingContentColor
            elide: Text.ElideRight
        }
    }

    DActionButton {
        id: remove
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacingS
        anchors.verticalCenter: parent.verticalCenter
        buttonSize: Theme.iconButtonSize
        iconName: "close"
        iconColor: row.supportingContentColor
        tooltipText: I18n.trFor("localSendDrop", "Remove")
        onClicked: row.removeRequested(row.modelData.path)
    }
}
