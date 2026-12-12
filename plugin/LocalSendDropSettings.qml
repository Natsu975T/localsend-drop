pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Modules.Plugins
import qs.DCommon.Widgets
import qs.Modals.FileBrowser
import "./components"
import "./components/utils.js" as Utils

// Settings → Plugins → LocalSend Drop.
// Service options (name, folder, notifications, network) are sent to localsend-dropd,
// which validates them, applies them at once and keeps them in its own settings file;
// config.toml is never rewritten. Island options are ordinary plugin settings.
PluginSettings {
    id: root

    pluginId: "localSendDrop"

    function tr(s) { return I18n.trFor("localSendDrop", s); }

    readonly property bool online: backend.linkUp
    readonly property var opts: (backend.settings && backend.settings.values) || ({})
    readonly property var custom: (backend.settings && backend.settings.custom) || []
    property var errors: ({})

    // service messages are English; translate the fixed part ("Message: detail")
    function trError(msg) {
        const m = String(msg);
        const i = m.indexOf(": ");
        return i > 0 ? root.tr(m.slice(0, i)) + ": " + m.slice(i + 2) : root.tr(m);
    }

    function isCustom(key) { return root.custom.indexOf(key) >= 0; }

    // value null removes the override (back to config.toml or the default)
    function apply(key, value) {
        const patch = {};
        patch[key] = value;
        backend.setSettings(patch, reply => {
            const e = Object.assign({}, root.errors);
            if (reply.ok)
                delete e[key];
            else
                e[key] = root.trError((reply.fields && reply.fields[key]) || reply.message || "Not saved");
            root.errors = e;
        });
    }

    // text fields are not bound, so typing is not overwritten; refresh them from the service
    function syncFields() {
        const v = (backend.settings && backend.settings.values) || {};
        if (!nameField.editing)
            nameField.text = v.alias || "";
        if (!dirField.editing)
            dirField.text = v.receive_dir || "";
    }

    function hosts() { return Array.isArray(root.opts.static_hosts) ? root.opts.static_hosts : []; }

    function addHost() {
        const h = hostField.text.trim();
        if (!h)
            return;
        const list = root.hosts().slice();
        if (list.indexOf(h) < 0)
            list.push(h);
        root.apply("static_hosts", list);
        hostField.text = "";
    }

    // ---- building blocks

    component SectionTitle: StyledText {
        width: parent ? parent.width : 0
        topPadding: Theme.spacingL
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Theme.fontWeightMedium
        color: Theme.primary
    }

    component Texts: Column {
        id: texts
        property string label
        property string description
        property string error
        spacing: Theme.spacingXS

        StyledText {
            width: parent.width
            text: texts.label
            font.pixelSize: Theme.fontSizeLarge
            font.weight: Theme.fontWeightMedium
            color: Theme.surfaceText
            wrapMode: Text.WordWrap
        }
        StyledText {
            width: parent.width
            visible: text !== ""
            text: texts.description
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
        }
        StyledText {
            width: parent.width
            visible: text !== ""
            text: texts.error
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.error
            wrapMode: Text.WordWrap
        }
    }

    // label and description on the left, a control on the right
    component SettingRow: Item {
        id: row
        property alias label: rowTexts.label
        property alias description: rowTexts.description
        property alias error: rowTexts.error
        default property alias control: slot.data

        width: parent ? parent.width : 0
        height: Math.max(rowTexts.implicitHeight, slot.implicitHeight)

        Texts {
            id: rowTexts
            anchors.left: parent.left
            anchors.right: slot.left
            anchors.rightMargin: Theme.spacingM
            anchors.verticalCenter: parent.verticalCenter
        }
        Row {
            id: slot
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingS
        }
    }

    // label and description above full-width content
    component FieldBlock: Column {
        id: block
        property alias label: blockTexts.label
        property alias description: blockTexts.description
        property alias error: blockTexts.error
        default property alias content: slot.data

        width: parent ? parent.width : 0
        spacing: Theme.spacingS

        Texts {
            id: blockTexts
            width: parent.width
        }
        Column {
            id: slot
            width: parent.width
            spacing: Theme.spacingS
        }
    }

    component ResetButton: DIconButton {
        iconName: "restart_alt"
        tooltipText: root.tr("Back to default")
    }

    // ---- connection to the service

    BackendClient {
        id: backend
        visible: false
        onSettingsChanged: root.syncFields()
    }

    Component.onCompleted: syncFields()

    StyledText {
        width: parent ? parent.width : 0
        text: root.tr("Drop files or folders on the Island to send them; receive from the LocalSend tab or card in the dashboard. Service options are applied at once and take precedence over ~/.config/localsend-drop/config.toml, which is never modified.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    // ---- Service

    SectionTitle { text: root.tr("Service") }

    SettingRow {
        label: "localsend-dropd"
        description: root.online
            ? root.tr("Running, version %1").arg(backend.backendVersion)
            : root.tr("Not running. Restart it, or run ./bootstrap.sh install from the repository.")
        error: root.online && !backend.compatible ? root.tr("This service version does not match the plugin: update both with ./bootstrap.sh update.") : ""

        DButton {
            variant: "tonal"
            iconName: "restart_alt"
            text: root.tr("Restart")
            onClicked: Quickshell.execDetached(["systemctl", "--user", "restart", "localsend-dropd.service"])
        }
    }

    // ---- Device

    SectionTitle { text: root.tr("Device") }

    FieldBlock {
        label: root.tr("Device name")
        description: root.tr("How this computer appears on other devices.")
        error: root.errors.alias || ""

        Row {
            width: parent.width
            spacing: Theme.spacingS

            DTextField {
                id: nameField
                property bool editing: false
                width: parent.width - (nameReset.visible ? nameReset.width + parent.spacing : 0)
                enabled: root.online
                placeholderText: root.tr("Device name")
                maximumLength: 64
                onTextEdited: editing = true
                onEditingFinished: {
                    if (!editing)
                        return;
                    editing = false;
                    if (text.trim() !== (root.opts.alias || ""))
                        root.apply("alias", text);
                }
            }
            ResetButton {
                id: nameReset
                anchors.verticalCenter: nameField.verticalCenter
                visible: root.isCustom("alias")
                enabled: root.online
                onClicked: root.apply("alias", null)
            }
        }
    }

    // ---- Receiving

    SectionTitle { text: root.tr("Receiving") }

    SettingRow {
        label: root.tr("Receive files")
        description: root.tr("Nearby devices can send you files. Every request asks for your confirmation.")
        error: backend.receive && backend.receive.error ? String(backend.receive.error) : ""

        DToggle {
            enabled: root.online
            checked: !!(backend.receive && backend.receive.enabled)
            onToggled: on => backend.setReceive(on)
        }
    }

    FieldBlock {
        label: root.tr("Save to")
        description: root.tr("Folder for received files. It is created if missing.")
        error: root.errors.receive_dir || ""

        Row {
            width: parent.width
            spacing: Theme.spacingS

            DTextField {
                id: dirField
                property bool editing: false
                width: parent.width - chooseDir.width - parent.spacing - (dirReset.visible ? dirReset.width + parent.spacing : 0)
                enabled: root.online
                placeholderText: "~/Downloads"
                onTextEdited: editing = true
                onEditingFinished: {
                    if (!editing)
                        return;
                    editing = false;
                    if (text.trim() !== (root.opts.receive_dir || ""))
                        root.apply("receive_dir", text.trim());
                }
            }
            DButton {
                id: chooseDir
                anchors.verticalCenter: dirField.verticalCenter
                variant: "tonal"
                iconName: "folder_open"
                text: root.tr("Choose")
                enabled: root.online
                onClicked: folderPicker.open()
            }
            ResetButton {
                id: dirReset
                anchors.verticalCenter: dirField.verticalCenter
                visible: root.isCustom("receive_dir")
                enabled: root.online
                onClicked: root.apply("receive_dir", null)
            }
        }
    }

    FileBrowserModal {
        id: folderPicker
        browserTitle: root.tr("Folder for received files")
        folderMode: true
        startPath: root.opts.receive_dir || Quickshell.env("HOME")
        onAccepted: paths => {
            const list = (paths || []).map(p => String(p).startsWith("/") ? String(p) : Utils.urlToPath(p)).filter(p => p.length > 0);
            if (list.length > 0)
                root.apply("receive_dir", list[0]);
        }
    }

    SettingRow {
        label: root.tr("Notify incoming requests")
        description: root.tr("A desktop notification with Accept and Decline, as well as the dashboard.")
        error: root.errors.notify_incoming || ""

        DToggle {
            enabled: root.online
            checked: root.opts.notify_incoming !== false
            onToggled: on => root.apply("notify_incoming", on)
        }
    }

    DDropdown {
        width: parent ? parent.width : 0
        enabled: root.online
        text: root.tr("Time to answer")
        description: root.errors.accept_timeout || root.tr("A request you have not answered by then is declined.")
        options: [root.tr("30 seconds"), root.tr("1 minute"), root.tr("2 minutes"), root.tr("5 minutes")]
        optionValues: ["30", "60", "120", "300"]
        currentValue: String(Math.round(Number(root.opts.accept_timeout) || 120))
        onValueChanged: value => {
            if (Number(value) !== Number(root.opts.accept_timeout))
                root.apply("accept_timeout", Number(value));
        }
    }

    // ---- Network

    SectionTitle { text: root.tr("Network") }

    SettingRow {
        label: root.tr("Scan the local network")
        description: root.tr("Also ask every address on your networks, for networks that block multicast.")
        error: root.errors.http_scan || ""

        DToggle {
            enabled: root.online
            checked: !!root.opts.http_scan
            onToggled: on => root.apply("http_scan", on)
        }
    }

    FieldBlock {
        label: root.tr("Extra addresses")
        description: root.tr("Devices to look for at every search, by IPv4 address or host name.")
        error: root.errors.static_hosts || ""

        Repeater {
            model: root.hosts()

            delegate: Rectangle {
                id: hostRow
                required property string modelData
                required property int index
                width: parent ? parent.width : 0
                height: Theme.spacingL * 2 + Theme.spacingXS
                radius: Theme.cornerRadius
                color: Theme.withAlpha(Theme.surfaceText, 0.05)

                StyledText {
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spacingM
                    anchors.verticalCenter: parent.verticalCenter
                    text: hostRow.modelData
                    color: Theme.surfaceText
                }
                DIconButton {
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spacingXS
                    anchors.verticalCenter: parent.verticalCenter
                    iconName: "delete"
                    tooltipText: root.tr("Remove")
                    enabled: root.online
                    onClicked: {
                        const list = root.hosts().slice();
                        list.splice(hostRow.index, 1);
                        root.apply("static_hosts", list);
                    }
                }
            }
        }

        Row {
            width: parent.width
            spacing: Theme.spacingS

            DTextField {
                id: hostField
                width: parent.width - addHostButton.width - parent.spacing
                enabled: root.online
                placeholderText: "192.168.1.20"
                onAccepted: root.addHost()
            }
            DButton {
                id: addHostButton
                anchors.verticalCenter: hostField.verticalCenter
                variant: "tonal"
                iconName: "add"
                text: root.tr("Add")
                enabled: root.online && hostField.text.trim() !== ""
                onClicked: root.addHost()
            }
        }
    }

    // ---- Island

    SectionTitle { text: root.tr("Island") }

    ToggleSetting {
        settingKey: "dropZoneEnabled"
        label: root.tr("Drop zone")
        description: root.tr("Drag files onto the Island to send them.")
        defaultValue: true
    }

    SliderSetting {
        settingKey: "dropZoneWidth"
        label: root.tr("Drop zone width")
        description: root.tr("Width of the area on the Island that accepts files.")
        minimum: 240
        maximum: 800
        defaultValue: 420
        unit: "px"
    }
}
