#!/usr/bin/env python3
"""localsend-dropd — LocalSend (protocol v2) backend for LocalSendDrop.

It discovers LocalSend devices on the local network, sends files to them and
receives files from them, using the official LocalSend protocol v2
(https://github.com/localsend/protocol).
Receiving is on by default: an HTTPS server listens on port 53317 on all
interfaces and every incoming request needs the user's consent. It can be turned
off (set_receive), and it steps aside while the LocalSend app is open, so the app
can use the port.

The UI talks to it over a Unix socket with one JSON object per line
(see IPC.md). Only the Python standard library is used.
"""

from __future__ import annotations

import fcntl
import hashlib
import ipaddress
import json
import logging
import mimetypes
import os
import signal
import shutil
import socket
import socketserver
import ssl
import struct
import subprocess
import sys
import threading
import time
import tomllib
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from http.client import HTTPConnection, HTTPSConnection, HTTPException
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlparse

VERSION = "1.1.0"
IPC_VERSION = 1
PROTOCOL_VERSION = "2.1"
MULTICAST_GROUP = "224.0.0.167"
DEFAULT_PORT = 53317
SEEN_MEMORY = 3600.0  # seconds a device stays known on a network (one-path rule)
API = "/api/localsend/v2"
CHUNK = 256 * 1024

log = logging.getLogger("localsend-dropd")


# --------------------------------------------------------------------------- config

def runtime_dir() -> Path:
    return Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")


def config_dir() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "localsend-drop"


def default_download_dir() -> str:
    try:
        out = subprocess.run(["xdg-user-dir", "DOWNLOAD"], capture_output=True, text=True, timeout=3).stdout.strip()
        if out and out != str(Path.home()):
            return out
    except (OSError, subprocess.SubprocessError):
        pass
    return str(Path.home() / "Downloads")


def data_dir() -> Path:
    base = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    return Path(base) / "localsend-drop"


@dataclass
class Config:
    alias: str = ""
    port: int = DEFAULT_PORT
    multicast: bool = True
    http_scan: bool = True
    static_hosts: list[str] = field(default_factory=list)
    skip_interfaces: list[str] = field(default_factory=lambda: [
        "lo", "virbr", "docker", "br-", "veth", "tailscale", "wg", "tun", "zt"])
    scan_timeout: float = 1.5
    accept_timeout: float = 120.0
    io_timeout: float = 30.0
    offline_after: float = 90.0
    socket_path: str = ""
    receive_dir: str = ""
    notify_incoming: bool = True

    @classmethod
    def load(cls) -> "Config":
        cfg = cls()
        path = config_dir() / "config.toml"
        if path.is_file():
            try:
                data = tomllib.loads(path.read_text())
            except (OSError, tomllib.TOMLDecodeError) as e:
                log.warning("ignoring invalid %s: %s", path, e)
                data = {}
            for k, v in data.items():
                if hasattr(cfg, k) and isinstance(getattr(cfg, k), float) and type(v) is int:
                    v = float(v)
                if hasattr(cfg, k) and isinstance(v, type(getattr(cfg, k))):
                    setattr(cfg, k, v)
                else:
                    log.warning("ignoring unknown or mistyped config key %r", k)
        if not cfg.alias:
            cfg.alias = socket.gethostname()
        if not cfg.receive_dir:
            cfg.receive_dir = default_download_dir()
        cfg.receive_dir = os.path.expanduser(cfg.receive_dir)
        if not cfg.socket_path:
            cfg.socket_path = os.environ.get("LOCALSEND_DROP_SOCKET") or str(runtime_dir() / "localsend-drop.sock")
        return cfg


# --------------------------------------------------------------------------- UI settings
# Options changed from the Dux Shell settings page. They are stored apart from
# config.toml (which is never rewritten) and take precedence over it; removing one
# (value null) falls back to config.toml or the built-in default.

UI_SETTINGS = ("alias", "receive_dir", "notify_incoming", "accept_timeout", "http_scan", "static_hosts")
HOSTNAME_RE = __import__("re").compile(r"^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$")


def settings_file() -> Path:
    return data_dir() / "settings.json"


def load_ui_settings() -> dict:
    try:
        data = json.loads(settings_file().read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(data, dict):
        return {}
    clean, _ = validate_settings({k: v for k, v in data.items() if k in UI_SETTINGS}, create_dirs=False)
    return clean


def save_ui_settings(data: dict):
    path = settings_file()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2))
    os.replace(tmp, path)


def validate_settings(patch: dict, create_dirs: bool = True) -> tuple[dict, dict]:
    """Checked values (None = remove the override) and per-key error messages."""
    clean, errors = {}, {}
    for key, value in patch.items():
        if key not in UI_SETTINGS:
            errors[key] = "unknown setting"
            continue
        if value is None:
            clean[key] = None
            continue
        if key == "alias":
            v = str(value).strip() if isinstance(value, str) else ""
            if not v or len(v) > 64:
                errors[key] = "The name must be 1 to 64 characters"
            else:
                clean[key] = v
        elif key == "receive_dir":
            v = os.path.expanduser(value) if isinstance(value, str) else ""
            if v.startswith("file://"):
                v = v[7:]
            if not v or not os.path.isabs(v):
                errors[key] = "Use an absolute path"
                continue
            v = os.path.normpath(v)
            try:
                if create_dirs:
                    os.makedirs(v, exist_ok=True)
            except OSError as e:
                errors[key] = f"Cannot create the folder: {e.strerror}"
                continue
            if os.path.isdir(v) and not os.access(v, os.W_OK):
                errors[key] = "The folder is not writable"
            else:
                clean[key] = v
        elif key in ("notify_incoming", "http_scan"):
            if isinstance(value, bool):
                clean[key] = value
            else:
                errors[key] = "Expected on or off"
        elif key == "accept_timeout":
            if isinstance(value, (int, float)) and not isinstance(value, bool) and 10 <= value <= 3600:
                clean[key] = float(value)
            else:
                errors[key] = "Between 10 seconds and 1 hour"
        elif key == "static_hosts":
            if not isinstance(value, list):
                errors[key] = "Expected a list of addresses"
                continue
            hosts, bad = [], []
            for h in value:
                h = str(h).strip() if isinstance(h, str) else ""
                try:
                    ipaddress.IPv4Address(h)
                    ok = True
                except ValueError:
                    # dotted numbers that are not a valid IPv4 address are a typo, not a name
                    ok = bool(HOSTNAME_RE.match(h)) and not all(c.isdigit() or c == "." for c in h)
                (hosts if ok else bad).append(h)
            if bad:
                errors[key] = "Not an IPv4 address or host name: " + ", ".join(bad)
            else:
                clean[key] = list(dict.fromkeys(hosts))
    return clean, errors


# --------------------------------------------------------------------------- network helpers

