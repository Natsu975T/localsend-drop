# LocalSendDrop

_[Italiano](README.it.md)_

A **Dux Shell** (DMS) plugin for [LocalSend](https://localsend.org): drag files or folders onto
the **Island** in the middle of the top bar and the dashboard opens on a **LocalSend** tab:
pick a device, confirm, follow the transfer. The same tab, and an overview card, let you
**receive** files, with a confirmation for every request. It talks to the regular LocalSend
app on Android, iOS, Windows, macOS and Linux.

![LocalSendDrop](screenshots/tab.png)

## Features

- **Send by drag and drop** onto the Island: files, several files, folders. No bar icon: the
  drop target is invisible until you drag something over it, then the Island highlights in
  your theme's accent colour. It only takes local files: other drags reach the widgets
  underneath. On Dux Shell builds with the declarative pill API (`pillDropAction`, after
  2.1.2) the plugin shows a small LocalSend pill in the bar instead, which takes drops and
  opens the tab on click; nothing is laid over the bar.
- **Dashboard tab**: nearby devices, confirmation, progress with speed and size, cancel,
  success or error.
- **Overview card**: Accept / Decline incoming requests, progress, a *Send files* button
  (Dux Shell's file picker) and a receive on/off switch. Files can also be dropped on it.
- **Receiving**: saves to your Downloads folder, asks before every transfer (dashboard or
  notification), never overwrites (`name (1).ext`). If the LocalSend app is open it leaves
  the port to the app and takes over again when the app closes.
- Official **LocalSend protocol v2** (HTTPS, mutual TLS, multicast discovery + HTTP scan),
  tested against the official `localsend-cli`.
- A device reachable on several networks at once (e.g. a phone on Wi‑Fi and USB tethering)
  sees this PC only once.

## Install

The plugin needs a small background service (`localsend-dropd`, Python standard library
only). Installing from the plugin registry gives you the plugin; the service is installed
from this repository:

```sh
git clone https://github.com/Natsu975T/localsend-drop
cd localsend-drop
./bootstrap.sh install
./bootstrap.sh add-to-bar
```

Requirements: Dux Shell ≥ 2.1.0, `python` ≥ 3.11, `openssl`, a systemd user session. No root.

- `install` copies the backend to `~/.local/lib/localsend-drop`, links `lsdrop` in
  `~/.local/bin`, installs and starts the user service, copies the plugin to
  `~/.config/dms/plugins/localSendDrop` and enables it. An existing `config.toml` is never
  overwritten.
- `add-to-bar` enables the drop zone: it adds the (invisible) widget at the start of the right
  bar section, which also exists in Island mode. It is the only change to
  `~/.config/dms/settings.json`, and a backup is made first.
- Add the card yourself: dashboard → pencil → *Add widget* → LocalSend.

Firewall: open **53317 TCP** (receiving) and **53317 UDP** (discovery), e.g.
`sudo ufw allow 53317/tcp` and `sudo ufw allow 53317/udp`.

### Update / remove

```sh
git pull && ./bootstrap.sh update
./bootstrap.sh uninstall        # keeps ~/.config/localsend-drop and the TLS identity
```

## How it works

```
Dux Shell                                    localsend-dropd (user service)
 plugin localSendDrop ─ Unix socket ──────▶  discovery: multicast 224.0.0.167:53317 + HTTP /24 scan
  Island drop zone      JSON lines           send: LocalSend v2 prepare-upload / upload / cancel
  dashboard tab                              receive: HTTPS server on 53317, confirmation per request
  overview card
```

- **Plugin** (`plugin/`), a composite plugin using only the public DMS plugin API:
  `DropZone.qml` (bar widget with no pill: a `DropArea` over the centre of the bar window, so
  clicks still reach the Island), `LocalSendTab.qml` (dash tab), `LocalSendCard.qml`
  (overview card). Dropped paths are shared with `PluginService.setGlobalVar`. No networking
  in QML.
- **Backend** (`backend/localsend_dropd.py`): sender and receiver of the
  [LocalSend v2 protocol](https://github.com/localsend/protocol). One instance per user
  (lock file), `Type=notify` systemd service. A TLS identity is generated with `openssl` on
  first start, because LocalSend receivers require a client certificate.
- **IPC**: versioned JSON lines over `$XDG_RUNTIME_DIR/localsend-drop.sock`, see [IPC.md](IPC.md).
- **CLI**: `lsdrop status | devices [--scan] | send DEVICE PATH… | receive on|off | accept | decline | watch`.

## Configuration

Most options are in **Settings → Plugins → LocalSend Drop**: device name, receiving on/off,
download folder, notifications for incoming requests, time to answer, network scan, extra
addresses, and the Island drop zone (on/off, width). The page also shows whether the service is
running and can restart it. Service options apply at once and are saved by the service in
`~/.local/share/localsend-drop/settings.json`; they take precedence over `config.toml`, which is
never rewritten. The reset button next to an option goes back to `config.toml` or the default.
From a terminal: `lsdrop settings`, `lsdrop set alias '"My PC"'`, `lsdrop reset alias`.

`~/.config/localsend-drop/config.toml` (see `backend/config.example.toml`): alias, port,
static hosts for networks that block multicast, ignored interfaces, timeouts, `receive_dir`,
`notify_incoming`.

## Tests

```sh
./bootstrap.sh test
```

End-to-end tests against the official `localsend-cli`: discovery, single/multiple files and
folders, cancel, decline, unreachable devices, receiving with folder structure, no overwrite,
incoming cancel. The send tests run on a private port; for the receive tests the installed
service pauses receiving and resumes it afterwards.

## Troubleshooting

- **No devices**: same network? Guest and corporate networks often isolate clients. Add the
  IP to `static_hosts`, or `lsdrop add 192.168.1.50`.
- **"Port 53317 is used by another program"**: another LocalSend server owns the port.
- **The card does not appear**: DMS does not add overview cards automatically.
- Logs: `journalctl --user -u localsend-dropd -f`; status: `./bootstrap.sh status`.

## Compatibility

The DMS core is never modified. The plugin declares `requires_dms` and has a startup check
for the service. The drop zone relies on the bar window (`Window.window.contentItem`) and
`PopoutService.openDankDash`; should a DMS update change them, the tab and the card keep
working and files can be dropped on the card.

## License

[MIT](LICENSE)
