pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./components/utils.js" as Utils

// Bar widget that receives dropped files and opens the dash on the LocalSend tab.
// - Dux Shell with the declarative pill API (pillDropAction, after 2.1.2): a small
//   LocalSend pill in the bar takes drops and clicks; nothing is overlaid on the bar.
// - Older Dux Shell: no visible pill; a drop target is laid over the centre of the
//   bar window, where the Island sits. It only accepts local files, so other drags
//   go to the widgets underneath, and it can be turned off in the settings.
PluginComponent {
    id: root

    property var popoutService: null
    property bool hovering: false
    readonly property real zoneWidth: pluginData.dropZoneWidth ?? 420
    readonly property bool zoneEnabled: pluginData.dropZoneEnabled ?? true
    // checked once: the property exists only in newer Dux Shell builds
    readonly property bool nativeDrop: "pillDropAction" in root

    function openTab() {
        const ps = root.popoutService || PopoutService;
        ps.openDankDash("plugin_localSendDrop", 0, root.barThickness, 0, "center", root.parentScreen);
    }

    function hasLocalFiles(drag) {
        if (drag.hasUrls)
            return drag.urls.some(u => String(u).startsWith("file:"));
        return drag.hasText && /^(file:\/\/|\/)/.test(drag.text.trim());
    }

    Component.onCompleted: {
        if (!nativeDrop)
            return;
        // set at run time: declaring these would not load on older Dux Shell
        root.pillIcon = "send";
        root.pillClickAction = () => root.openTab();
        root.pillDropAction = drop => {
            drop.accept(Qt.CopyAction);
            root.handleDrop(drop);
        };
    }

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
        // a new drop starts a new send: files left from an earlier, unsent drop are dropped
        PluginService.setGlobalVar("localSendDrop", "pendingPaths", paths);
        console.info("localSendDrop: dropped", paths.length, "item(s)");
        const ps = root.popoutService || PopoutService;
        if (root.nativeDrop)
            root.openTab();
        else
            ps.openDankDash("plugin_localSendDrop", zone.x, root.barThickness, zone.width, "center", root.parentScreen);
    }

    Item {
        id: zone

        parent: root.Window.window ? root.Window.window.contentItem : root
        visible: !root.nativeDrop && !root.isVertical && root.zoneEnabled
        x: Math.round((parent.width - width) / 2)
        y: 0
        z: 1000
        width: Math.min(root.zoneWidth, parent.width / 2)
        height: root.barThickness

        Rectangle {
            id: highlight
            anchors.fill: parent
            anchors.margins: Theme.spacingXS
            radius: height / 2
            // same surface as Dux Shell popups (colours from the wallpaper, user transparency),
            // kept mostly opaque so the Island underneath does not show through the label
            readonly property color surface: Theme.connectedSurfaceColor
            color: Qt.rgba(surface.r, surface.g, surface.b, Math.max(surface.a, 0.92))
            border.color: Theme.primary

            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Theme.withAlpha(Theme.primary, 0.16)
            }
            border.width: Theme.outlineWidthFocused
            opacity: root.hovering ? 1 : 0
            visible: opacity > 0

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.shortDuration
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
                // anything that is not a local file is left to the widgets underneath
                root.hovering = root.hasLocalFiles(drag);
                if (root.hovering)
                    drag.accept(Qt.CopyAction);
                else
                    drag.accepted = false;
            }
            onExited: root.hovering = false
            onDropped: drop => {
                root.hovering = false;
                drop.accept(Qt.CopyAction);
                root.handleDrop(drop);
            }
        }
    }

    // Older Dux Shell: no visible bar element. Newer: null, so the default pill
    // (pillIcon) is drawn.
    Component {
        id: noPill
        Item {
            implicitWidth: 0
            implicitHeight: 0
        }
    }
    horizontalBarPill: nativeDrop ? null : noPill
    verticalBarPill: nativeDrop ? null : noPill
}