class Identity:
    """Our TLS identity. LocalSend receivers require a client certificate (mutual
    TLS) whose SHA-256 must equal the fingerprint we announce."""

    def __init__(self, directory: Path):
        self.cert = directory / "cert.pem"
        self.key = directory / "key.pem"
        if not (self.cert.is_file() and self.key.is_file()):
            directory.mkdir(parents=True, exist_ok=True, mode=0o700)
            log.info("generating TLS identity in %s", directory)
            subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt",
                            "ec_paramgen_curve:prime256v1", "-nodes", "-days", "3650",
                            "-subj", "/CN=LocalSend User", "-keyout", str(self.key),
                            "-out", str(self.cert)], check=True, capture_output=True, timeout=30)
            os.chmod(self.key, 0o600)
        der = ssl.PEM_cert_to_DER_cert(self.cert.read_text())
        self.fingerprint = hashlib.sha256(der).hexdigest().upper()

    def client_context(self) -> ssl.SSLContext:
        # LocalSend devices use self-signed certificates generated on the fly, so the
        # server certificate cannot be verified against a CA.
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        ctx.load_cert_chain(str(self.cert), str(self.key))
        return ctx


SSL_CTX: ssl.SSLContext | None = None


def connection(host: str, port: int, protocol: str, timeout: float):
    if protocol == "http":
        return HTTPConnection(host, port, timeout=timeout)
    return HTTPSConnection(host, port, timeout=timeout, context=SSL_CTX)


def local_ipv4(skip: list[str]) -> list[tuple[str, ipaddress.IPv4Interface]]:
    """(ifname, interface) for every usable local IPv4 address."""
    try:
        out = subprocess.run(["ip", "-j", "-4", "addr", "show", "up"], capture_output=True,
                             text=True, timeout=5, check=True).stdout
        entries = json.loads(out)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError) as e:
        log.warning("cannot list interfaces: %s", e)
        return []
    result = []
    for entry in entries:
        name = entry.get("ifname", "")
        if any(name.startswith(p) for p in skip):
            continue
        for a in entry.get("addr_info", []):
            if a.get("family") != "inet":
                continue
            iface = ipaddress.IPv4Interface(f"{a['local']}/{a['prefixlen']}")
            if iface.ip.is_private and not iface.ip.is_loopback:
                result.append((name, iface))
    return result


# --------------------------------------------------------------------------- devices

@dataclass
class Device:
    ip: str
    alias: str
    fingerprint: str
    port: int = DEFAULT_PORT
    protocol: str = "https"
    version: str = ""
    device_model: str | None = None
    device_type: str | None = None
    last_seen: float = 0.0
    source: str = ""
    local: bool = False

    @property
    def key(self) -> str:
        return self.fingerprint or f"{self.ip}:{self.port}"

    def to_json(self, offline_after: float) -> dict:
        age = time.time() - self.last_seen
        return {
            "id": self.key, "alias": self.alias, "ip": self.ip, "port": self.port,
            "protocol": self.protocol, "version": self.version,
            "deviceModel": self.device_model, "deviceType": self.device_type,
            "online": age < offline_after, "lastSeen": int(self.last_seen),
            "source": self.source, "local": self.local,
        }


def parse_device(info: dict, ip: str, source: str, local_ips: set[str]) -> Device | None:
    if not isinstance(info, dict) or not isinstance(info.get("alias"), str):
        return None
    port = info.get("port") if isinstance(info.get("port"), int) else DEFAULT_PORT
    protocol = info.get("protocol") if info.get("protocol") in ("http", "https") else "https"
    return Device(ip=ip, alias=info["alias"][:120], fingerprint=str(info.get("fingerprint") or "")[:200],
                  port=port, protocol=protocol, version=str(info.get("version") or ""),
                  device_model=info.get("deviceModel"), device_type=info.get("deviceType"),
                  last_seen=time.time(), source=source, local=ip in local_ips)


# --------------------------------------------------------------------------- files

@dataclass
class FileEntry:
    path: Path
    name: str          # relative name sent to the receiver ("dir/sub/file.txt")
    size: int
    mime: str
    modified: str | None
    accessed: str | None


def iso(ts: float) -> str:
    return datetime.fromtimestamp(ts, timezone.utc).isoformat().replace("+00:00", "Z")


def to_path(p: str) -> Path:
    if p.startswith("file://"):
        from urllib.parse import unquote, urlparse
        p = unquote(urlparse(p).path)
    return Path(p)


def collect(paths: list[str]) -> tuple[list[FileEntry], list[dict]]:
    """Expand files and directories into transferable entries.

    Directories are walked recursively; their root name and nested paths are kept
    in the file name, as the official localsend-cli does. Symlinked directories
    are not followed to avoid loops. Unreadable items are reported, not fatal.
    """
    entries: list[FileEntry] = []
    errors: list[dict] = []
    seen: set[str] = set()

    def add(f: Path, name: str):
        try:
            st = f.stat()
            if not os.access(f, os.R_OK):
                raise PermissionError("not readable")
        except OSError as e:
            errors.append({"path": str(f), "error": e.strerror or str(e)})
            return
        if name in seen:
            return
        seen.add(name)
        mime = mimetypes.guess_type(f.name)[0] or "application/octet-stream"
        entries.append(FileEntry(f, name, st.st_size, mime, iso(st.st_mtime), iso(st.st_atime)))

    for raw in paths:
        p = to_path(raw)
        if not p.exists():
            errors.append({"path": str(p), "error": "not found"})
        elif p.is_dir():
            root = p.resolve()
            base = root.name or "root"
            for dirpath, dirnames, filenames in os.walk(root, onerror=lambda e: errors.append(
                    {"path": e.filename, "error": e.strerror or str(e)})):
                dirnames.sort()
                for fn in sorted(filenames):
                    f = Path(dirpath) / fn
                    if not f.is_file():
                        continue  # sockets, fifos, broken links
                    add(f, f"{base}/{f.relative_to(root).as_posix()}")
        elif p.is_file():
            add(p, p.name)
        else:
            errors.append({"path": str(p), "error": "not a regular file"})
    return entries, errors


def summarize(paths: list[str]) -> dict:
    """Per dropped item summary for the confirmation view."""
    items = []
    for raw in paths:
        p = to_path(raw)
        entries, errors = collect([raw])
        items.append({
            "path": str(p), "name": p.name or str(p), "isDir": p.is_dir(),
            "files": len(entries), "size": sum(e.size for e in entries),
            "error": errors[0]["error"] if errors and not entries else None,
            "warnings": len(errors) if entries else 0,
        })
    total_files = sum(i["files"] for i in items)
    return {"items": items, "files": total_files, "size": sum(i["size"] for i in items)}


# --------------------------------------------------------------------------- daemon

class Cancelled(Exception):
    pass


class TransferError(Exception):
    def __init__(self, state: str, message: str):
        super().__init__(message)
        self.state = state


