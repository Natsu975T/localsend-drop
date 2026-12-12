pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Modals.FileBrowser
import qs.DCommon.Widgets
import "utils.js" as Utils

// Popout body. Views: backend offline → transfer → confirm → compose → idle.
Column {
    id: panel

    required property var controller
    required property var backend

    readonly property var c: controller
    readonly property var summary: c.summary
    readonly property string view: {
        if (!backend.linkUp)
            return "offline";
        if (!backend.compatible)
            return "incompatible";
        if (backend.transfer)
            return "transfer";
        if (c.pendingPaths.length > 0)
            return c.confirming ? "confirm" : "compose";
        return "idle";
    }

    spacing: Theme.spacingM

    // ---------------------------------------------------------------- header
    Item {
        width: parent.width
        height: Theme.spacingXL + Theme.spacingL

        DIcon {
            id: headerIcon
            anchors.left: parent.left
            anchors.leftMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            name: "send"
            size: Theme.iconSize
            color: Theme.primary
        }

        StyledText {
            anchors.left: headerIcon.right
            anchors.leftMargin: Theme.spacingS
            anchors.right: refresh.left
            anchors.verticalCenter: parent.verticalCenter
            text: "LocalSend"
            font.pixelSize: Theme.fontSizeXLarge
            color: Theme.surfaceText
            elide: Text.ElideRight
        }

        DRefreshButton {
            id: refresh
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: panel.view === "compose" || panel.view === "idle"
            busy: panel.backend.discovering
            buttonSize: Theme.iconButtonSize
            tooltipText: I18n.trFor("localSendDrop", "Search for devices")
            onClicked: panel.backend.discover()
        }
    }

    // ---------------------------------------------------------------- offline
    MessageCard {
        visible: panel.view === "offline" || panel.view === "incompatible"
        width: parent.width
        iconName: "cloud_off"
        heading: panel.view === "offline" ? I18n.trFor("localSendDrop", "LocalSendDrop service is not running")
                                          : I18n.trFor("localSendDrop", "Service version not supported")
        hint: panel.view === "offline" ? I18n.trFor("localSendDrop", "Start it with: systemctl --user start localsend-dropd")
                                       : I18n.trFor("localSendDrop", "Update the plugin and the service with bootstrap.sh update")
    }

    DButton {
        visible: panel.view === "offline"
        anchors.horizontalCenter: parent.horizontalCenter
        variant: "tonal"
        iconName: "play_arrow"
        text: I18n.trFor("localSendDrop", "Start service")
        onClicked: {
            panel.backend._startRequested = false;
            panel.backend.startBackend();
        }
    }

    // ---------------------------------------------------------------- transfer
    TransferView {
        visible: panel.view === "transfer"
        width: parent.width
        controller: panel.controller
        transfer: panel.backend.transfer
    }

    // ---------------------------------------------------------------- files (compose + confirm)
    SectionLabel {
        visible: panel.view === "compose"
        width: parent.width
        text: {
            const s = panel.summary;
            if (!s)
                return I18n.trFor("localSendDrop", "Files");
            return I18n.trFor("localSendDrop", "Files · %1 files, %2").arg(s.files).arg(Utils.formatBytes(s.size));
        }
    }

    DListView {
        id: fileList
        visible: panel.view === "compose"
        width: parent.width
        height: Math.min(contentHeight, Theme.listItemHeight * 3.5)
        clip: true
        interactive: contentHeight > height
        spacing: Theme.spacingXXS
        model: panel.summary ? panel.summary.items : []
        delegate: FileRow {
            width: fileList.width
            onRemoveRequested: path => panel.controller.removePath(path)
        }
    }

    // ---------------------------------------------------------------- devices
    SectionLabel {
        visible: panel.view === "compose" || panel.view === "idle"
        width: parent.width
        text: panel.view === "compose" ? I18n.trFor("localSendDrop", "Send to") : I18n.trFor("localSendDrop", "Devices nearby")
    }

    MessageCard {
        visible: (panel.view === "compose" || panel.view === "idle") && panel.backend.devices.length === 0
        width: parent.width
        iconName: panel.backend.discovering ? "radar" : "devices_off"
        heading: panel.backend.discovering ? I18n.trFor("localSendDrop", "Searching for devices…")
                                           : I18n.trFor("localSendDrop", "No devices found")
        hint: I18n.trFor("localSendDrop", "Open LocalSend on the other device and connect it to the same network.")
    }

    DListView {
        id: deviceList
        visible: (panel.view === "compose" || panel.view === "idle") && count > 0
        width: parent.width
        height: Math.min(contentHeight, Theme.listItemHeight * 4.5)
        clip: true
        interactive: contentHeight > height
        spacing: Theme.spacingXXS
        model: panel.backend.devices
        delegate: DeviceRow {
            width: deviceList.width
            selectable: panel.view === "compose"
            selected: panel.controller.selectedId === modelData.id
            onPicked: id => panel.controller.selectedId = id
        }
    }

    StyledText {
        visible: panel.view === "idle"
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: I18n.trFor("localSendDrop", "Drag files or folders onto the Island to send them.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }

    DButton {
        visible: panel.view === "idle"
        anchors.horizontalCenter: parent.horizontalCenter
        variant: "tonal"
        iconName: "upload_file"
        text: I18n.trFor("localSendDrop", "Send files")
        onClicked: picker.open()
    }

    FileBrowserModal {
        id: picker
        browserTitle: I18n.trFor("localSendDrop", "Choose files to send")
        multiple: true
        startPath: Quickshell.env("HOME")
        onAccepted: paths => {
            const list = paths.map(p => String(p).startsWith("/") ? String(p) : Utils.urlToPath(p)).filter(p => p.length > 0);
            if (list.length > 0)
                panel.controller.setPaths(list);
        }
    }

    // ---------------------------------------------------------------- confirm
    ConfirmView {
        visible: panel.view === "confirm"
        width: parent.width
        controller: panel.controller
        summary: panel.summary
    }

    // ---------------------------------------------------------------- compose actions
    Row {
        visible: panel.view === "compose"
        anchors.right: parent.right
        spacing: Theme.spacingS

        DButton {
            variant: "outlined"
            text: I18n.trFor("localSendDrop", "Cancel")
            onClicked: {
                panel.controller.resetCompose();
                panel.controller.closePopout();
            }
        }

        DButton {
            variant: "filled"
            iconName: "arrow_forward"
            text: I18n.trFor("localSendDrop", "Next")
            enabled: !!panel.controller.selectedDevice && panel.controller.selectedDevice.online
                     && !!panel.summary && panel.summary.files > 0 && !panel.controller.inspecting
            onClicked: panel.controller.confirming = true
        }
    }

    // ---------------------------------------------------------------- small helpers
    component SectionLabel: StyledText {
        leftPadding: Theme.spacingS
        font.pixelSize: Theme.fontSizeSmall
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceVariantText
        elide: Text.ElideRight
    }

    component MessageCard: DCard {
        id: card

        property string iconName: ""
        property string heading: ""
        property string hint: ""

        height: msgCol.implicitHeight + pad * 2

        Column {
            id: msgCol
            width: parent.width
            spacing: Theme.spacingS

            DIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: card.iconName
                size: Theme.iconSizeLarge
                color: Theme.onSurfaceVariant
            }

            StyledText {
                width: parent.width
                text: card.heading
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightMedium
                color: Theme.onSurface
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }

            StyledText {
                width: parent.width
                text: card.hint
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }
        }
    }
}
