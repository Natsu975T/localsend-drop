pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./components"

// Dash tab "LocalSend": send on the left, receive on the right.
DashTabComponent {
    id: tab

    implicitHeight: layout.implicitHeight + Theme.spacingL * 2

    BackendClient {
        id: backend
    }

    SendController {
        id: controller
        backend: backend
        popoutService: tab.popoutService
    }

    onLiveChanged: if (live && backend.linkUp) backend.discover()

    Row {
        id: layout
        x: Theme.spacingL
        y: Theme.spacingL
        width: parent.width - Theme.spacingL * 2
        spacing: Theme.spacingXL ?? Theme.spacingL
        readonly property bool wide: width > 640
        readonly property real colWidth: wide ? (width - spacing) / 2 : width

        SendPanel {
            width: layout.colWidth
            controller: controller
            backend: backend
        }

        ReceivePanel {
            visible: layout.wide
            width: layout.colWidth
            backend: backend
        }
    }

    ReceivePanel {
        visible: !layout.wide
        anchors.top: layout.bottom
        anchors.topMargin: Theme.spacingL
        x: Theme.spacingL
        width: parent.width - Theme.spacingL * 2
        backend: backend
    }
}