class Daemon:
    def __init__(self, cfg: Config):
        self.cfg = cfg
        self.identity = Identity(data_dir() / "identity")
        self.fingerprint = self.identity.fingerprint
        global SSL_CTX
        SSL_CTX = self.identity.client_context()
        self.nets: list[ipaddress.IPv4Network] = []
        self.receiver = Receiver(self)
        self.lock = threading.RLock()
        # Devices reachable on several of our networks (e.g. a phone on Wi-Fi and USB
        # tethering) would list this PC once per network: we talk to each one only
        # through the preferred network (lowest route metric).
        self.net_metric: dict[str, int] = {}
        self.seen: dict[str, dict[str, float]] = {}  # fingerprint -> {network: time}
        self.devices: dict[str, Device] = {}
        self.clients: set["Client"] = set()
        self.discovering = False
        self.transfer: dict | None = None
        self.cancel_event = threading.Event()
        self.active_conn = None
        self.local_ips: set[str] = set()
        self.udp: socket.socket | None = None
        self.stop = threading.Event()

    # ---- identity
    def info(self) -> dict:
        return {"alias": self.cfg.alias, "version": PROTOCOL_VERSION, "deviceModel": "LocalSendDrop",
                "deviceType": "desktop", "fingerprint": self.fingerprint, "port": self.cfg.port,
                "protocol": "https", "download": False}

    # ---- events
    def broadcast(self, event: dict):
        line = (json.dumps(event, ensure_ascii=False) + "\n").encode()
        with self.lock:
            clients = list(self.clients)
        for c in clients:
            c.send_raw(line)

    def devices_event(self) -> dict:
        with self.lock:
            devs = sorted(self.devices.values(), key=lambda d: (d.local, d.alias.lower()))
            return {"event": "devices", "discovering": self.discovering,
                    "devices": [d.to_json(self.cfg.offline_after) for d in devs]}

    def status_event(self) -> dict:
        ev = self.devices_event()
        ev.update(event="status", version=VERSION, ipc=IPC_VERSION, alias=self.cfg.alias,
                  multicast=self.udp is not None, transfer=self.transfer,
                  receive=self.receiver.status(), incoming=self.receiver.public(),
                  history=self.receiver.history, settings=self.settings_public())
        return ev

    # ---- settings from the Dux Shell settings page
    def settings_public(self) -> dict:
        return {"values": {k: getattr(self.cfg, k) for k in UI_SETTINGS},
                "custom": sorted(load_ui_settings().keys()),
                "file": str(settings_file())}

    def set_settings(self, patch: dict) -> dict:
        if not isinstance(patch, dict) or not patch:
            return {"ok": False, "error": "invalid", "message": "Nothing to change", "fields": {}}
        clean, errors = validate_settings(patch)
        if errors:
            return {"ok": False, "error": "invalid", "message": "; ".join(errors.values()), "fields": errors}
        stored = load_ui_settings()
        for k, v in clean.items():
            if v is None:
                stored.pop(k, None)
            else:
                stored[k] = v
        try:
            save_ui_settings(stored)
        except OSError as e:
            return {"ok": False, "error": "io", "message": f"Cannot save settings: {e}", "fields": {}}
        # recompute from config.toml + overrides, then apply to the live config object
        base = Config.load()
        old_alias = self.cfg.alias
        for k in UI_SETTINGS:
            setattr(self.cfg, k, stored.get(k, getattr(base, k)))
        log.info("settings changed: %s", ", ".join(sorted(clean)))
        if self.cfg.alias != old_alias:
            self.announce(True)  # nearby devices pick up the new name
        self.broadcast({"event": "settings", **self.settings_public()})
        self.broadcast({"event": "receive", **self.receiver.status()})
        return {"ok": True, **self.settings_public()}

    # ---- device registry
    # ---- one path per device
    def net_of(self, ip: str) -> str | None:
        try:
            a = ipaddress.IPv4Address(ip)
        except ValueError:
            return None
        for n in self.nets:
            if a in n:
                return str(n)
        return None

    def _rank(self, net: str) -> tuple[int, str]:
        return (self.net_metric.get(net, 1 << 30), net)

    def note(self, fp: str, ip: str):
        net = self.net_of(ip)
        if fp and net:
            with self.lock:
                self.seen.setdefault(fp, {})[net] = time.time()

    def better_elsewhere(self, fp: str, net: str | None) -> bool:
        """True if device `fp` was seen on a network we prefer over `net`."""
        if not fp or not net:
            return False
        live = {str(n) for n in self.nets}
        now = time.time()
        with self.lock:
            nets = dict(self.seen.get(fp, {}))
        return any(other != net and other in live and now - t < SEEN_MEMORY
                   and self._rank(other) < self._rank(net) for other, t in nets.items())

    def redundant(self, net: str) -> bool:
        """Every device known on `net` is better reached through another network."""
        now = time.time()
        with self.lock:
            fps = [fp for fp, nets in self.seen.items() if now - nets.get(net, 0) < SEEN_MEMORY]
        return bool(fps) and all(self.better_elsewhere(fp, net) for fp in fps)

    def upsert(self, dev: Device | None):
        if dev is None or dev.fingerprint == self.fingerprint:
            return
        self.note(dev.fingerprint, dev.ip)
        with self.lock:
            old = self.devices.get(dev.key)
            if old and old.ip != dev.ip and self.better_elsewhere(dev.fingerprint, self.net_of(dev.ip)):
                old.last_seen = max(old.last_seen, dev.last_seen)  # keep the preferred address
                dev = None
        if dev is None:
            self.broadcast(self.devices_event())
            return
        with self.lock:
            # one entry per device: drop an older entry with the same ip:port
            for k, d in list(self.devices.items()):
                if d.ip == dev.ip and d.port == dev.port and k != dev.key:
                    del self.devices[k]
            self.devices[dev.key] = dev
        self.broadcast(self.devices_event())

    # ---- multicast
    def setup_multicast(self):
        if not self.cfg.multicast:
            return
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if hasattr(socket, "SO_REUSEPORT"):
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        try:
            s.bind(("", self.cfg.port))
        except OSError as e:
            log.warning("multicast disabled, cannot share UDP port %d: %s (HTTP scan still works)",
                        self.cfg.port, e)
            s.close()
            return
        joined = 0
        for _, iface in local_ipv4(self.cfg.skip_interfaces):
            try:
                mreq = struct.pack("4s4s", socket.inet_aton(MULTICAST_GROUP), socket.inet_aton(str(iface.ip)))
                s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
                joined += 1
            except OSError as e:
                log.debug("join on %s failed: %s", iface.ip, e)
        if not joined:
            mreq = struct.pack("4sl", socket.inet_aton(MULTICAST_GROUP), socket.INADDR_ANY)
            s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 1)
        self.udp = s  # blocking; closed by shutdown() to end multicast_loop
        threading.Thread(target=self.multicast_loop, name="multicast", daemon=True).start()

    def multicast_loop(self):
        assert self.udp
        while not self.stop.is_set():
            try:
                data, (ip, _) = self.udp.recvfrom(65535)
            except OSError:
                break
            try:
                msg = json.loads(data)
            except (ValueError, UnicodeDecodeError):
                continue
            if not isinstance(msg, dict) or msg.get("fingerprint") == self.fingerprint:
                continue
            # Ignore copies arriving through virtual interfaces (libvirt, docker...).
            if self.nets and not any(ipaddress.IPv4Address(ip) in n for n in self.nets):
                continue
            self.upsert(parse_device(msg, ip, "multicast", self.local_ips))
            if msg.get("announce") is True:
                threading.Thread(target=self.answer, args=(msg, ip), daemon=True).start()

    def answer(self, msg: dict, ip: str):
        """Reply to an announcement: HTTP register first, UDP as the protocol's fallback."""
        # a device on several of our networks announces on each: wait for all copies
        # and answer only through the preferred one
        time.sleep(0.7)
        if self.better_elsewhere(msg.get("fingerprint", ""), self.net_of(ip)):
            log.debug("not answering %s: same device reachable on a preferred network", ip)
            return
        port = msg.get("port") if isinstance(msg.get("port"), int) else DEFAULT_PORT
        proto = msg.get("protocol") if msg.get("protocol") in ("http", "https") else "https"
        if not self.probe(ip, port, proto, timeout=2):
            self.announce(announce=False, only=self.net_of(ip))

    def announce(self, announce: bool = True, only: str | None = None):
        if not self.udp:
            return
        payload = dict(self.info(), announce=announce)
        data = json.dumps(payload).encode()
        targets = []
        for _, i in local_ipv4(self.cfg.skip_interfaces):
            net = str(i.network)
            if only and net != only:
                continue
            if not only and self.redundant(net):
                log.debug("not announcing on %s: its devices are reached elsewhere", net)
                continue
            targets.append(str(i.ip))
        if not targets and not only and not self.nets:
            targets = [None]
        for src in targets:
            try:
                if src:
                    self.udp.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(src))
                self.udp.sendto(data, (MULTICAST_GROUP, self.cfg.port))
            except OSError as e:
                log.debug("announce via %s failed: %s", src, e)

    def refresh_networks(self):
        ifaces = local_ipv4(self.cfg.skip_interfaces)
        self.nets = [i.network for _, i in ifaces]
        try:
            routes = json.loads(subprocess.run(["ip", "-j", "-4", "route", "show"], capture_output=True,
                                               text=True, timeout=5, check=True).stdout)
            self.net_metric = {r["dst"]: int(r.get("metric") or 0) for r in routes
                               if r.get("dst") not in (None, "default")}
        except (OSError, subprocess.SubprocessError, ValueError, KeyError) as e:
            log.debug("cannot read routes: %s", e)
        self.local_ips = {str(i.ip) for _, i in local_ipv4(["lo"])}
        return ifaces

    # ---- HTTP probing
    def probe(self, ip: str, port: int | None = None, protocol: str | None = None,
              timeout: float | None = None) -> Device | None:
        port = port or self.cfg.port
        body = json.dumps(self.info())
        for proto in ([protocol] if protocol else ["https", "http"]):
            conn = connection(ip, port, proto, timeout or self.cfg.scan_timeout)
            try:
                conn.request("POST", f"{API}/register", body, {"Content-Type": "application/json"})
                resp = conn.getresponse()
                data = resp.read(65536)
                if resp.status == 200:
                    info = json.loads(data)
                    info.setdefault("port", port)
                    info["protocol"] = proto
                    return parse_device(info, ip, "http", self.local_ips)
                return None
            except ssl.SSLError:
                continue  # receiver may run in plain HTTP mode
            except (OSError, HTTPException, ValueError):
                return None
            finally:
                conn.close()
        return None

    def identify(self, ip: str, port: int | None = None) -> dict | None:
        """GET /info: who answers at ip, without registering us there.
        Returns the info (with "protocol"), {} when the host speaks HTTP but has no
        /info, None when nothing answers."""
        port = port or self.cfg.port
        for proto in ("https", "http"):
            conn = connection(ip, port, proto, self.cfg.scan_timeout)
            try:
                conn.request("GET", f"{API}/info")
                resp = conn.getresponse()
                data = resp.read(65536)
                if resp.status != 200:
                    return {}
                info = json.loads(data)
                if not isinstance(info, dict):
                    return {}
                info["protocol"] = proto
                return info
            except ssl.SSLError:
                continue
            except (OSError, HTTPException, ValueError):
                return None
            finally:
                conn.close()
        return None

    def discover(self):
        with self.lock:
            if self.discovering:
                return
            self.discovering = True
        self.broadcast(self.devices_event())
        threading.Thread(target=self._discover, name="discover", daemon=True).start()

    def _discover(self):
        started = time.time()
        try:
            ifaces = self.refresh_networks()
            self.announce(True)
            hosts: list[str] = list(self.cfg.static_hosts)
            if self.cfg.http_scan:
                for _, iface in ifaces:
                    net = iface.network if iface.network.prefixlen >= 24 else \
                        ipaddress.IPv4Network(f"{iface.ip}/24", strict=False)
                    hosts += [str(h) for h in net.hosts()]
            hosts = list(dict.fromkeys(hosts))
            # phase 1: find who answers, without registering anywhere
            with ThreadPoolExecutor(max_workers=64) as pool:
                found = [(h, r) for h, r in zip(hosts, pool.map(self.identify, hosts)) if r is not None]
            for h, info in found:
                self.note(info.get("fingerprint", ""), h)
            # phase 2: register (so they also see us) once per device, on the preferred network
            chosen = [(h, info) for h, info in found
                      if not self.better_elsewhere(info.get("fingerprint", ""), self.net_of(h))]
            with ThreadPoolExecutor(max_workers=16) as pool:
                for dev in pool.map(lambda hi: self.probe(hi[0], protocol=hi[1].get("protocol")), chosen):
                    if dev:
                        self.upsert(dev)
            # multicast answers may still be arriving
            remaining = 2.0 - (time.time() - started)
            if remaining > 0:
                time.sleep(remaining)
            with self.lock:
                for d in self.devices.values():
                    if d.last_seen < started - 1 and d.source != "manual":
                        d.last_seen = min(d.last_seen, time.time() - self.cfg.offline_after)
        except Exception:
            log.exception("discovery failed")
        finally:
            with self.lock:
                self.discovering = False
            self.broadcast(self.devices_event())

    def periodic(self):
        # Light background refresh: multicast announce only, cheap and silent.
        while not self.stop.wait(30):
            if self.clients:
                self.announce(True)
                self.broadcast(self.devices_event())

    # ---- transfer
    def set_transfer(self, **kw):
        with self.lock:
            if self.transfer is None:
                return
            self.transfer.update(kw)
            ev = {"event": "transfer", **self.transfer}
        self.broadcast(ev)

    def start_send(self, device_id: str, paths: list[str], pin: str | None) -> dict:
        with self.lock:
            if self.transfer and self.transfer["state"] in ("preparing", "waiting", "sending", "cancelling"):
                return {"ok": False, "error": "busy", "message": "A transfer is already running"}
            dev = self.devices.get(device_id)
        if dev is None:
            return {"ok": False, "error": "unknown_device", "message": "Device not found"}
        entries, errors = collect(paths)
        if not entries:
            return {"ok": False, "error": "no_files", "message": "No readable files", "errors": errors}
        tid = uuid.uuid4().hex[:12]
        with self.lock:
            self.transfer = {
                "id": tid, "state": "preparing", "device": dev.to_json(self.cfg.offline_after),
                "files": len(entries), "filesDone": 0, "total": sum(e.size for e in entries), "sent": 0,
                "speed": 0, "current": None, "skipped": [], "errors": errors, "message": None,
                "startedAt": int(time.time()), "finishedAt": None,
            }
        self.cancel_event.clear()
        threading.Thread(target=self._send, args=(dev, entries, pin), name="send", daemon=True).start()
        self.set_transfer()
        return {"ok": True, "id": tid}

    def cancel(self) -> dict:
        with self.lock:
            t = self.transfer
            if not t or t["state"] not in ("preparing", "waiting", "sending"):
                return {"ok": False, "error": "idle", "message": "No transfer to cancel"}
            conn = self.active_conn
        self.cancel_event.set()
        self.set_transfer(state="cancelling")
        if conn is not None and conn.sock is not None:
            try:
                conn.sock.shutdown(socket.SHUT_RDWR)  # unblocks a waiting prepare-upload/upload
            except OSError:
                pass
        return {"ok": True}

    def _req(self, dev: Device, method: str, path: str, body=None, headers=None, timeout=None):
        conn = connection(dev.ip, dev.port, dev.protocol, timeout or self.cfg.io_timeout)
        with self.lock:
            self.active_conn = conn
        try:
            conn.request(method, path, body, headers or {})
            resp = conn.getresponse()
            return resp.status, resp.read(1 << 20)
        finally:
            with self.lock:
                self.active_conn = None
            conn.close()

    def _send(self, dev: Device, entries: list[FileEntry], pin: str | None):
        session_id = None
        try:
            files = {}
            ids = {}
            for e in entries:
                fid = uuid.uuid4().hex
                ids[fid] = e
                files[fid] = {"id": fid, "fileName": e.name, "size": e.size, "fileType": e.mime,
                              "sha256": None, "preview": None,
                              "metadata": {"modified": e.modified, "accessed": e.accessed}}
            body = json.dumps({"info": self.info(), "files": files})
            q = f"?{urlencode({'pin': pin})}" if pin else ""
            self.set_transfer(state="waiting")
            try:
                status, data = self._req(dev, "POST", f"{API}/prepare-upload{q}", body,
                                         {"Content-Type": "application/json"}, timeout=self.cfg.accept_timeout)
            except socket.timeout:
                raise TransferError("timeout", "The receiver did not answer in time")
            except (OSError, HTTPException) as e:
                if self.cancel_event.is_set():
                    raise Cancelled()
                raise TransferError("unreachable", f"Cannot reach {dev.alias}: {e}")
            if self.cancel_event.is_set():
                raise Cancelled()
            if status == 204:
                self.set_transfer(state="done", message="Nothing to transfer")
                return
            if status != 200:
                state, msg = {
                    400: ("error", "The receiver rejected the request as invalid"),
                    401: ("pin_required", "PIN required or wrong"),
                    403: ("rejected", "The receiver declined"),
                    409: ("busy", "The receiver is busy with another transfer"),
                    429: ("busy", "Too many requests, try again shortly"),
                }.get(status, ("error", f"Receiver error (HTTP {status})"))
                raise TransferError(state, msg)
            try:
                resp = json.loads(data)
                session_id = resp["sessionId"]
                tokens: dict = resp["files"]
            except (ValueError, KeyError, TypeError):
                raise TransferError("error", "Invalid answer from receiver")
            accepted = [(fid, ids[fid], tok) for fid, tok in tokens.items() if fid in ids]
            skipped = [ids[f].name for f in ids if f not in tokens]
            total = sum(e.size for _, e, _ in accepted)
            self.set_transfer(state="sending", total=total, files=len(accepted), skipped=skipped)
            sent = 0
            rate = RateMeter()
            for n, (fid, e, tok) in enumerate(accepted):
                self.set_transfer(current=e.name)
                sent = self._upload(dev, session_id, fid, tok, e, sent, rate)
                self.set_transfer(filesDone=n + 1, sent=sent)
            self.set_transfer(state="done", sent=sent, speed=0, current=None)
        except Cancelled:
            if session_id:
                try:
                    self._req(dev, "POST", f"{API}/cancel?{urlencode({'sessionId': session_id})}", timeout=5)
                except (OSError, HTTPException):
                    pass
            self.set_transfer(state="cancelled", speed=0, message="Transfer cancelled")
        except TransferError as e:
            self.set_transfer(state=e.state, speed=0, message=str(e))
        except Exception as e:
            log.exception("transfer failed")
            self.set_transfer(state="error", speed=0, message=str(e))
        finally:
            self.set_transfer(finishedAt=int(time.time()))

    def _upload(self, dev, session_id, fid, token, e: FileEntry, sent: int, rate: "RateMeter") -> int:
        q = urlencode({"sessionId": session_id, "fileId": fid, "token": token})
        conn = connection(dev.ip, dev.port, dev.protocol, self.cfg.io_timeout)
        with self.lock:
            self.active_conn = conn
        last_emit = 0.0
        try:
            try:
                f = open(e.path, "rb")
            except OSError as err:
                raise TransferError("error", f"Cannot read {e.name}: {err.strerror}")
            with f:
                conn.putrequest("POST", f"{API}/upload?{q}")
                conn.putheader("Content-Type", "application/octet-stream")
                conn.putheader("Content-Length", str(e.size))
                conn.endheaders()
                while True:
                    if self.cancel_event.is_set():
                        raise Cancelled()
                    chunk = f.read(CHUNK)
                    if not chunk:
                        break
                    conn.send(chunk)
                    sent += len(chunk)
                    rate.add(len(chunk))
                    now = time.monotonic()
                    if now - last_emit > 0.25:
                        last_emit = now
                        self.set_transfer(sent=sent, speed=int(rate.speed()))
            resp = conn.getresponse()
            resp.read()
            if resp.status != 200:
                raise TransferError("error" if resp.status != 409 else "busy",
                                    f"Upload of {e.name} failed (HTTP {resp.status})")
            return sent
        except (OSError, HTTPException) as err:
            if self.cancel_event.is_set():
                raise Cancelled()
            if isinstance(err, socket.timeout):
                raise TransferError("timeout", f"Timed out while sending {e.name}")
            raise TransferError("unreachable", f"Connection lost while sending {e.name}: {err}")
        finally:
            with self.lock:
                self.active_conn = None
            conn.close()

    # ---- command dispatch
    def handle(self, client: "Client", msg: dict):
        cmd = msg.get("cmd")
        req = msg.get("req")

        def reply(payload: dict):
            client.send({"event": "reply", "req": req, "cmd": cmd, **payload})

        if cmd == "hello" or cmd == "status":
            client.send(self.status_event() | {"req": req})
        elif cmd == "devices":
            client.send(self.devices_event() | {"req": req})
        elif cmd == "discover":
            self.discover()
            reply({"ok": True})
        elif cmd == "add_host":
            host = str(msg.get("host", "")).strip()
            dev = self.probe(host, timeout=3) if host else None
            if dev:
                dev.source = "manual"
                self.upsert(dev)
                reply({"ok": True, "id": dev.key})
            else:
                reply({"ok": False, "error": "unreachable", "message": f"No LocalSend device at {host}"})
        elif cmd == "inspect":
            paths = [p for p in msg.get("paths", []) if isinstance(p, str)]
            reply({"ok": True, **summarize(paths)})
        elif cmd == "send":
            paths = [p for p in msg.get("paths", []) if isinstance(p, str)]
            pin = msg.get("pin") or None
            reply(self.start_send(str(msg.get("device", "")), paths, str(pin) if pin else None))
        elif cmd == "cancel":
            reply(self.cancel())
        elif cmd in ("accept", "decline"):
            reply(self.receiver.decide(str(msg.get("id", "")), cmd == "accept"))
        elif cmd == "receive_cancel":
            reply(self.receiver.cancel())
        elif cmd == "receive_clear":
            self.receiver.clear()
            reply({"ok": True})
        elif cmd == "get_settings":
            reply({"ok": True, **self.settings_public()})
        elif cmd == "set_settings":
            reply(self.set_settings(msg.get("settings")))
        elif cmd == "set_receive":
            self.receiver.set_enabled(bool(msg.get("enabled")))
            reply({"ok": True, **self.receiver.status()})
        elif cmd == "clear":
            with self.lock:
                if self.transfer and self.transfer["state"] not in ("preparing", "waiting", "sending", "cancelling"):
                    self.transfer = None
            self.broadcast({"event": "transfer", "id": None, "state": "idle"})
            reply({"ok": True})
        else:
            reply({"ok": False, "error": "unknown_command", "message": f"Unknown command {cmd!r}"})


