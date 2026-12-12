import QtQuick
import qs.Common

// Blocks activation when the backend service is not installed.
QtObject {
    function check(done) {
        Proc.runCommand("localSendDrop.startupCheck",
            ["sh", "-c", "command -v python3 >/dev/null && systemctl --user cat localsend-dropd.service >/dev/null 2>&1"],
            (stdout, exitCode) => {
                if (exitCode === 0) {
                    done(null);
                    return;
                }
                done({
                    "title": I18n.trFor("localSendDrop", "LocalSendDrop service is not installed"),
                    "details": I18n.trFor("localSendDrop", "Clone the localsend-drop repository (see the plugin's README) and run:\n\n./bootstrap.sh install")
                });
            });
    }
}
