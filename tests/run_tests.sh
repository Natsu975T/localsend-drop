#!/usr/bin/env bash
# End-to-end tests of localsend-dropd against the official localsend-cli receiver.
# Uses a private socket, data dir and temp folder; never touches the installed service.
#   tests/run_tests.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d -t lsdrop-test.XXXXXX)"
export LOCALSEND_DROP_SOCKET="$T/d.sock" XDG_DATA_HOME="$T/data"
L() { python3 -I "$ROOT/backend/lsdrop" "$@"; }
PASS=0; FAIL=0
ok()   { echo "PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "FAIL  $1"; FAIL=$((FAIL+1)); }
state() { L status | python3 -c "import json,sys;t=json.load(sys.stdin)['transfer'];print(t['state'] if t else 'none')"; }
wait_state() { # wait_state STATE SECONDS
  for _ in $(seq $(( $2 * 10 ))); do [ "$(state)" = "$1" ] && return 0; sleep 0.1; done; return 1; }
recv() { python3 -I "$ROOT/tests/receiver.py" "$T/recv" --answer "$1" > "$T/recv.log" 2>&1 & RP=$!; sleep 2; }
stop_recv() { kill "$RP" 2>/dev/null; wait "$RP" 2>/dev/null; sleep 0.5; }
trap cleanup EXIT

# Sending tests run on a private port without multicast, so the installed service
# and phones on the network (port 53317) do not talk to the test daemon.
# (The official test receiver still announces itself on the network while it runs.)
export LOCALSEND_PORT=53399
# the installed service, reached through its own socket
REAL() { env -u LOCALSEND_DROP_SOCKET python3 -I "$ROOT/backend/lsdrop" "$@"; }
REAL_RX=""
cleanup() { stop_recv; kill "$DP" 2>/dev/null; wait "$DP" 2>/dev/null; rm -rf "$T"
  [ "$REAL_RX" = on ] && REAL receive on >/dev/null 2>&1; }
export XDG_CONFIG_HOME="$T/cfg"; mkdir -p "$T/cfg/localsend-drop"
conf() { printf 'alias = "LSDropTestDaemon"\nport = %s\nmulticast = false\nreceive_dir = "%s"\nnotify_incoming = false\n' "$1" "$T/inbox" > "$T/cfg/localsend-drop/config.toml"; }
conf 53399

mkdir -p "$T/src/cartella/sub" && cd "$T"
echo ciao > src/a.txt; echo due > src/b.txt; echo x > src/cartella/sub/c.txt
head -c 3000000 /dev/urandom > src/cartella/big.bin
truncate -s 4G src/huge.bin
mkdir -p src/locked && echo s > src/locked/secret && chmod 000 src/locked/secret

recv y
python3 -I "$ROOT/backend/localsend_dropd.py" > "$T/d.log" 2>&1 & DP=$!; sleep 1.5

# 1. duplicate instance refuses to start
python3 -I "$ROOT/backend/localsend_dropd.py" > "$T/dup.log" 2>&1
grep -q "already running" "$T/dup.log" && ok "second instance refused" || bad "second instance refused"

# 2. discovery finds the official receiver
L devices --scan | grep -q "online .*LSDropTestReceiver" && ok "discovery" || bad "discovery"

# 3. inspect reports sizes and unreadable files
L inspect src/a.txt src/cartella src/locked src/missing > inspect.json
python3 - inspect.json <<'EOF' && ok "inspect" || bad "inspect"
import json,sys; r=json.load(open(sys.argv[1])); i={x['name']:x for x in r['items']}
assert i['a.txt']['size']==5 and i['cartella']['files']==2 and i['cartella']['isDir']
assert i['locked']['error'] and i['missing']['error']=='not found'
EOF

# 4. single file
L send LSDropTestReceiver src/a.txt >/dev/null && cmp -s src/a.txt recv/a.txt && ok "single file" || bad "single file"

# 5. multiple files + folder (byte identical)
L send LSDropTestReceiver src/b.txt src/cartella >/dev/null && cmp -s src/b.txt recv/b.txt \
  && cmp -s src/cartella/big.bin "$(find recv -name big.bin | head -1)" && ok "multiple files + folder" || bad "multiple files + folder"

# 6. cancel while sending a large file
( L send LSDropTestReceiver src/huge.bin >/dev/null 2>&1 & ); wait_state sending 15
sleep 0.3; L cancel >/dev/null
wait_state cancelled 10 && ok "cancel during transfer" || bad "cancel during transfer ($(state))"
rm -f recv/huge.bin

# 7. receiver declines
stop_recv; recv n
L devices --scan >/dev/null
L send LSDropTestReceiver src/a.txt > "$T/s7.log" 2>&1; [ "$(state)" = rejected ] && ok "receiver declines" || { bad "receiver declines ($(state))"; tail -3 "$T/s7.log"; }

# 8. cancel while waiting for acceptance
stop_recv; recv none
L devices --scan >/dev/null
( L send LSDropTestReceiver src/a.txt >/dev/null 2>&1 & ); wait_state waiting 10; sleep 0.5; L cancel >/dev/null
wait_state cancelled 10 && ok "cancel while waiting" || bad "cancel while waiting ($(state))"

# 9. offline device
stop_recv
L send LSDropTestReceiver src/a.txt >/dev/null 2>&1; s=$(state)
[ "$s" = unreachable ] && ok "offline device reported" || bad "offline device reported ($s)"
L devices --scan > "$T/dev.log"; ! grep -q "online .*LSDropTestReceiver" "$T/dev.log" && ok "device no longer online" || { bad "device marked offline"; cat "$T/dev.log"; }

# 10. receiving: the official CLI always sends to port 53317, so for these tests the
# installed service pauses receiving (it keeps running) and is restored at the end.
stop_recv; kill "$DP"; wait "$DP" 2>/dev/null
if REAL status >/dev/null 2>&1; then
  REAL_RX=$(REAL status | python3 -c "import json,sys;print('on' if json.load(sys.stdin)['receive']['enabled'] else 'off')")
  REAL receive off >/dev/null; sleep 1
fi
conf 53317; rm -f "$T/data/localsend-drop/state.json"
python3 -I "$ROOT/backend/localsend_dropd.py" > "$T/d2.log" 2>&1 & DP=$!; sleep 1.5
inc_state() { L status | python3 -c "import json,sys;t=json.load(sys.stdin).get('incoming');print(t['state'] if t else 'none')"; }
wait_inc() { for _ in $(seq $(( $2 * 10 ))); do [ "$(inc_state)" = "$1" ] && return 0; sleep 0.1; done; return 1; }
for _ in $(seq 50); do L status | grep -q '"running": true' && break; sleep 0.2; done
L status | grep -q '"running": true' && ok "receiver started when port is free" || bad "receiver started when port is free"
send_official() { LOCALSEND_PORT=53398 LOCALSEND_ALIAS=OfficialSender XDG_CONFIG_HOME="$T/cfgsender" \
  timeout 60 localsend-cli send --to 127.0.0.1 "$@" </dev/null > "$T/sender.log" 2>&1; }
( send_official src/a.txt src/cartella & ); wait_inc pending 20 && L accept >/dev/null
wait_inc done 30 && cmp -s src/a.txt inbox/a.txt && cmp -s src/cartella/big.bin inbox/cartella/big.bin \
  && [ -f inbox/cartella/sub/c.txt ] && ok "receive files + folder (structure kept)" || { bad "receive files + folder ($(inc_state))"; L status | python3 -c "import json,sys;print(json.load(sys.stdin)['incoming'])"; }
( send_official src/a.txt & ); wait_inc pending 20 && L decline >/dev/null
wait_inc declined 10 && ok "decline incoming" || bad "decline incoming ($(inc_state))"
sleep 2; ( send_official src/a.txt & ); wait_inc pending 20 && L accept >/dev/null; sleep 3
ls inbox/ | grep -q "a (1).txt" && ok "no overwrite of existing files" || bad "no overwrite of existing files"
( send_official src/huge.bin & ); wait_inc pending 20 && L accept >/dev/null; wait_inc receiving 10; sleep 0.5
printf '{"cmd":"receive_cancel"}\n' | python3 -c "import socket,os,sys;s=socket.socket(socket.AF_UNIX);s.connect(os.environ['LOCALSEND_DROP_SOCKET']);s.sendall(sys.stdin.buffer.read());s.recv(4096)"
wait_inc cancelled 10 && ! ls inbox | grep -q "huge.bin" && ok "cancel incoming transfer, partial removed" || bad "cancel incoming ($(inc_state); $(ls inbox))"
L receive off >/dev/null; sleep 1; L status | grep -q '"running": false' && ok "receive off stops server" || bad "receive off stops server"

# 12. settings from the settings page: validated, applied at once, kept apart from config.toml
L set alias '"Test Name"' >/dev/null && L status | grep -q '"alias": "Test Name"' && ok "settings: rename applied" || bad "settings: rename applied"
L set receive_dir "$T/inbox2" >/dev/null && [ -d "$T/inbox2" ] && L status | grep -q "\"dir\": \"$T/inbox2\"" && ok "settings: folder created and used" || bad "settings: folder created and used"
! L set static_hosts '["1.2.3"]' >/dev/null && ! L set alias '""' >/dev/null && ! L set receive_dir relative >/dev/null \
  && ok "settings: invalid values refused" || bad "settings: invalid values refused"
grep -q "Test Name" "$T/cfg/localsend-drop/config.toml" && bad "settings: config.toml untouched" || ok "settings: config.toml untouched"
L reset alias >/dev/null && L status | grep -q '"alias": "LSDropTestDaemon"' && ok "settings: reset to config.toml" || bad "settings: reset to config.toml"

# 11. daemon survives a client disconnect and keeps serving
L status >/dev/null && ok "daemon still healthy" || bad "daemon still healthy"

echo "---- $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