# --------------------------------------------------------------------------- receiver

def safe_relpath(name: str) -> Path | None:
    """A received fileName as a relative path that cannot leave the target dir."""
    parts = [p for p in name.replace("\\", "/").split("/") if p not in ("", ".", "..")]
    parts = [p.replace("\0", "")[:255] for p in parts]
    parts = [p for p in parts if p]
    return Path(*parts) if parts else None


def unique_path(p: Path) -> Path:
    if not p.exists() and not p.with_name(p.name + ".part").exists():
        return p
    stem, suffix = p.stem, p.suffix
    for n in range(1, 10000):
        q = p.with_name(f"{stem} ({n}){suffix}")
        if not q.exists() and not q.with_name(q.name + ".part").exists():
            return q
    raise OSError("too many files with the same name")


def stop_server(srv, poke, close: bool = True):
    """Stop a server running serve_forever(poll_interval=None): it only notices
    shutdown() when a connection wakes it, so connect until it has stopped."""
    t = threading.Thread(target=srv.shutdown, daemon=True)
    t.start()
    while t.is_alive():
        poke()
        t.join(0.2)
    if close:
        srv.server_close()


def poke_tcp(port: int):
    try:
        socket.create_connection(("127.0.0.1", port), timeout=1).close()
    except OSError:
        pass


