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

`inspect` items: `{path, name, isDir, files, size, error, warnings}` (`error` set when
nothing in it can be sent, `warnings` = unreadable entries skipped inside a folder).

## Events (daemon → client)

- `status`: `{version, ipc, alias, multicast, discovering, devices[], transfer}`
- `devices`: `{discovering, devices[]}`. Device: `{id, alias, ip, port, protocol, version,
  deviceModel, deviceType, online, lastSeen, source, local}`
- `transfer`: `{id, state, device, files, filesDone, total, sent, speed, current, skipped[],
  errors[], message, startedAt, finishedAt}`
  - running states: `preparing`, `waiting` (receiver must accept), `sending`, `cancelling`
  - final states (with `finishedAt`): `done`, `cancelled`, `rejected`, `pin_required`, `busy`,
    `unreachable`, `timeout`, `error`
- `error`: `{message}` for malformed input

Compatibility: clients check `ipc` in `status`; the daemon only adds fields within a version.
