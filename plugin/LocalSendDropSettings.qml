import QtQuick
import qs.Common
import qs.Modules.Plugins

PluginSettings {
    pluginId: "localSendDrop"

    StyledText {
        width: parent.width
        text: I18n.trFor("localSendDrop", "Drop files or folders on the Island in the top bar, pick a device and confirm. Receive from the LocalSend tab or card in the dashboard. Network and transfers are handled by the localsend-dropd user service; its options (device name, download folder, extra IP addresses, timeouts) live in ~/.config/localsend-drop/config.toml.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    ToggleSetting {
        settingKey: "notifyOnFinish"
        label: I18n.trFor("localSendDrop", "Notify when a transfer ends")
        description: I18n.trFor("localSendDrop", "Show a toast with the result when the popout is closed")
        defaultValue: true
    }
}