def poke_unix(path: str):
    try:
        with socket.socket(socket.AF_UNIX) as c:
            c.settimeout(1)
            c.connect(path)
    except OSError:
        pass


def localsend_app_running() -> bool:
    for d in os.listdir("/proc"):
        if d.isdigit():
            try:
                with open(f"/proc/{d}/comm") as f:
                    if f.read().strip() == "localsend_app":
                        return True
            except OSError:
                continue
    return False


class Receiver:
    """LocalSend protocol v2 receiving side. Every request needs the user's consent."""

    RUNNING = ("pending", "receiving")

    def __init__(self, d: "Daemon"):
        self.d = d
        self.cfg = d.cfg
        self.state_file = data_dir() / "state.json"
        self.enabled = self._load_state().get("receive", True)
        self.server: ThreadingHTTPServer | None = None
        self.error: str | None = None
        self.session: dict | None = None      # current incoming request / transfer
        self.decision = threading.Event()
        self.history: list[dict] = []
        self.lock = threading.RLock()
        self.wake = threading.Event()  # re-runs watch() early

    # ---- persistence of the on/off switch (state, not config)
    def _load_state(self) -> dict:
        try:
            return json.loads(self.state_file.read_text())
        except (OSError, ValueError):
            return {}

    def set_enabled(self, on: bool):
        self.enabled = bool(on)
        st = self._load_state()
        st["receive"] = self.enabled
        try:
            self.state_file.parent.mkdir(parents=True, exist_ok=True)
            self.state_file.write_text(json.dumps(st))
        except OSError as e:
            log.warning("cannot save state: %s", e)
        self.reconcile()

    # ---- server lifecycle
    def status(self) -> dict:
        return {"enabled": self.enabled, "running": self.server is not None, "error": self.error,
                "dir": self.cfg.receive_dir, "port": self.cfg.port}

    def reconcile(self):
        """Start or stop the server: off when disabled or when the LocalSend app is open."""
        want = self.enabled
        err = None
        if want and localsend_app_running():
            want, err = False, "app_running"
        with self.lock:
            if want and self.server is None:
                try:
                    self._start()
                except OSError as e:
                    err = "port_busy" if e.errno == 98 else str(e)
                    log.info("receiver not started: %s", e)
            elif not want and self.server is not None:
                self._stop()
            changed = err != self.error
            self.error = err if self.enabled else None
        self.d.broadcast({"event": "receive", **self.status()})

    def _start(self):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(str(self.d.identity.cert), str(self.d.identity.key))
        ctx.verify_mode = ssl.CERT_NONE
        srv = ThreadingHTTPServer(("0.0.0.0", self.cfg.port), make_handler(self), bind_and_activate=False)
        srv.daemon_threads = True
        srv.handle_error = lambda req, addr: log.debug("rx connection from %s failed", addr, exc_info=True)
        srv.allow_reuse_address = True
        srv.socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.server_bind()
        srv.server_activate()
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True, do_handshake_on_connect=False)
        self.server = srv
        # poll_interval=None: block until a connection arrives; _stop() wakes it
        threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": None},
                         name="receiver", daemon=True).start()
        log.info("receiver listening on :%d, saving to %s", self.cfg.port, self.cfg.receive_dir)

    def _stop(self):
        srv, self.server = self.server, None
        if srv:
            port = self.cfg.port
            threading.Thread(target=stop_server, args=(srv, lambda: poke_tcp(port)), daemon=True).start()
            log.info("receiver stopped")
        self.cancel(reason="stopped")

    def watch(self):
        """Background checks. Idle: every 60 s (is the LocalSend app open? it needs the
        port). While receiving: every 3 s, to notice a sender that stopped."""
        while not self.d.stop.is_set():
            with self.lock:
                busy = bool(self.session and self.session["state"] == "receiving")
            self.wake.wait(3 if busy else 60)
            self.wake.clear()
            if self.d.stop.is_set():
                break
            self.reconcile()
            self._expire()

    # ---- session handling
    def emit(self):
        pub = self.public()
        self.d.broadcast({"event": "incoming", **pub} if pub else {"event": "incoming", "id": None, "state": "idle"})

    def update(self, **kw):
        with self.lock:
            if self.session:
                self.session.update(kw)
        self.emit()

    def _expire(self):
        with self.lock:
            s = self.session
            if s and s["state"] == "receiving" and time.time() - s["_activity"] > self.cfg.io_timeout * 2:
                log.info("incoming session %s timed out", s["id"])
            else:
                return
        self.finish("error", "The sender stopped sending")

    def finish(self, state: str, message: str | None = None):
        with self.lock:
            s = self.session
            if not s or s["state"] not in self.RUNNING:
                return
            s.update(state=state, message=message, finishedAt=int(time.time()), speed=0)
            for part in s.pop("_open_parts", set()):
                try:
                    Path(part).unlink()
                except OSError:
                    pass
            if state == "done":
                self.history.insert(0, {"sender": s["sender"]["alias"], "files": s["filesDone"],
                                        "size": s["received"], "dir": s["dir"], "at": s["finishedAt"],
                                        "names": s["names"][:5]})
                del self.history[20:]
        self.emit()
        self.d.broadcast({"event": "history", "items": self.history})

    def decide(self, sid: str, accept: bool) -> dict:
        with self.lock:
            s = self.session
            if not s or s["id"] != sid or s["state"] != "pending":
                return {"ok": False, "error": "no_request", "message": "No pending request"}
            s["_accepted"] = accept
        self.decision.set()
        return {"ok": True}

    def cancel(self, reason: str = "cancelled") -> dict:
        with self.lock:
            s = self.session
            if not s or s["state"] not in self.RUNNING:
                return {"ok": False, "error": "idle", "message": "Nothing to cancel"}
            s["_cancelled"] = True
            pending = s["state"] == "pending"
            if pending:
                s["_accepted"] = False
        if pending:
            self.decision.set()
        self.finish("cancelled", "Cancelled" if reason == "cancelled" else reason)
        return {"ok": True}

    def clear(self):
        with self.lock:
            if self.session and self.session["state"] not in self.RUNNING:
                self.session = None
        self.emit()

    def public(self) -> dict | None:
        with self.lock:
            return {k: v for k, v in self.session.items() if not k.startswith("_")} if self.session else None

    def notify(self, s: dict):
        """Desktop notification with Accept / Decline buttons (any notification daemon)."""
        if not self.cfg.notify_incoming:
            return

        def run():
            body = f"{s['files']} file · {s['sizeText']}\n" + "\n".join(s["names"][:4])
            try:
                # Dux Shell's own notifier when present (same flags), else libnotify
                notifier = ["dms", "notify"] if shutil.which("dms") else ["notify-send"]
                out = subprocess.run([*notifier, "-a", "LocalSend", "-i", "document-send", "-u", "critical",
                                      "-A", "accept=Accept", "-A", "decline=Decline",
                                      f"LocalSend: {s['sender']['alias']}", body],
                                     capture_output=True, text=True, timeout=self.cfg.accept_timeout).stdout.strip()
            except (OSError, subprocess.SubprocessError):
                return
            if out in ("accept", "decline"):
                self.decide(s["id"], out == "accept")

        threading.Thread(target=run, name="notify", daemon=True).start()


