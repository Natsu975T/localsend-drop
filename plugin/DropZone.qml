pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./components/utils.js" as Utils

// Invisible bar widget: it adds a drop target over the centre of its bar window,
// where the Island sits. A DropArea only reacts to drag and drop, so clicks and
// hover still reach the Island. Dropping opens the dash on the LocalSend tab.
PluginComponent {
    id: root

    property var popoutService: null
    property bool hovering: false
    readonly property real zoneWidth: pluginData.dropZoneWidth ?? 420

    function handleDrop(drop) {
        let paths = [];
        if (drop.hasUrls)
            paths = drop.urls.map(u => Utils.urlToPath(u)).filter(p => p.length > 0);
        else if (drop.hasText)
            paths = drop.text.split(/\r?\n/).map(l => Utils.urlToPath(l.trim())).filter(p => p.length > 0);
        if (paths.length === 0) {
            ToastService.showError(I18n.trFor("localSendDrop", "Only local files and folders can be sent"));
            return;
        }
        const current = PluginService.getGlobalVar("localSendDrop", "pendingPaths", []);
        const merged = current.slice();
        paths.forEach(p => {
            if (merged.indexOf(p) < 0)
                merged.push(p);
        });
        PluginService.setGlobalVar("localSendDrop", "pendingPaths", merged);
        if (root.popoutService)
            root.popoutService.openDankDash("plugin_localSendDrop", zone.x, root.barThickness, zone.width, "center", root.parentScreen);
        else
            ToastService.showError(I18n.trFor("localSendDrop", "Cannot open the dashboard"));
    }

    Item {
        id: zone

        parent: root.Window.window ? root.Window.window.contentItem : root
        visible: !root.isVertical
        x: Math.round((parent.width - width) / 2)
        y: 0
        z: 1000
        width: Math.min(root.zoneWidth, parent.width / 2)
        height: root.barThickness

        Rectangle {
            id: highlight
            anchors.fill: parent
            anchors.margins: 3
            radius: height / 2
            color: Theme.withAlpha(Theme.primary, 0.22)
            border.color: Theme.primary
            border.width: 2
            opacity: root.hovering ? 1 : 0
            visible: opacity > 0

            Behavior on opacity {
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.OutCubic
                }
            }

            Row {
                anchors.centerIn: parent
                spacing: Theme.spacingS

                DIcon {
                    name: "send"
                    size: Theme.iconSize
                    color: Theme.primary
                    anchors.verticalCenter: parent.verticalCenter
                }

                StyledText {
                    text: I18n.trFor("localSendDrop", "Drop to send with LocalSend")
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Theme.fontWeightMedium
                    color: Theme.primary
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }

        DropArea {
            anchors.fill: parent
            onEntered: drag => {
                root.hovering = drag.hasUrls || drag.hasText;
                if (root.hovering)
                    drag.accept(Qt.CopyAction);
            }
            onExited: root.hovering = false
            onDropped: drop => {
                root.hovering = false;
                drop.accept(Qt.CopyAction);
                root.handleDrop(drop);
            }
        }
    }

    // No visible bar element.
    horizontalBarPill: Component {
        Item {
            implicitWidth: 0
            implicitHeight: 0
        }
    }
    verticalBarPill: Component {
        Item {
            implicitWidth: 0
            implicitHeight: 0
        }
    }
}
