#!/usr/bin/env bash
# LocalSendDrop — install, update, remove and check the plugin and its backend.
# No root needed. Safe to run again: it only touches its own files, plus one
# entry in the DMS bar layout when you run "add-to-bar".
#
#   ./bootstrap.sh install        backend + service + plugin (enables the plugin)
#   ./bootstrap.sh update         same as install, keeps your config
#   ./bootstrap.sh add-to-bar     put the icon in the centre of the top bar
#   ./bootstrap.sh remove-from-bar
#   ./bootstrap.sh uninstall      remove everything except your config and identity
#   ./bootstrap.sh status         versions, service state, checks
#   ./bootstrap.sh test           run the end-to-end tests (needs localsend-cli)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="localSendDrop"
LIB="$HOME/.local/lib/localsend-drop"
BIN="$HOME/.local/bin"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/localsend-drop"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/localsend-drop"
DMS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dms"
PLUGIN_DIR="$DMS_DIR/plugins/$PLUGIN_ID"
MIN_DMS="2.1.0"

say()  { printf '\033[1;34m::\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

check() {
  local ok=0
  command -v python3 >/dev/null || { warn "python3 is missing (pacman -S python)"; ok=1; }
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null \
    || { warn "python3 >= 3.11 is required"; ok=1; }
  command -v openssl >/dev/null || { warn "openssl is missing (pacman -S openssl)"; ok=1; }
  command -v systemctl >/dev/null || { warn "systemd is required"; ok=1; }
  command -v ip >/dev/null || { warn "ip is missing (pacman -S iproute2)"; ok=1; }
  command -v xdg-open >/dev/null || warn "xdg-open is missing (pacman -S xdg-utils): 'Open folder' will not work"
  if command -v dms >/dev/null; then
    local v; v="$(dms version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
    if [ -n "$v" ] && ! version_ge "$v" "$MIN_DMS"; then
      warn "Dux Shell $v is older than $MIN_DMS: the plugin may not load"; ok=1
    fi
  else
    warn "dms not found: the backend will be installed, the plugin needs Dux Shell"
  fi
  command -v localsend >/dev/null || command -v localsend-cli >/dev/null \
    || say "LocalSend is not installed here; not needed for sending, only to receive"
  return $ok
}

install_files() {
  check || die "fix the problems above, then run again"
  say "backend -> $LIB"
  mkdir -p "$LIB" "$BIN" "$UNIT_DIR" "$CONF_DIR"
  install -m 0755 "$REPO/backend/localsend_dropd.py" "$LIB/localsend_dropd.py"
  install -m 0755 "$REPO/backend/lsdrop" "$LIB/lsdrop"
  install -m 0644 "$REPO/backend/config.example.toml" "$LIB/config.example.toml"
  install -m 0644 "$REPO/README.md" "$LIB/README.md"
  install -m 0644 "$REPO/IPC.md" "$LIB/IPC.md"
  ln -sfn "$LIB/lsdrop" "$BIN/lsdrop"
  if [ ! -e "$CONF_DIR/config.toml" ]; then
    cp "$REPO/backend/config.example.toml" "$CONF_DIR/config.toml"
    say "created $CONF_DIR/config.toml (all options commented out)"
  fi

  say "service -> $UNIT_DIR/localsend-dropd.service"
  install -m 0644 "$REPO/systemd/localsend-dropd.service" "$UNIT_DIR/localsend-dropd.service"
  systemctl --user daemon-reload
  systemctl --user enable localsend-dropd.service >/dev/null
  systemctl --user restart localsend-dropd.service

  if [ -d "$DMS_DIR" ]; then
    say "plugin -> $PLUGIN_DIR"
    local before after
    before="$( [ -d "$PLUGIN_DIR" ] && cd "$PLUGIN_DIR" && find . -type f | sort || true)"
    rm -rf "$PLUGIN_DIR.new"
    cp -r "$REPO/plugin" "$PLUGIN_DIR.new"
    rm -rf "$PLUGIN_DIR"
    mv "$PLUGIN_DIR.new" "$PLUGIN_DIR"
    after="$(cd "$PLUGIN_DIR" && find . -type f | sort)"
    if command -v dms >/dev/null && dms ipc call plugins list >/dev/null 2>&1; then
      dms ipc call plugin-scan scan >/dev/null 2>&1 || true
      # the scan is asynchronous: wait until DMS knows the plugin
      for _ in $(seq 20); do
        dms ipc call plugins status "$PLUGIN_ID" 2>/dev/null | grep -q PLUGIN_NOT_FOUND || break
        sleep 0.5
      done
      if dms ipc call plugins status "$PLUGIN_ID" 2>/dev/null | grep -q loaded; then
        dms ipc call plugins reload "$PLUGIN_ID" >/dev/null || true
      else
        dms ipc call plugins enable "$PLUGIN_ID" >/dev/null || true
      fi
      if [ -n "$before" ] && [ "$before" != "$after" ]; then
        warn "the plugin gained or lost files: Dux Shell needs 'dms restart' to pick them up"
      fi
    fi
  fi
  sleep 1
  systemctl --user is-active --quiet localsend-dropd.service && say "service running" \
    || warn "service did not start: journalctl --user -u localsend-dropd"
}

bar_edit() { # bar_edit add|remove
  local settings="$DMS_DIR/settings.json"
  [ -f "$settings" ] || die "$settings not found"
  local backup; backup="$settings.bak-localsenddrop-$(date +%Y%m%d-%H%M%S)"
  python3 -I - "$settings" "$backup" "$1" "$PLUGIN_ID" <<'EOF'
import json, shutil, sys
path, backup, action, pid = sys.argv[1:]
with open(path) as f:
    data = json.load(f)
bars = data.get("barConfigs") or []
if not bars:
    sys.exit("no bar configured in settings.json")
SECTIONS = ("leftWidgets", "centerWidgets", "rightWidgets")
def ids_of(b):
    return [w if isinstance(w, str) else w.get("id") for sec in SECTIONS for w in b.get(sec, [])]
bar = next((b for b in bars if b.get("position") == 0 and b.get("enabled", True)), bars[0])
if action == "add":
    if pid in ids_of(bar):
        print("already in the bar"); sys.exit(0)
    # On Dux Shell 2.1.2 the widget has no visible pill and adds a drop zone over the
    # bar centre (the Island); newer builds show a small pill. The right section is
    # always rendered, also in Island mode.
    bar.setdefault("rightWidgets", []).insert(0, {"id": pid, "enabled": True})
else:
    # every section of every bar, wherever it was added (by us or by hand)
    if not any(pid in ids_of(b) for b in bars):
        print("not in the bar"); sys.exit(0)
    for b in bars:
        for sec in ("leftWidgets", "centerWidgets", "rightWidgets"):
            b[sec] = [w for w in b.get(sec, []) if (w if isinstance(w, str) else w.get("id")) != pid]
shutil.copy2(path, backup)
tmp = path + ".tmp-localsenddrop"
with open(tmp, "w") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
import os; os.replace(tmp, path)
print(f"done (backup: {backup})")
EOF
}

case "${1:-}" in
  install|update) install_files
    say "done. Enable the drop zone on the Island: ./bootstrap.sh add-to-bar. Add the card from the dashboard: pencil → Add widget → LocalSend" ;;
  add-to-bar) bar_edit add ;;
  remove-from-bar) bar_edit remove ;;
  uninstall)
    command -v dms >/dev/null && dms ipc call plugins disable "$PLUGIN_ID" >/dev/null 2>&1 || true
    [ -f "$DMS_DIR/settings.json" ] && bar_edit remove || true
    systemctl --user disable --now localsend-dropd.service 2>/dev/null || true
    rm -f "$UNIT_DIR/localsend-dropd.service"; systemctl --user daemon-reload
    rm -rf "$PLUGIN_DIR" "$LIB"; rm -f "$BIN/lsdrop"
    say "removed. Kept: $CONF_DIR (config) and $DATA_DIR (TLS identity); delete them by hand if you want." ;;
  status)
    check && say "requirements ok" || true
    echo "backend:  $( [ -f "$LIB/localsend_dropd.py" ] && python3 -I "$LIB/localsend_dropd.py" --version || echo 'not installed')"
    echo "service:  $(systemctl --user is-active localsend-dropd.service 2>/dev/null || true) / $(systemctl --user is-enabled localsend-dropd.service 2>/dev/null || true)"
    echo "plugin:   $( [ -d "$PLUGIN_DIR" ] && python3 -c "import json;print(json.load(open('$PLUGIN_DIR/plugin.json'))['version'])" || echo 'not installed')  $(dms ipc call plugins status "$PLUGIN_ID" 2>/dev/null || true)"
    echo "processes: $(pgrep -fc 'localsend-drop/localsend_dropd.py' || true)"
    [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/localsend-drop.sock" ] && "$BIN/lsdrop" devices 2>/dev/null || true ;;
  test) exec "$REPO/tests/run_tests.sh" ;;
  *) sed -n '2,13p' "$0"; exit 1 ;;
esac