def human_size(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} TB"


def make_handler(rx: Receiver):
    d = rx.d

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        server_version = "LocalSendDrop"

        def setup(self):
            self.request.settimeout(rx.cfg.io_timeout)
            try:
                self.request.do_handshake()
            except (ssl.SSLError, OSError):
                self.request.close()
                raise
            super().setup()

        def handle(self):
            try:
                super().handle()
            except (ssl.SSLError, OSError):
                pass

        def log_message(self, fmt, *args):
            log.debug("rx %s " + fmt, self.client_address[0], *args)

        def reply(self, code: int, obj=None):
            data = json.dumps(obj).encode() if obj is not None else b""
            self.send_response(code)
            if obj is not None:
                self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def body_chunks(self, length):
            """Request body in pieces: Content-Length or chunked transfer encoding."""
            if length is not None:
                left = length
                while left > 0:
                    data = self.rfile.read(min(CHUNK, left))
                    if not data:
                        raise OSError("connection closed")
                    left -= len(data)
                    yield data
                return
            while True:
                line = self.rfile.readline(1024)
                if not line:
                    raise OSError("connection closed")
                size = int(line.split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    while self.rfile.readline(1024) not in (b"\r\n", b"\n", b""):
                        pass  # trailers
                    return
                left = size
                while left > 0:
                    data = self.rfile.read(min(CHUNK, left))
                    if not data:
                        raise OSError("connection closed")
                    left -= len(data)
                    yield data
                self.rfile.readline(1024)  # CRLF after each chunk

        def body_json(self, limit=4 << 20):
            n = int(self.headers.get("Content-Length") or 0)
            if n > limit:
                raise ValueError("too large")
            return json.loads(self.rfile.read(n) or b"{}")

        def do_GET(self):
            u = urlparse(self.path)
            if u.path == f"{API}/info":
                info = d.info()
                info.pop("port", None); info.pop("protocol", None)
                return self.reply(200, info)
            self.reply(404)

        def do_POST(self):
            u = urlparse(self.path)
            q = {k: v[0] for k, v in parse_qs(u.query).items()}
            ip = self.client_address[0]
            try:
                if u.path == f"{API}/register":
                    peer = self.body_json(65536)
                    d.upsert(parse_device(peer, ip, "register", d.local_ips))
                    info = d.info()
                    info.pop("port", None); info.pop("protocol", None)
                    return self.reply(200, info)
                if u.path == f"{API}/prepare-upload":
                    return self.prepare(self.body_json(), ip)
                if u.path == f"{API}/upload":
                    return self.upload(q, ip)
                if u.path == f"{API}/cancel":
                    with rx.lock:
                        s = rx.session
                        ok = s and s.get("_session") == q.get("sessionId") and s["_ip"] == ip
                    if ok:
                        rx.finish("cancelled", "Cancelled by the sender")
                    return self.reply(200)
            except (ValueError, KeyError, TypeError) as e:
                log.debug("bad request from %s: %s", ip, e)
                return self.reply(400, {"message": "invalid body"})
            self.reply(404)

        def prepare(self, body: dict, ip: str):
            info, files = body.get("info") or {}, body.get("files")
            if not isinstance(files, dict) or not files:
                return self.reply(400, {"message": "no files"})
            with rx.lock:
                if rx.session and rx.session["state"] in Receiver.RUNNING:
                    return self.reply(409, {"message": "blocked by another session"})
                sender = parse_device(info, ip, "register", d.local_ips)
                entries = {}
                for fid, f in files.items():
                    rel = safe_relpath(str(f.get("fileName", "")))
                    size = f.get("size")
                    if rel is None or not isinstance(size, int) or size < 0:
                        return self.reply(400, {"message": "invalid file"})
                    entries[str(fid)] = {"rel": rel, "size": size}
                total = sum(e["size"] for e in entries.values())
                rx.decision.clear()
                rx.session = s = {
                    "id": uuid.uuid4().hex[:12], "state": "pending",
                    "sender": {"alias": sender.alias if sender else ip, "ip": ip,
                               "deviceModel": sender.device_model if sender else None,
                               "deviceType": sender.device_type if sender else None},
                    "files": len(entries), "filesDone": 0, "total": total, "received": 0, "speed": 0,
                    "sizeText": human_size(total), "names": [str(e["rel"]) for e in entries.values()][:50],
                    "current": None, "dir": rx.cfg.receive_dir, "message": None,
                    "startedAt": int(time.time()), "finishedAt": None,
                    "_ip": ip, "_entries": entries, "_activity": time.time(), "_open_parts": set(),
                }
            if sender:
                d.upsert(sender)
            rx.emit()
            rx.notify(rx.public())
            decided = rx.decision.wait(rx.cfg.accept_timeout)
            with rx.lock:
                if rx.session is not s:
                    return self.reply(403, {"message": "rejected"})
                accepted = decided and s.get("_accepted")
                if not accepted:
                    s["state"] = "pending"  # let finish() record it
            if not accepted:
                rx.finish("declined" if decided else "expired",
                          "Declined" if decided else "No answer in time")
                return self.reply(403, {"message": "rejected"})
            try:
                Path(rx.cfg.receive_dir).mkdir(parents=True, exist_ok=True)
            except OSError as e:
                rx.finish("error", f"Cannot create {rx.cfg.receive_dir}: {e.strerror}")
                return self.reply(500, {"message": "cannot save"})
            tokens = {fid: secrets_token() for fid in s["_entries"]}
            with rx.lock:
                s.update(state="receiving", _session=uuid.uuid4().hex, _tokens=tokens,
                         _activity=time.time(), _rate=RateMeter(), _done=set())
            rx.wake.set()  # watch at the faster pace while receiving
            rx.emit()
            self.reply(200, {"sessionId": s["_session"], "files": tokens})

        def upload(self, q: dict, ip: str):
            with rx.lock:
                s = rx.session
                if not s or s["state"] != "receiving" or s.get("_session") != q.get("sessionId"):
                    return self.reply(403, {"message": "invalid session"})
                fid = q.get("fileId", "")
                if s["_ip"] != ip or s["_tokens"].get(fid) != q.get("token") or fid in s["_done"]:
                    return self.reply(403, {"message": "invalid token"})
                e = s["_entries"][fid]
                target = unique_path(Path(rx.cfg.receive_dir) / e["rel"])
                part = target.with_name(target.name + ".part")
                s["_open_parts"].add(str(part))
                s["current"] = str(e["rel"])
            chunked = "chunked" in (self.headers.get("Transfer-Encoding") or "").lower()
            length = None if chunked else int(self.headers.get("Content-Length") or e["size"])
            try:
                part.parent.mkdir(parents=True, exist_ok=True)
                last = 0.0
                with open(part, "wb") as f:
                    for chunk in self.body_chunks(length):
                        if s.get("_cancelled"):
                            raise Cancelled()
                        f.write(chunk)
                        with rx.lock:
                            s["received"] += len(chunk)
                            s["_activity"] = time.time()
                            s["_rate"].add(len(chunk))
                        now = time.monotonic()
                        if now - last > 0.25:
                            last = now
                            rx.update(speed=int(s["_rate"].speed()))
                os.replace(part, target)
            except Cancelled:
                self.close_connection = True
                return self.reply(500, {"message": "cancelled"})
            except OSError as err:
                with rx.lock:
                    s.get("_open_parts", set()).discard(str(part))
                try:
                    part.unlink()
                except OSError:
                    pass
                rx.finish("error", f"Receiving {e['rel']} failed: {err}")
                self.close_connection = True
                return self.reply(500, {"message": "write failed"})
            with rx.lock:
                s.get("_open_parts", set()).discard(str(part))
                s["_done"].add(fid)
                s["filesDone"] = len(s["_done"])
                complete = s["filesDone"] == s["files"]
            # record completion before answering: senders may close the session right after
            if complete:
                rx.finish("done")
            else:
                rx.emit()
            self.reply(200)

    return Handler


def secrets_token() -> str:
    return uuid.uuid4().hex + uuid.uuid4().hex



class RateMeter:
    """Bytes/second over a sliding window of ~2 seconds."""

    def __init__(self):
        self.samples: list[tuple[float, int]] = []

    def add(self, n: int):
        now = time.monotonic()
        self.samples.append((now, n))
        while self.samples and now - self.samples[0][0] > 2.0:
            self.samples.pop(0)

    def speed(self) -> float:
        if len(self.samples) < 2:
            return 0.0
        span = self.samples[-1][0] - self.samples[0][0]
        return sum(n for _, n in self.samples[1:]) / span if span > 0 else 0.0


# --------------------------------------------------------------------------- IPC server

class Client(socketserver.StreamRequestHandler):
    daemon_ref: Daemon

    def setup(self):
        super().setup()
        self.wlock = threading.Lock()
        self.alive = True

    def send_raw(self, line: bytes):
        if not self.alive:
            return
        with self.wlock:
            try:
                self.wfile.write(line)
                self.wfile.flush()
            except OSError:
                self.alive = False

    def send(self, obj: dict):
        self.send_raw((json.dumps(obj, ensure_ascii=False) + "\n").encode())

    def handle(self):
        d = self.daemon_ref
        with d.lock:
            d.clients.add(self)
        try:
            for raw in self.rfile:
                if len(raw) > 4 << 20:
                    self.send({"event": "error", "message": "message too large"})
                    continue
                try:
                    msg = json.loads(raw)
                    if not isinstance(msg, dict):
                        raise ValueError("not an object")
                except ValueError as e:
                    self.send({"event": "error", "message": f"invalid JSON: {e}"})
                    continue
                try:
                    d.handle(self, msg)
                except Exception as e:
                    log.exception("command failed")
                    self.send({"event": "error", "req": msg.get("req"), "message": str(e)})
        finally:
            self.alive = False
            with d.lock:
                d.clients.discard(self)


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


def acquire_single_instance(sock_path: Path):
    lock_path = sock_path.with_suffix(".lock")
    fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log.error("another localsend-dropd is already running (lock %s)", lock_path)
        sys.exit(0)
    return fd  # kept open for the process lifetime


def sd_notify(state: str):
    addr = os.environ.get("NOTIFY_SOCKET")
    if not addr:
        return
    if addr.startswith("@"):
        addr = "\0" + addr[1:]
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
            s.sendto(state.encode(), addr)
    except OSError:
        pass


def main():
    logging.basicConfig(level=os.environ.get("LOCALSEND_DROP_LOG", "INFO"),
                        format="%(levelname)s %(name)s: %(message)s")
    if "--version" in sys.argv:
        print(VERSION)
        return
    cfg = Config.load()
    for k, v in load_ui_settings().items():
        setattr(cfg, k, v)
    sock_path = Path(cfg.socket_path)
    sock_path.parent.mkdir(parents=True, exist_ok=True)
    _lock = acquire_single_instance(sock_path)
    if sock_path.exists():
        sock_path.unlink()  # stale: we hold the lock, so nobody serves it

    d = Daemon(cfg)
    d.refresh_networks()
    d.setup_multicast()
    Client.daemon_ref = d
    old_umask = os.umask(0o177)
    server = Server(str(sock_path), Client)
    os.umask(old_umask)

    def shutdown(*_):
        d.stop.set()
        d.receiver.wake.set()
        if d.udp:
            try:
                d.udp.shutdown(socket.SHUT_RDWR)  # wakes the blocking multicast_loop
            except OSError:
                pass
        threading.Thread(target=stop_server, args=(server, lambda: poke_unix(str(sock_path)), False),
                         daemon=True).start()

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    threading.Thread(target=d.periodic, name="periodic", daemon=True).start()
    d.receiver.reconcile()
    threading.Thread(target=d.receiver.watch, name="receiver-watch", daemon=True).start()
    log.info("localsend-dropd %s listening on %s (alias %r, multicast %s)", VERSION, sock_path,
             cfg.alias, "on" if d.udp else "off")
    sd_notify("READY=1")
    try:
        server.serve_forever(poll_interval=None)  # woken by poke_unix() on shutdown
    finally:
        if d.transfer and d.transfer.get("state") in ("waiting", "sending"):
            d.cancel()
            time.sleep(0.5)
        d.receiver.enabled = False
        d.receiver._stop()
        server.server_close()
        try:
            sock_path.unlink()
        except OSError:
            pass
        log.info("stopped")


if __name__ == "__main__":
    main()
