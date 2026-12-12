pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./components"
import "./components/utils.js" as Utils

// Overview card: the same two panels as the LocalSend tab (send, receive), side by
// side when the card is wide, stacked and scrollable when it is narrow. The Island's
// dashboard shows plugin cards but no plugin tabs, so this is LocalSend there.
DashCardComponent {
    id: card

    title: ""
    clickable: false

    readonly property bool wide: width >= 560
    readonly property bool requestPending: !!backend.incoming && backend.incoming.state === "pending"

    // look for devices whenever the card is on screen
    onLiveChanged: if (live && backend.linkUp) backend.discover()

    BackendClient {
        id: backend
        onLinkUpChanged: if (linkUp && card.live) discover()
    }

    SendController {
        id: controller
        backend: backend
        popoutService: card.popoutService
    }

    DFlickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentHeight: grid.implicitHeight
        boundsBehavior: Flickable.StopAtBounds

        Grid {
            id: grid
            width: flick.width
            columns: card.wide ? 2 : 1
            columnSpacing: Theme.spacingL
            rowSpacing: Theme.spacingL
            readonly property real colWidth: card.wide ? (width - columnSpacing) / 2 : width

            SendPanel {
                id: sendPanel
                width: grid.colWidth
                controller: controller
                backend: backend
            }

            ReceivePanel {
                id: receivePanel
                width: grid.colWidth
                backend: backend
                compact: !card.wide
            }
        }
    }

    // a new incoming request on a narrow card: bring the receive panel into view
    onRequestPendingChanged: {
        if (requestPending && !wide)
            flick.contentY = Math.max(0, Math.min(receivePanel.y, flick.contentHeight - flick.height));
    }

    // drop files on the card
    DropArea {
        anchors.fill: parent
        onEntered: drag => {
            if (drag.hasUrls)
                drag.accept(Qt.CopyAction);
        }
        onDropped: drop => {
            const paths = (drop.urls || []).map(u => Utils.urlToPath(u)).filter(p => p.length > 0);
            if (paths.length === 0)
                return;
            drop.accept(Qt.CopyAction);
            controller.setPaths(paths);
            flick.contentY = 0;
        }
    }
}
