# localsend-dropd IPC (version 1)

Unix stream socket at `$XDG_RUNTIME_DIR/localsend-drop.sock` (mode 0600).
Override with `LOCALSEND_DROP_SOCKET`. One JSON object per line, UTF-8, both ways.

Every command may carry a `req` string; the answer to it carries the same `req`.
Events without `req` are broadcast to every connected client.

## Commands (client → daemon)

| cmd | arguments | answer |
|---|---|---|
| `hello` / `status` | — | `status` event |
| `devices` | — | `devices` event |
| `discover` | — | `reply {ok}`; then `devices` events while scanning |
| `add_host` | `host` (IP) | `reply {ok, id}` or `{ok:false, error:"unreachable"}` |
| `inspect` | `paths` (absolute paths or `file://` URLs) | `reply {ok, items[], files, size}` |
| `send` | `device` (id), `paths`, optional `pin` | `reply {ok, id}` or `{ok:false, error:"busy"\|"unknown_device"\|"no_files"}` |
| `cancel` | — | `reply {ok}` or `{ok:false, error:"idle"}` |
| `clear` | — | forgets a finished transfer; broadcasts `transfer {id:null, state:"idle"}` |
| `set_receive` | `enabled` (bool) | `reply {ok}`; persisted; broadcasts `receive` |
| `accept` / `decline` | `id` (incoming id) | `reply {ok}` or `{ok:false, error:"unknown"}` |
| `receive_cancel` | — | stops the incoming transfer, removes partial files |
| `receive_clear` | — | forgets a finished incoming transfer |
| `get_settings` | — | `reply {ok, values, custom[], file}` |
| `set_settings` | `settings` (object; a `null` value removes that override) | `reply {ok, values, custom[], file}` or `{ok:false, error:"invalid", message, fields{key: message}}`; applied at once; broadcasts `settings` and `receive` |

`inspect` items: `{path, name, isDir, files, size, error, warnings}` (`error` set when
nothing in it can be sent, `warnings` = unreadable entries skipped inside a folder).

## Events (daemon → client)

- `status`: `{version, ipc, alias, multicast, discovering, devices[], transfer, receive, incoming, history[], settings}`
- `settings`: `{values, custom[], file}`. `values` holds the effective `alias`, `receive_dir`,
  `notify_incoming`, `accept_timeout`, `http_scan`, `static_hosts`; `custom` lists the keys set
  from the settings page (stored in `file`, `~/.local/share/localsend-drop/settings.json`), which
  take precedence over `config.toml`
- `receive`: `{enabled, running, error, dir, port}`; `error` is `app_running`, `port_busy` or a message
- `incoming`: `{id, state, sender{alias, ip, deviceModel, deviceType}, files, filesDone, total,
  received, speed, sizeText, names[], current, dir, message, startedAt, finishedAt}`
  (`id:null, state:"idle"` when nothing). States: `pending` (waiting for accept/decline),
  `receiving`, then `done`, `declined`, `expired`, `cancelled`, `error`
- `history`: `{items[]}`, last 20 received: `{names[], sender, files, size, dir, at}`
- `devices`: `{discovering, devices[]}`. Device: `{id, alias, ip, port, protocol, version,
  deviceModel, deviceType, online, lastSeen, source, local}`
- `transfer`: `{id, state, device, files, filesDone, total, sent, speed, current, skipped[],
  errors[], message, startedAt, finishedAt}`
  - running states: `preparing`, `waiting` (receiver must accept), `sending`, `cancelling`
  - final states (with `finishedAt`): `done`, `cancelled`, `rejected`, `pin_required`, `busy`,
    `unreachable`, `timeout`, `error`
- `error`: `{message}` for malformed input

Compatibility: clients check `ipc` in `status`; the daemon only adds fields within a version.
