#!/usr/bin/env python3
"""
WireGuard-Relay (wgr) Web Control Panel Server
Pure Python 3 standard library — zero external dependencies.

Security model:
- Mandatory local loopback bind (127.0.0.1:<port>) behind an HTTPS domain reverse proxy
- Strict Host-header domain enforcement (--domain) blocks raw-IP/scanner probing
- Real-IP extraction from trusted local reverse proxy (CF-Connecting-IP / X-Real-IP / X-Forwarded-For)
- PBKDF2-HMAC-SHA256 password verification + per-IP brute-force lockout
- HttpOnly / SameSite=Strict / Secure HMAC-signed session cookies + X-WGR-CSRF header check
- Strict input validation + subprocess(shell=False) everywhere
"""

from __future__ import annotations

import argparse
import base64
import collections
import concurrent.futures
import hashlib
import hmac
import http.cookies
import io
import json
import math
import os
import random
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

VERSION = "1.6.3"
BB_NET = "10.66.0"
CL_NET = "10.77"
PHANTUN_VER = "v0.8.1"

NODE_KEYS = [
    "N_NAME", "N_ID", "N_MODE", "N_SSH_HOST", "N_SSH_PORT", "N_SSH_USER",
    "N_PUB", "N_WG", "N_WG_PORT", "N_WG_TCP", "N_WG_TCP_PORT", "N_WG_PRIV",
    "N_WG_PUB", "N_MTU", "N_EXIT_WG", "N_EXIT_WG_PORT", "N_EXIT_WG_PRIV",
    "N_EXIT_WG_PUB", "N_EXIT_WGTCP", "N_EXIT_WGTCP_PORT", "N_EXIT_SS",
    "N_SS_PORT", "N_SS_METHOD", "N_SS_KEY", "N_EXIT_SNELL", "N_SNELL_PORT",
    "N_SNELL_VER", "N_SNELL_PSK", "N_SNELL_OBFS", "N_SNELL_OBFS_HOST",
    "N_SNELL_MODE", "N_BBR_PROFILE", "N_BBR_RTT", "N_BBR_BW", "N_BBR_CCA",
    "N_BBR_QDISC", "N_PROBE_PRIV", "N_PROBE_PUB", "N_AGENT_KEY", "N_LAN",
    "N_RELAY_VIA", "N_RELAY_HOST", "N_RELAY_PORT", "N_SSH_JUMP",
]

CHAIN_KEYS = [
    "C_NAME", "C_LABEL", "C_NODES", "C_HOPS", "C_PORT", "C_SVC",
    "C_ENTRY_ADDR", "C_MTU", "C_DNS", "C_SNELL_REUSE", "C_SNELL_TFO",
]

CLIENT_KEYS = ["K_NAME", "K_IP", "K_PRIV", "K_PUB", "K_PSK"]

VALID_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,15}$")
VALID_HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,252}$")
VALID_IPV4_RE = re.compile(r"^([0-9]{1,3}\.){3}[0-9]{1,3}$")
VALID_DNS_RE = re.compile(r"^[0-9., ]{1,128}$")
VALID_SS_METHODS = {
    "2022-blake3-aes-128-gcm": 16,
    "2022-blake3-aes-256-gcm": 32,
    "2022-blake3-chacha20-poly1305": 32,
}
VALID_BBR_PROFILES = {"auto", "balanced", "highspeed", "cake", "fq_codel"}
VALID_BBR_CCAS = {"bbr", "cubic"}
VALID_BBR_QDISCS = {"", "fq", "cake", "fq_codel"}

SSH_OPTS = [
    "-o", "BatchMode=yes",
    "-o", "ConnectTimeout=5",
    "-o", "StrictHostKeyChecking=accept-new",
    "-o", "ServerAliveInterval=15",
    "-o", "ServerAliveCountMax=2",
    "-o", "LogLevel=ERROR",
    "-o", "ControlMaster=auto",
    "-o", "ControlPersist=120",
    "-o", "ControlPath=/tmp/.wgr-web-ssh-%C",
]


# ============================================================
#  Validation & Crypto Helpers
# ============================================================

def valid_name(s: Any) -> bool:
    return isinstance(s, str) and bool(VALID_NAME_RE.match(s))


def valid_port(p: Any) -> bool:
    try:
        v = int(str(p))
        return 1 <= v <= 65535
    except (TypeError, ValueError):
        return False


def valid_host(h: Any) -> bool:
    if not isinstance(h, str) or not h or ":" in h or ".." in h:
        return False
    if VALID_IPV4_RE.match(h):
        return all(0 <= int(x) <= 255 for x in h.split("."))
    return bool(VALID_HOST_RE.match(h))


def sanitize_val(v: Any) -> str:
    if v is None:
        return ""
    return str(v).replace("'", "").replace("\n", "").replace("\r", "").strip()


def hash_password(password: str, iterations: int = 200000) -> str:
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt), iterations)
    return f"pbkdf2_sha256${iterations}${salt}${dk.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, it_s, salt_hex, hash_hex = stored.split("$", 3)
        if algo != "pbkdf2_sha256":
            return False
        iters = int(it_s)
        dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), iters)
        return hmac.compare_digest(dk.hex(), hash_hex)
    except Exception:
        return False


def _x25519_clamp(k: bytes) -> int:
    b = bytearray(k)
    b[0] &= 248
    b[31] &= 127
    b[31] |= 64
    return int.from_bytes(b, "little")


def _x25519_public(priv_bytes: bytes) -> bytes:
    """RFC 7748 X25519 scalar multiplication with basepoint 9 (pure Python fallback)."""
    p = (1 << 255) - 19
    a24 = 121665
    k = _x25519_clamp(priv_bytes)
    x1 = 9
    x2, z2 = 1, 0
    x3, z3 = x1, 1
    swap = 0
    for t in range(254, -1, -1):
        kt = (k >> t) & 1
        swap ^= kt
        if swap:
            x2, x3 = x3, x2
            z2, z3 = z3, z2
        swap = kt
        A = (x2 + z2) % p
        AA = (A * A) % p
        B = (x2 - z2) % p
        BB = (B * B) % p
        E = (AA - BB) % p
        C = (x3 + z3) % p
        D = (x3 - z3) % p
        DA = (D * A) % p
        CB = (C * B) % p
        x3 = pow(DA + CB, 2, p)
        z3 = (x1 * pow(DA - CB, 2, p)) % p
        x2 = (AA * BB) % p
        z2 = (E * (AA + a24 * E)) % p
    if swap:
        x2, x3 = x3, x2
        z2, z3 = z3, z2
    out = (x2 * pow(z2, p - 2, p)) % p
    return out.to_bytes(32, "little")


def gen_wg_keypair() -> tuple[str, str]:
    if shutil.which("wg"):
        try:
            priv = subprocess.check_output(["wg", "genkey"], timeout=5).decode().strip()
            pub = subprocess.check_output(["wg", "pubkey"], input=(priv + "\n").encode(), timeout=5).decode().strip()
            if priv and pub:
                return priv, pub
        except Exception:
            pass
    raw = bytearray(secrets.token_bytes(32))
    raw[0] &= 248
    raw[31] &= 127
    raw[31] |= 64
    priv_b = bytes(raw)
    pub_b = _x25519_public(priv_b)
    return base64.b64encode(priv_b).decode(), base64.b64encode(pub_b).decode()


def gen_wg_psk() -> str:
    if shutil.which("wg"):
        try:
            psk = subprocess.check_output(["wg", "genpsk"], timeout=5).decode().strip()
            if psk:
                return psk
        except Exception:
            pass
    return base64.b64encode(secrets.token_bytes(32)).decode()


def gen_ss_key(method: str) -> str:
    n = VALID_SS_METHODS.get(method, 16)
    return base64.b64encode(secrets.token_bytes(n)).decode()


def gen_snell_psk() -> str:
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    return "".join(secrets.choice(alphabet) for _ in range(32))


def gen_agent_key() -> str:
    return secrets.token_hex(24)


def agent_id(key: str) -> str:
    return hashlib.sha256(f"wgr-id:{key}".encode("utf-8")).hexdigest()[:32]


def unseal_text(key: str, raw: bytes) -> str | None:
    """Matches wgr.sh seal()/unseal() format."""
    try:
        lines = raw.decode("utf-8", errors="replace").splitlines()
        if len(lines) < 2:
            return None
        header = lines[0].split()
        if len(header) != 2 or header[0] != "WGR1":
            return None
        mac = header[1]
        enc = lines[1].strip()
        expect = hashlib.sha256(f"{key}|{enc}|{key}".encode("utf-8")).hexdigest()
        if not hmac.compare_digest(expect, mac):
            return None
        cipher = base64.b64decode(enc)
        env = os.environ.copy()
        env["WGR_K"] = key
        proc = subprocess.run(
            ["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "20000", "-pass", "env:WGR_K"],
            input=cipher,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=env,
            timeout=5,
            check=False,
        )
        if proc.returncode != 0:
            return None
        return proc.stdout.decode("utf-8", errors="replace")
    except Exception:
        return None


def uri_enc(s: str) -> str:
    return urllib.parse.quote(s, safe=".~_-")


def read_kv_file(path: Path) -> dict[str, str]:
    data: dict[str, str] = {}
    if not path.is_file():
        return data
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return data
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip()
        if len(v) >= 2 and ((v[0] == "'" and v[-1] == "'") or (v[0] == '"' and v[-1] == '"')):
            v = v[1:-1]
        data[k] = v
    return data


def write_kv_file(path: Path, keys: list[str], data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    lines = [f"{k}='{sanitize_val(data.get(k, ''))}'\n" for k in keys]
    tmp.write_text("".join(lines), encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


# ============================================================
#  Control Plane Store (100% compatible with wgr.sh $CTL)
# ============================================================

class WgrStore:
    def __init__(self, ctl_dir: Path, wgr_bin: Path, demo: bool = False):
        self.ctl = ctl_dir
        self.wgr_bin = wgr_bin
        self.demo = demo
        self.lock = threading.RLock()
        self._sync_cache: tuple[tuple[Any, ...], dict[str, str]] | None = None
        for sub in ("nodes", "chains", "clients", "forwards", "links", "state", "output"):
            (self.ctl / sub).mkdir(parents=True, exist_ok=True)

    def invalidate_sync_cache(self) -> None:
        with self.lock:
            self._sync_cache = None

    def mark_dirty(self) -> None:
        st_dir = self.ctl / "state"
        st_dir.mkdir(parents=True, exist_ok=True)
        dirty_p = st_dir / "dirty"
        max_hash_m = 0.0
        for hf in st_dir.glob("*.hash"):
            try:
                max_hash_m = max(max_hash_m, hf.stat().st_mtime)
            except OSError:
                pass
        dirty_p.touch()
        now = time.time()
        target_t = max(now, max_hash_m + 0.05)
        try:
            os.utime(dirty_p, (target_t, target_t))
        except OSError:
            pass
        self._sync_cache = None

    def clear_dirty(self) -> None:
        p = self.ctl / "state" / "dirty"
        if p.exists():
            p.unlink(missing_ok=True)
        self._sync_cache = None

    def is_dirty(self) -> bool:
        return (self.ctl / "state" / "dirty").exists()

    def _sync_fingerprint(self) -> tuple[Any, ...]:
        items: list[tuple[str, int, int]] = []
        for sub in ("nodes", "chains", "clients", "forwards", "links", "state"):
            d = self.ctl / sub
            if not d.is_dir():
                continue
            for f in sorted(d.iterdir(), key=lambda x: x.name):
                if not f.is_file():
                    continue
                try:
                    st = f.stat()
                    items.append((f"{sub}/{f.name}", st.st_mtime_ns, st.st_size))
                except OSError:
                    pass
        srv_env = self.ctl / "server.env"
        if srv_env.is_file():
            try:
                st = srv_env.stat()
                items.append(("server.env", st.st_mtime_ns, st.st_size))
            except OSError:
                pass
        sdir = self.ctl / "serve" / "s"
        if sdir.is_dir():
            for f in sorted(sdir.iterdir(), key=lambda x: x.name):
                if not f.is_file():
                    continue
                try:
                    st = f.stat()
                    items.append((f"serve/s/{f.name}", st.st_mtime_ns, st.st_size))
                except OSError:
                    pass
        return tuple(items)

    def _agent_applied_info(self, nd: dict[str, str]) -> tuple[str, int] | None:
        key = nd.get("N_AGENT_KEY", "")
        if not key:
            return None
        sf = self.ctl / "serve" / "s" / agent_id(key)
        if not sf.is_file():
            return None
        try:
            plain = unseal_text(key, sf.read_bytes())
        except OSError:
            return None
        if not plain:
            return None
        for ln in plain.splitlines():
            parts = ln.split()
            if len(parts) >= 4 and parts[0] == "AGENT":
                rc = int(parts[2]) if parts[2].lstrip("-").isdigit() else 1
                return parts[3], rc
        return None

    def compute_sync_states(self, nv: dict[str, dict[str, str]]) -> dict[str, str]:
        """Compute accurate per-node sync state: synced | syncing | pending | never."""
        if not nv:
            return {}
        fp = self._sync_fingerprint()
        if self._sync_cache is not None and self._sync_cache[0] == fp:
            return dict(self._sync_cache[1])

        states: dict[str, str] = {}
        # 1) Authoritative bundle-hash check via wgr _sync_states (production)
        if not self.demo and self.wgr_bin.is_file():
            try:
                proc = subprocess.run(
                    [str(self.wgr_bin), "_sync_states"],
                    capture_output=True,
                    text=True,
                    timeout=15,
                    check=False,
                )
                if proc.returncode == 0:
                    parsed: dict[str, str] = {}
                    for ln in proc.stdout.splitlines():
                        parts = ln.strip().split()
                        if len(parts) == 2 and parts[0] in nv and parts[1] in ("synced", "pending", "never"):
                            parsed[parts[0]] = parts[1]
                    if len(parsed) == len(nv):
                        states = parsed
            except Exception:
                states = {}

        # 2) Timestamp-based per-node fallback (demo mode or older wgr.sh without _sync_states)
        if not states:
            dirty_p = self.ctl / "state" / "dirty"
            dirty_m = 0.0
            if dirty_p.is_file():
                try:
                    dirty_m = dirty_p.stat().st_mtime
                except OSError:
                    dirty_m = 0.0
            for nname in nv:
                hf = self.ctl / "state" / f"{nname}.hash"
                if not hf.is_file():
                    states[nname] = "never"
                elif dirty_m > 0.0:
                    try:
                        hm = hf.stat().st_mtime
                        states[nname] = "pending" if hm < dirty_m else "synced"
                    except OSError:
                        states[nname] = "pending"
                else:
                    states[nname] = "synced"

        # 3) Refine agent nodes: distinguish "published, waiting for agent pull" (syncing) vs applied (synced)
        if not self.demo:
            for nname, nd in nv.items():
                if nd.get("N_MODE") != "agent" or states.get(nname) != "synced":
                    continue
                hf = self.ctl / "state" / f"{nname}.hash"
                try:
                    pub_h = hf.read_text(encoding="utf-8", errors="replace").strip()
                except OSError:
                    continue
                if not pub_h:
                    continue
                info = self._agent_applied_info(nd)
                if info is None:
                    states[nname] = "syncing"
                else:
                    applied_h, rc = info
                    if applied_h != pub_h:
                        states[nname] = "syncing"
                    elif rc != 0:
                        states[nname] = "pending"

        # Auto-heal stale global dirty marker when every node is synced/syncing
        if self.is_dirty() and all(s in ("synced", "syncing") for s in states.values()):
            p = self.ctl / "state" / "dirty"
            p.unlink(missing_ok=True)
            fp = self._sync_fingerprint()

        self._sync_cache = (fp, dict(states))
        return states

    def load_nodes(self) -> dict[str, dict[str, str]]:
        nodes: dict[str, dict[str, str]] = {}
        ndir = self.ctl / "nodes"
        if not ndir.is_dir():
            return nodes
        rows: list[tuple[int, str, dict[str, str]]] = []
        for f in ndir.glob("*.env"):
            kv = read_kv_file(f)
            name = kv.get("N_NAME") or f.stem
            kv["N_NAME"] = name
            for k in NODE_KEYS:
                kv.setdefault(k, "")
            try:
                nid = int(kv.get("N_ID") or 999)
            except ValueError:
                nid = 999
            rows.append((nid, name, kv))
        rows.sort(key=lambda r: (r[0], r[1]))
        for _, name, kv in rows:
            nodes[name] = kv
        return nodes

    def load_chains(self) -> dict[str, dict[str, str]]:
        chains: dict[str, dict[str, str]] = {}
        cdir = self.ctl / "chains"
        if not cdir.is_dir():
            return chains
        for f in sorted(cdir.glob("*.env"), key=lambda x: x.stem):
            kv = read_kv_file(f)
            name = kv.get("C_NAME") or f.stem
            kv["C_NAME"] = name
            for k in CHAIN_KEYS:
                kv.setdefault(k, "")
            chains[name] = kv
        return chains

    def load_clients(self, chain_name: str) -> list[dict[str, str]]:
        cdir = self.ctl / "clients" / chain_name
        if not cdir.is_dir():
            return []
        raw: list[dict[str, str]] = []
        for f in sorted(cdir.glob("*.env"), key=lambda x: x.stem):
            kv = read_kv_file(f)
            kv["K_NAME"] = kv.get("K_NAME") or f.stem
            for k in CLIENT_KEYS:
                kv.setdefault(k, "")
            raw.append(kv)
        primary = [c for c in raw if c["K_NAME"] in ("surge", "default")]
        others = [c for c in raw if c["K_NAME"] not in ("surge", "default")]
        return primary + others

    def load_forwards(self) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        fdir = self.ctl / "forwards"
        if not fdir.is_dir():
            return out
        for f in sorted(fdir.glob("*.list"), key=lambda x: x.stem):
            node = f.stem
            try:
                lines = f.read_text(encoding="utf-8", errors="replace").splitlines()
            except OSError:
                continue
            for line in lines:
                parts = line.split()
                if len(parts) < 4:
                    continue
                proto, lp, th, tp = parts[0], parts[1], parts[2], parts[3]
                name = parts[4] if len(parts) >= 5 else f"f{lp}"
                out.append({
                    "node": node,
                    "proto": proto,
                    "listen_port": int(lp) if lp.isdigit() else lp,
                    "target_host": th,
                    "target_port": int(tp) if tp.isdigit() else tp,
                    "name": name,
                })
        return out

    def load_server_env(self) -> dict[str, str]:
        return read_kv_file(self.ctl / "server.env")

    # ---- Topology & Rule Logic (mirrors wgr.sh) ----

    def is_exit_node(self, nv: dict[str, dict[str, str]], n: str) -> bool:
        d = nv.get(n, {})
        return any(d.get(k) == "1" for k in ("N_EXIT_WG", "N_EXIT_WGTCP", "N_EXIT_SS", "N_EXIT_SNELL"))

    def peer_endpoint(self, nv: dict[str, dict[str, str]], x: str, p: str) -> str:
        dx, dp = nv.get(x, {}), nv.get(p, {})
        port = dp.get("N_WG_PORT", "")
        if not port:
            return ""
        if dx.get("N_RELAY_VIA") == p:
            if dx.get("N_RELAY_HOST"):
                return f"{dx['N_RELAY_HOST']}:{port}"
            if dp.get("N_LAN"):
                return f"{dp['N_LAN']}:{port}"
            if dp.get("N_PUB"):
                return f"{dp['N_PUB']}:{port}"
        elif dp.get("N_RELAY_VIA") == x or dp.get("N_SSH_JUMP") == x:
            if dp.get("N_LAN"):
                return f"{dp['N_LAN']}:{port}"
            if dp.get("N_PUB"):
                return f"{dp['N_PUB']}:{port}"
        elif dp.get("N_MODE") == "local" and dx.get("N_MODE") == "ssh" and not dx.get("N_SSH_JUMP") and not dx.get("N_PUB") and dp.get("N_LAN"):
            return f"{dp['N_LAN']}:{port}"
        elif dx.get("N_MODE") == "local" and dp.get("N_MODE") == "ssh" and not dp.get("N_SSH_JUMP") and not dp.get("N_PUB") and dp.get("N_SSH_HOST"):
            return f"{dp['N_SSH_HOST']}:{port}"
        elif dp.get("N_PUB"):
            return f"{dp['N_PUB']}:{port}"
        return ""

    def peer_tcp_endpoint(self, nv: dict[str, dict[str, str]], x: str, p: str) -> str:
        dx, dp = nv.get(x, {}), nv.get(p, {})
        port = dp.get("N_WG_TCP_PORT", "")
        if not port:
            return ""
        if dx.get("N_RELAY_VIA") == p:
            if dx.get("N_RELAY_HOST"):
                return f"{dx['N_RELAY_HOST']}:{port}"
            if dp.get("N_LAN"):
                return f"{dp['N_LAN']}:{port}"
            if dp.get("N_PUB"):
                return f"{dp['N_PUB']}:{port}"
        elif dp.get("N_RELAY_VIA") == x or dp.get("N_SSH_JUMP") == x:
            if dp.get("N_LAN"):
                return f"{dp['N_LAN']}:{port}"
            if dp.get("N_PUB"):
                return f"{dp['N_PUB']}:{port}"
        elif dp.get("N_MODE") == "local" and dx.get("N_MODE") == "ssh" and not dx.get("N_SSH_JUMP") and not dx.get("N_PUB") and dp.get("N_LAN"):
            return f"{dp['N_LAN']}:{port}"
        elif dx.get("N_MODE") == "local" and dp.get("N_MODE") == "ssh" and not dp.get("N_SSH_JUMP") and not dp.get("N_PUB") and dp.get("N_SSH_HOST"):
            return f"{dp['N_SSH_HOST']}:{port}"
        elif dp.get("N_PUB"):
            return f"{dp['N_PUB']}:{port}"
        return ""

    def wgtcp_role(self, nv: dict[str, dict[str, str]], x: str, p: str) -> str:
        ep_xp = self.peer_tcp_endpoint(nv, x, p)
        ep_px = self.peer_tcp_endpoint(nv, p, x)
        if ep_xp and not ep_px:
            return "client"
        if not ep_xp and ep_px:
            return "server"
        ex = self.is_exit_node(nv, x)
        ep = self.is_exit_node(nv, p)
        if ex != ep:
            return "server" if ex else "client"
        xid = int(nv.get(x, {}).get("N_ID") or 0)
        pid = int(nv.get(p, {}).get("N_ID") or 0)
        return "server" if xid > pid else "client"

    def hop_ok(self, nv: dict[str, dict[str, str]], a: str, b: str, hop_type: str) -> bool:
        da, db = nv.get(a, {}), nv.get(b, {})
        if hop_type == "direct":
            return bool(db.get("N_PUB"))
        if hop_type == "direct-lan":
            return bool(db.get("N_LAN"))
        if hop_type == "wg":
            return (
                da.get("N_WG") == "1"
                and db.get("N_WG") == "1"
                and bool(self.peer_endpoint(nv, a, b) or self.peer_endpoint(nv, b, a))
            )
        if hop_type == "wg-tcp":
            return (
                da.get("N_WG") == "1"
                and db.get("N_WG") == "1"
                and da.get("N_WG_TCP") == "1"
                and db.get("N_WG_TCP") == "1"
                and bool(self.peer_tcp_endpoint(nv, a, b) or self.peer_tcp_endpoint(nv, b, a))
            )
        return False

    def hop_label(self, hop_type: str) -> str:
        return {
            "wg": "WireGuard 隧道",
            "wg-tcp": "WireGuard-TCP 伪装隧道 (FakeTCP)",
            "direct-lan": "iptables 内网/IX 直转",
            "direct": "iptables 直转",
        }.get(hop_type, hop_type)

    def chain_check(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        ns = ch.get("C_NODES", "").split()
        hs = ch.get("C_HOPS", "").split()
        if not ns:
            return "链路未包含节点"
        k = len(ns) - 1
        for n in ns:
            if n not in nv or not nv[n].get("N_ID"):
                return f"节点 {n} 不存在"
        if len(hs) != k:
            return "跳数配置错误"
        if not (ch.get("C_ENTRY_ADDR") or nv[ns[0]].get("N_PUB")):
            return f"入口 {ns[0]} 没有公网入口地址"
        svc = ch.get("C_SVC", "")
        ex = nv[ns[k]]
        if svc == "wg" and ex.get("N_EXIT_WG") != "1":
            return f"落地 {ns[k]} 未开启 WireGuard 落地服务"
        elif svc == "wgtcp" and ex.get("N_EXIT_WGTCP") != "1":
            return f"落地 {ns[k]} 未开启 WireGuard-TCP 伪装落地服务"
        elif svc == "ss" and ex.get("N_EXIT_SS") != "1":
            return f"落地 {ns[k]} 未开启 SS2022 落地服务"
        elif svc == "snell" and ex.get("N_EXIT_SNELL") != "1":
            return f"落地 {ns[k]} 未开启 Snell 落地服务"
        elif svc not in ("wg", "wgtcp", "ss", "snell"):
            return f"未知的落地服务类型：{svc}"
        for j in range(k):
            if not self.hop_ok(nv, ns[j], ns[j + 1], hs[j]):
                return f"{ns[j]} → {ns[j + 1]} 无法使用 {self.hop_label(hs[j])}"
        return ""

    def svc_port(self, node: dict[str, str], svc: str) -> str:
        return {
            "wg": node.get("N_EXIT_WG_PORT", ""),
            "wgtcp": node.get("N_EXIT_WGTCP_PORT", ""),
            "ss": node.get("N_SS_PORT", ""),
            "snell": node.get("N_SNELL_PORT", ""),
        }.get(svc, "")

    def chain_host(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        if ch.get("C_ENTRY_ADDR"):
            return ch["C_ENTRY_ADDR"]
        ns = ch.get("C_NODES", "").split()
        return nv.get(ns[0], {}).get("N_PUB", "") if ns else ""

    def chain_port(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        ns = ch.get("C_NODES", "").split()
        if len(ns) == 1:
            return self.svc_port(nv.get(ns[0], {}), ch.get("C_SVC", ""))
        return ch.get("C_PORT", "")

    def chain_proto(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        svc = ch.get("C_SVC", "")
        if svc == "wg":
            return "udp"
        if svc == "wgtcp":
            return "tcp"
        if svc == "ss":
            return "both"
        if svc == "snell":
            ns = ch.get("C_NODES", "").split()
            ex = nv.get(ns[-1], {}) if ns else {}
            return "both" if (ex.get("N_SNELL_VER") or "5") == "5" else "tcp"
        return "both"

    def chain_fw_proto(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        p = self.chain_proto(nv, ch)
        return {"udp": "UDP", "tcp": "TCP"}.get(p, "TCP+UDP")

    def proxy_name(self, ch: dict[str, str], client_name: str = "") -> str:
        label = (ch.get("C_LABEL") or ch.get("C_NAME") or "").replace(",", " ").replace("=", " ")
        if client_name and client_name not in ("surge", "default"):
            return f"{label}-{client_name}"
        return label

    def fw_ports_for_node(
        self,
        nv: dict[str, dict[str, str]],
        cv: dict[str, dict[str, str]],
        errs: dict[str, str],
        forwards: list[dict[str, Any]],
        srv_env: dict[str, str],
        node_name: str,
    ) -> list[dict[str, str]]:
        rows: list[dict[str, str]] = []
        x = nv[node_name]
        if x.get("N_WG") == "1":
            fw_pt: set[str] = set()
            for cname, ch in cv.items():
                if errs.get(cname):
                    continue
                ns = ch["C_NODES"].split()
                hs = ch["C_HOPS"].split()
                for j, h in enumerate(hs):
                    if h != "wg-tcp":
                        continue
                    if ns[j] == node_name:
                        fw_pt.add(ns[j + 1])
                    elif ns[j + 1] == node_name:
                        fw_pt.add(ns[j])
            dialers: list[str] = []
            tcp_dialers: list[str] = []
            for cname, ch in cv.items():
                if errs.get(cname):
                    continue
                ns = ch["C_NODES"].split()
                hs = ch["C_HOPS"].split()
                for j, h in enumerate(hs):
                    if h not in ("wg", "wg-tcp"):
                        continue
                    o = ""
                    if ns[j] == node_name:
                        o = ns[j + 1]
                    elif ns[j + 1] == node_name:
                        o = ns[j]
                    if not o:
                        continue
                    if o in fw_pt:
                        if self.wgtcp_role(nv, node_name, o) == "server" and o not in tcp_dialers:
                            tcp_dialers.append(o)
                    else:
                        if self.peer_endpoint(nv, o, node_name) and o not in dialers:
                            dialers.append(o)
            if dialers:
                scope = "公网" if x.get("N_PUB") else "仅内网/IX"
                rows.append({
                    "proto": "UDP",
                    "port": x.get("N_WG_PORT", ""),
                    "desc": f"WireGuard 骨干（{scope}：供 {' '.join(dialers)} 连入）",
                    "scope": "public" if x.get("N_PUB") else "lan",
                })
            if tcp_dialers:
                scope = "公网" if x.get("N_PUB") else "仅内网/IX"
                rows.append({
                    "proto": "TCP",
                    "port": x.get("N_WG_TCP_PORT", ""),
                    "desc": f"WireGuard-TCP 伪装骨干（FakeTCP，{scope}：供 {' '.join(tcp_dialers)} 连入）",
                    "scope": "public" if x.get("N_PUB") else "lan",
                })

        for cname, ch in cv.items():
            if errs.get(cname):
                continue
            ns = ch["C_NODES"].split()
            hs = ch["C_HOPS"].split()
            k = len(ns) - 1
            lbl = self.proxy_name(ch)
            proto = self.chain_fw_proto(nv, ch)
            cli_hint = "WG-TCP 客户端连入" if ch.get("C_SVC") == "wgtcp" else "Surge 连入"
            direct_hint = "WG-TCP 客户端直连" if ch.get("C_SVC") == "wgtcp" else "Surge 直连"
            for j, nn in enumerate(ns):
                if nn != node_name:
                    continue
                if j == 0 and k > 0:
                    rows.append({"proto": proto, "port": ch["C_PORT"], "desc": f"链路「{lbl}」入口（{cli_hint}）", "scope": "public"})
                elif 0 < j < k and hs[j - 1] == "direct":
                    rows.append({"proto": proto, "port": ch["C_PORT"], "desc": f"链路「{lbl}」中转（{ns[j - 1]} 直转连入）", "scope": "public"})
                elif 0 < j < k and hs[j - 1] == "direct-lan":
                    rows.append({"proto": proto, "port": ch["C_PORT"], "desc": f"链路「{lbl}」中转（仅内网/IX：{ns[j - 1]} 直转连入）", "scope": "lan"})
                elif j == k and k == 0:
                    rows.append({"proto": proto, "port": self.svc_port(x, ch["C_SVC"]), "desc": f"链路「{lbl}」落地（{direct_hint}）", "scope": "public"})
                elif j == k and hs[j - 1] == "direct":
                    rows.append({"proto": proto, "port": self.svc_port(x, ch["C_SVC"]), "desc": f"链路「{lbl}」落地（{ns[j - 1]} 直转连入）", "scope": "public"})
                elif j == k and hs[j - 1] == "direct-lan":
                    rows.append({"proto": proto, "port": self.svc_port(x, ch["C_SVC"]), "desc": f"链路「{lbl}」落地（仅内网/IX：{ns[j - 1]} 直转连入）", "scope": "lan"})

        for fw in forwards:
            if fw["node"] == node_name:
                p = fw["proto"].upper()
                if p == "BOTH":
                    p = "TCP+UDP"
                rows.append({
                    "proto": p,
                    "port": str(fw["listen_port"]),
                    "desc": f"普通转发 → {fw['target_host']}:{fw['target_port']}",
                    "scope": "public",
                })

        if srv_env.get("SRV_HOST") and srv_env.get("SRV_PORT"):
            if x.get("N_MODE") == "local":
                rows.append({
                    "proto": "TCP",
                    "port": srv_env["SRV_PORT"],
                    "desc": "控制端接入服务（被控端拉取配置）",
                    "scope": "public",
                })
            else:
                rby: dict[str, list[str]] = {}
                for mname, md in nv.items():
                    if md.get("N_MODE") == "agent" and md.get("N_RELAY_VIA") == node_name:
                        rp = md.get("N_RELAY_PORT") or srv_env["SRV_PORT"]
                        rby.setdefault(rp, []).append(mname)
                for rp, ms in rby.items():
                    rows.append({
                        "proto": "TCP",
                        "port": rp,
                        "desc": f"被控端接入中继（供 {' '.join(ms)} 同步配置）",
                        "scope": "lan",
                    })
        return rows

    # ---- Export Builders (matches wgr.sh verbatim) ----

    def snell_surge_line(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        ns = ch["C_NODES"].split()
        ex = nv[ns[-1]]
        ver = ex.get("N_SNELL_VER") or "5"
        line = f"{self.proxy_name(ch)} = snell, {self.chain_host(nv, ch)}, {self.chain_port(nv, ch)}, psk={ex.get('N_SNELL_PSK', '')}, version={ver}"
        if ver == "6":
            line += f", mode={ex.get('N_SNELL_MODE') or 'default'}"
        else:
            if (ex.get("N_SNELL_OBFS") or "off") == "http":
                line += ", obfs=http"
                if ex.get("N_SNELL_OBFS_HOST"):
                    line += f", obfs-host={ex['N_SNELL_OBFS_HOST']}"
        if (ch.get("C_SNELL_REUSE") or "true") == "true":
            line += ", reuse=true"
        if (ch.get("C_SNELL_TFO") or "false") == "true":
            line += ", tfo=true"
        return line

    def ss_uri(self, nv: dict[str, dict[str, str]], ch: dict[str, str]) -> str:
        ns = ch["C_NODES"].split()
        ex = nv[ns[-1]]
        return (
            f"ss://{ex.get('N_SS_METHOD', '')}:{uri_enc(ex.get('N_SS_KEY', ''))}"
            f"@{self.chain_host(nv, ch)}:{self.chain_port(nv, ch)}#{uri_enc(self.proxy_name(ch))}"
        )

    def wg_uri(self, nv: dict[str, dict[str, str]], ch: dict[str, str], cl: dict[str, str]) -> str:
        ns = ch["C_NODES"].split()
        ex = nv[ns[-1]]
        raw_dns = ch.get("C_DNS") or "1.1.1.1, 8.8.8.8"
        dns = ",".join(raw_dns.replace(",", " ").split())
        mtu = ch.get("C_MTU") or "1280"
        q = [f"publickey={uri_enc(ex.get('N_EXIT_WG_PUB', ''))}"]
        if cl.get("K_PSK"):
            q.append(f"presharedkey={uri_enc(cl['K_PSK'])}")
        q.append(f"address={uri_enc(cl.get('K_IP', '') + '/32')}")
        if dns:
            q.append(f"dns={uri_enc(dns)}")
        if mtu:
            q.append(f"mtu={mtu}")
        q.append("keepalive=25")
        return (
            f"wireguard://{uri_enc(cl.get('K_PRIV', ''))}@{self.chain_host(nv, ch)}:{self.chain_port(nv, ch)}"
            f"?{'&'.join(q)}#{uri_enc(self.proxy_name(ch, cl.get('K_NAME', '')))}"
        )

    def client_wgconf(self, nv: dict[str, dict[str, str]], ch: dict[str, str], cl: dict[str, str]) -> str:
        ns = ch["C_NODES"].split()
        ex = nv[ns[-1]]
        host = self.chain_host(nv, ch)
        port = self.chain_port(nv, ch)
        lines: list[str] = []
        if ch.get("C_SVC") == "wgtcp":
            ep = "127.0.0.1:51820"
            lines.extend([
                "# WireGuard-TCP (FakeTCP / Phantun) 客户端配置",
                f"# 远端 FakeTCP 入口: {host}:{port} (TCP)",
                "# 请先在本机启动 phantun_client 监听 127.0.0.1:51820，再启动此 WireGuard 配置",
            ])
        else:
            ep = f"{host}:{port}"
        lines.extend([
            "[Interface]",
            f"PrivateKey = {cl.get('K_PRIV', '')}",
            f"Address = {cl.get('K_IP', '')}/32",
            f"DNS = {ch.get('C_DNS') or '1.1.1.1, 8.8.8.8'}",
            f"MTU = {ch.get('C_MTU') or '1280'}",
            "",
            "[Peer]",
            f"PublicKey = {ex.get('N_EXIT_WG_PUB', '')}",
        ])
        if cl.get("K_PSK"):
            lines.append(f"PresharedKey = {cl['K_PSK']}")
        lines.extend([
            "AllowedIPs = 0.0.0.0/0",
            f"Endpoint = {ep}",
            "PersistentKeepalive = 25",
        ])
        return "\n".join(lines) + "\n"

    def client_wgtcp_guide(self, nv: dict[str, dict[str, str]], ch: dict[str, str], cl: dict[str, str]) -> str:
        host = self.chain_host(nv, ch)
        port = self.chain_port(nv, ch)
        cname = ch["C_NAME"]
        kname = cl["K_NAME"]
        pname = self.proxy_name(ch, kname)
        return (
            f"# ==========================================================\n"
            f"#  WireGuard-TCP (FakeTCP / Phantun) 客户端接入命令\n"
            f"#  链路: {pname}    远端: {host}:{port} (纯 TCP)\n"
            f"#  配套 WireGuard 配置: {cname}-{kname}.conf\n"
            f"# ==========================================================\n"
            f"# 1) 安装 phantun_client (Linux x86_64/arm64 静态二进制):\n"
            f"#    https://github.com/dndx/phantun/releases/tag/{PHANTUN_VER}\n#\n"
            f"# 2) 开启内核转发与 FakeTCP NAT（Linux / OpenWrt 以 root 执行）:\n"
            f"sysctl -w net.ipv4.ip_forward=1\n"
            f"sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=1\n"
            f"iptables -t nat -C POSTROUTING -s 192.168.200.2/32 ! -o wgpc0 -j MASQUERADE 2>/dev/null \\\n"
            f"  || iptables -t nat -A POSTROUTING -s 192.168.200.2/32 ! -o wgpc0 -j MASQUERADE\n"
            f"iptables -C FORWARD -i wgpc0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -i wgpc0 -j ACCEPT\n"
            f"iptables -C FORWARD -o wgpc0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -o wgpc0 -j ACCEPT\n#\n"
            f"# 3) 启动 phantun_client（将本地 WireGuard UDP 伪装为 TCP 连向 {host}:{port}）:\n"
            f"phantun_client --ipv4-only --local 127.0.0.1:51820 --remote {host}:{port} \\\n"
            f"  --tun wgpc0 --tun-local 192.168.200.1 --tun-peer 192.168.200.2\n#\n"
            f"# 4) 启动 WireGuard 客户端（Endpoint 已自动指向 127.0.0.1:51820）:\n"
            f"wg-quick up {cname}-{kname}.conf\n"
        )

    def build_exports(self) -> dict[str, Any]:
        with self.lock:
            nv = self.load_nodes()
            cv = self.load_chains()
            errs = {c: self.chain_check(nv, ch) for c, ch in cv.items()}

            proxy_lines: list[str] = []
            wg_sections: list[str] = []
            all_uris: list[str] = []
            chain_items: list[dict[str, Any]] = []

            for cname, ch in cv.items():
                if errs.get(cname):
                    continue
                svc = ch["C_SVC"]
                ns = ch["C_NODES"].split()
                ex = nv[ns[-1]]
                host = self.chain_host(nv, ch)
                port = self.chain_port(nv, ch)
                item: dict[str, Any] = {
                    "chain": cname,
                    "label": self.proxy_name(ch),
                    "svc": svc,
                    "endpoint": f"{host}:{port}",
                    "entries": [],
                }
                if svc == "wg":
                    for cl in self.load_clients(cname):
                        pname = self.proxy_name(ch, cl["K_NAME"])
                        sec = f"wgr-{cname}-{cl['K_NAME']}"
                        pline = f"{pname} = wireguard, section-name = {sec}"
                        proxy_lines.append(pline)
                        psk_part = f", preshared-key = {cl['K_PSK']}" if cl.get("K_PSK") else ""
                        sec_block = (
                            f"[WireGuard {sec}]\n"
                            f"private-key = {cl['K_PRIV']}\n"
                            f"self-ip = {cl['K_IP']}\n"
                            f"dns-server = {ch.get('C_DNS') or '1.1.1.1, 8.8.8.8'}\n"
                            f"mtu = {ch.get('C_MTU') or '1280'}\n"
                            f"peer = (public-key = {ex.get('N_EXIT_WG_PUB', '')}, allowed-ips = \"0.0.0.0/0\", "
                            f"endpoint = {host}:{port}, keepalive = 25{psk_part})\n"
                        )
                        wg_sections.append(sec_block)
                        uri = self.wg_uri(nv, ch, cl)
                        all_uris.append(uri)
                        item["entries"].append({
                            "name": pname,
                            "client": cl["K_NAME"],
                            "ip": cl["K_IP"],
                            "uri": uri,
                            "surge_snippet": f"[Proxy]\n{pline}\n\n{sec_block}",
                            "wg_conf": self.client_wgconf(nv, ch, cl),
                            "filename": f"{cname}-{cl['K_NAME']}.conf",
                        })
                elif svc == "wgtcp":
                    for cl in self.load_clients(cname):
                        pname = self.proxy_name(ch, cl["K_NAME"])
                        item["entries"].append({
                            "name": pname,
                            "client": cl["K_NAME"],
                            "ip": cl["K_IP"],
                            "uri": "",
                            "surge_snippet": "",
                            "wg_conf": self.client_wgconf(nv, ch, cl),
                            "wgtcp_guide": self.client_wgtcp_guide(nv, ch, cl),
                            "filename": f"{cname}-{cl['K_NAME']}.conf",
                        })
                elif svc == "ss":
                    pline = (
                        f"{self.proxy_name(ch)} = ss, {host}, {port}, "
                        f"encrypt-method={ex.get('N_SS_METHOD', '')}, "
                        f"password={ex.get('N_SS_KEY', '')}, udp-relay=true"
                    )
                    proxy_lines.append(pline)
                    uri = self.ss_uri(nv, ch)
                    all_uris.append(uri)
                    item["entries"].append({
                        "name": self.proxy_name(ch),
                        "client": "",
                        "uri": uri,
                        "surge_snippet": f"[Proxy]\n{pline}\n",
                    })
                elif svc == "snell":
                    pline = self.snell_surge_line(nv, ch)
                    proxy_lines.append(pline)
                    all_uris.append(pline)
                    item["entries"].append({
                        "name": self.proxy_name(ch),
                        "client": "",
                        "uri": pline,
                        "surge_snippet": f"[Proxy]\n{pline}\n",
                    })
                chain_items.append(item)

            names = [line.split(" = ", 1)[0] for line in proxy_lines]
            group_str = ", ".join(names) if names else "DIRECT"
            surge_nodes = "[Proxy]\n" + "\n".join(proxy_lines) + "\n"
            if wg_sections:
                surge_nodes += "\n" + "\n".join(wg_sections)

            now_s = time.strftime("%Y-%m-%d %H:%M:%S")
            surge_full = (
                f"# ==========================================================\n"
                f"#  Surge 配置 —— 由 WireGuard-Relay v{VERSION} 生成 {now_s}\n"
                f"# ==========================================================\n"
                f"[General]\n"
                f"loglevel = notify\n"
                f"ipv6 = false\n"
                f"dns-server = 223.5.5.5, 119.29.29.29, system\n"
                f"skip-proxy = 127.0.0.1, 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, 100.64.0.0/10, 17.0.0.0/8, localhost, *.local\n"
                f"internet-test-url = http://www.gstatic.com/generate_204\n"
                f"proxy-test-url = http://www.gstatic.com/generate_204\n\n"
                f"[Proxy]\n"
                + "\n".join(proxy_lines)
                + f"\n\n[Proxy Group]\nWGRelay = select, {group_str}, DIRECT\n\n"
                f"[Rule]\nDOMAIN-SUFFIX,local,DIRECT\nGEOIP,CN,DIRECT\nFINAL,WGRelay,dns-failed\n\n"
                + "\n".join(wg_sections)
            )

            uris_txt = "\n".join(all_uris) + ("\n" if all_uris else "")
            sub_b64 = base64.b64encode(uris_txt.encode("utf-8")).decode() if uris_txt else ""

            return {
                "surge_full": surge_full,
                "surge_nodes": surge_nodes,
                "uris": uris_txt,
                "sub_b64": sub_b64,
                "chains": chain_items,
            }

    # ---- CRUD Operations ----

    def _next_node_id(self, nv: dict[str, dict[str, str]]) -> int:
        used = {int(d["N_ID"]) for d in nv.values() if str(d.get("N_ID", "")).isdigit()}
        for i in range(1, 251):
            if i not in used:
                return i
        raise ValueError("节点 ID 已达上限 (250)")

    def _next_client_ip(self, nv: dict[str, dict[str, str]], cv: dict[str, dict[str, str]], exit_node: str) -> str:
        eid = nv[exit_node]["N_ID"]
        prefix = f"{CL_NET}.{eid}."
        used: set[int] = {1}
        for cname, ch in cv.items():
            ns = ch.get("C_NODES", "").split()
            if ns and ns[-1] == exit_node:
                for cl in self.load_clients(cname):
                    ip = cl.get("K_IP", "")
                    if ip.startswith(prefix):
                        last = ip.rsplit(".", 1)[-1]
                        if last.isdigit():
                            used.add(int(last))
        for i in range(2, 251):
            if i not in used:
                return f"{prefix}{i}"
        raise ValueError(f"落地节点 {exit_node} 客户端 IP 已满")

    def create_or_update_node(self, payload: dict[str, Any], edit_name: str | None = None) -> dict[str, Any]:
        with self.lock:
            nv = self.load_nodes()
            name = edit_name or sanitize_val(payload.get("name", ""))
            if not valid_name(name):
                raise ValueError("节点名称需为 1-16 位字母/数字/-/_，且以字母或数字开头")
            is_edit = edit_name is not None
            if is_edit and name not in nv:
                raise KeyError(f"节点 {name} 不存在")
            if not is_edit and name in nv:
                raise ValueError(f"节点 {name} 已存在")

            prev = nv.get(name, {})
            mode = sanitize_val(payload.get("mode", prev.get("N_MODE") or "agent"))
            if mode not in ("local", "ssh", "agent", "manual"):
                raise ValueError("无效的管理方式")
            if mode == "local":
                for other, od in nv.items():
                    if other != name and od.get("N_MODE") == "local":
                        raise ValueError(f"已存在本机节点 {other}，一台控制端只能有一个本机节点")

            pub = sanitize_val(payload.get("pub", prev.get("N_PUB", "")))
            lan = sanitize_val(payload.get("lan", prev.get("N_LAN", "")))
            if pub and not valid_host(pub):
                raise ValueError("公网地址无效（需为 IPv4 或域名，不支持 IPv6）")
            if lan and not valid_host(lan):
                raise ValueError("内网/IX 地址无效（需为 IPv4 或域名）")

            ssh_host = sanitize_val(payload.get("ssh_host", prev.get("N_SSH_HOST", "")))
            ssh_port = sanitize_val(payload.get("ssh_port", prev.get("N_SSH_PORT") or "22"))
            ssh_user = sanitize_val(payload.get("ssh_user", prev.get("N_SSH_USER") or "root"))
            ssh_jump = sanitize_val(payload.get("ssh_jump", prev.get("N_SSH_JUMP", "")))
            if mode == "ssh":
                if not valid_host(ssh_host):
                    raise ValueError("SSH 地址无效")
                if not valid_port(ssh_port):
                    raise ValueError("SSH 端口无效")
                if not valid_name(ssh_user):
                    raise ValueError("SSH 用户名无效")
                if ssh_jump and (ssh_jump == name or ssh_jump not in nv):
                    raise ValueError("SSH 跳板机节点无效")
            else:
                ssh_port = ssh_port if valid_port(ssh_port) else "22"
                ssh_jump = ""

            relay_via = sanitize_val(payload.get("relay_via", prev.get("N_RELAY_VIA", "")))
            relay_host = sanitize_val(payload.get("relay_host", prev.get("N_RELAY_HOST", "")))
            relay_port = sanitize_val(payload.get("relay_port", prev.get("N_RELAY_PORT", "")))
            if mode == "agent":
                if relay_via and (relay_via == name or relay_via not in nv):
                    raise ValueError("接入中继节点无效")
                if relay_host and not valid_host(relay_host):
                    raise ValueError("接入中继地址无效")
                if relay_port and not valid_port(relay_port):
                    raise ValueError("接入中继端口无效")
            else:
                relay_via = relay_host = relay_port = ""

            wg = "1" if bool(payload.get("wg", prev.get("N_WG", "1") == "1")) else "0"
            if not pub and not lan:
                wg = "1"
            wg_port = sanitize_val(payload.get("wg_port", prev.get("N_WG_PORT") or "51820"))
            wg_tcp = "1" if (wg == "1" and bool(payload.get("wg_tcp", prev.get("N_WG_TCP") == "1"))) else "0"
            wg_tcp_port = sanitize_val(payload.get("wg_tcp_port", prev.get("N_WG_TCP_PORT") or "51822"))
            mtu = sanitize_val(payload.get("mtu", prev.get("N_MTU") or "1380"))
            if wg == "1":
                if not valid_port(wg_port):
                    raise ValueError("WireGuard 骨干端口无效")
                if wg_tcp == "1":
                    if not valid_port(wg_tcp_port) or wg_tcp_port == wg_port:
                        raise ValueError("WG-TCP 骨干端口无效或与 WG 端口冲突")
                try:
                    mtu_i = int(mtu)
                    if not (1200 <= mtu_i <= 1500):
                        raise ValueError()
                except ValueError:
                    raise ValueError("MTU 需在 1200-1500 之间")

            exit_wg = "1" if bool(payload.get("exit_wg", prev.get("N_EXIT_WG") == "1")) else "0"
            exit_wg_port = sanitize_val(payload.get("exit_wg_port", prev.get("N_EXIT_WG_PORT") or "51821"))
            exit_wgtcp = "1" if bool(payload.get("exit_wgtcp", prev.get("N_EXIT_WGTCP") == "1")) else "0"
            exit_wgtcp_port = sanitize_val(payload.get("exit_wgtcp_port", prev.get("N_EXIT_WGTCP_PORT") or "51823"))
            exit_ss = "1" if bool(payload.get("exit_ss", prev.get("N_EXIT_SS") == "1")) else "0"
            ss_port = sanitize_val(payload.get("ss_port", prev.get("N_SS_PORT") or str(random.randint(25000, 45000))))
            ss_method = sanitize_val(payload.get("ss_method", prev.get("N_SS_METHOD") or "2022-blake3-aes-128-gcm"))
            exit_snell = "1" if bool(payload.get("exit_snell", prev.get("N_EXIT_SNELL") == "1")) else "0"
            snell_port = sanitize_val(payload.get("snell_port", prev.get("N_SNELL_PORT") or str(random.randint(25000, 45000))))
            snell_ver = sanitize_val(payload.get("snell_ver", prev.get("N_SNELL_VER") or "5"))
            snell_obfs = sanitize_val(payload.get("snell_obfs", prev.get("N_SNELL_OBFS") or "off"))
            snell_obfs_host = sanitize_val(payload.get("snell_obfs_host", prev.get("N_SNELL_OBFS_HOST", "")))
            snell_mode = sanitize_val(payload.get("snell_mode", prev.get("N_SNELL_MODE") or "default"))

            if exit_wg == "1" and not valid_port(exit_wg_port):
                raise ValueError("WireGuard 落地端口无效")
            if exit_wgtcp == "1" and not valid_port(exit_wgtcp_port):
                raise ValueError("WG-TCP 落地端口无效")
            if exit_ss == "1":
                if not valid_port(ss_port):
                    raise ValueError("SS2022 监听端口无效")
                if ss_method not in VALID_SS_METHODS:
                    raise ValueError("不支持的 SS2022 加密方式")
            if exit_snell == "1":
                if not valid_port(snell_port):
                    raise ValueError("Snell 监听端口无效")
                if snell_ver not in ("4", "5", "6"):
                    raise ValueError("Snell 版本必须为 4、5 或 6")
                if snell_ver == "6":
                    if snell_mode not in ("default", "unshaped", "unsafe-raw"):
                        raise ValueError("Snell v6 模式无效")
                    snell_obfs, snell_obfs_host = "off", ""
                else:
                    snell_mode = ""
                    if snell_obfs not in ("off", "http"):
                        snell_obfs = "off"
                    if snell_obfs == "http" and not valid_host(snell_obfs_host or "bing.com"):
                        raise ValueError("Snell 混淆域名无效")

            # Preserve or generate cryptographic keys
            wg_priv, wg_pub = prev.get("N_WG_PRIV", ""), prev.get("N_WG_PUB", "")
            if wg == "1" and not wg_priv:
                wg_priv, wg_pub = gen_wg_keypair()

            ex_wg_priv, ex_wg_pub = prev.get("N_EXIT_WG_PRIV", ""), prev.get("N_EXIT_WG_PUB", "")
            probe_priv, probe_pub = prev.get("N_PROBE_PRIV", ""), prev.get("N_PROBE_PUB", "")
            if (exit_wg == "1" or exit_wgtcp == "1"):
                if not ex_wg_priv:
                    ex_wg_priv, ex_wg_pub = gen_wg_keypair()
                if not probe_priv:
                    probe_priv, probe_pub = gen_wg_keypair()

            ss_key = prev.get("N_SS_KEY", "")
            if exit_ss == "1" and (not ss_key or prev.get("N_SS_METHOD") != ss_method):
                ss_key = gen_ss_key(ss_method)

            snell_psk = prev.get("N_SNELL_PSK", "")
            if exit_snell == "1" and not snell_psk:
                snell_psk = gen_snell_psk()

            ag_key = prev.get("N_AGENT_KEY", "")
            if mode == "agent" and not ag_key:
                ag_key = gen_agent_key()

            rec = dict(prev)
            rec.update({
                "N_NAME": name,
                "N_ID": prev.get("N_ID") or str(self._next_node_id(nv)),
                "N_MODE": mode,
                "N_SSH_HOST": ssh_host if mode == "ssh" else "",
                "N_SSH_PORT": ssh_port,
                "N_SSH_USER": ssh_user if mode == "ssh" else "",
                "N_SSH_JUMP": ssh_jump,
                "N_PUB": pub,
                "N_LAN": lan,
                "N_WG": wg,
                "N_WG_PORT": wg_port if wg == "1" else "",
                "N_WG_TCP": wg_tcp,
                "N_WG_TCP_PORT": wg_tcp_port if wg_tcp == "1" else "",
                "N_WG_PRIV": wg_priv,
                "N_WG_PUB": wg_pub,
                "N_MTU": mtu if wg == "1" else "",
                "N_EXIT_WG": exit_wg,
                "N_EXIT_WG_PORT": exit_wg_port if (exit_wg == "1" or exit_wgtcp == "1") else "",
                "N_EXIT_WG_PRIV": ex_wg_priv,
                "N_EXIT_WG_PUB": ex_wg_pub,
                "N_EXIT_WGTCP": exit_wgtcp,
                "N_EXIT_WGTCP_PORT": exit_wgtcp_port if exit_wgtcp == "1" else "",
                "N_EXIT_SS": exit_ss,
                "N_SS_PORT": ss_port if exit_ss == "1" else "",
                "N_SS_METHOD": ss_method if exit_ss == "1" else "",
                "N_SS_KEY": ss_key if exit_ss == "1" else "",
                "N_EXIT_SNELL": exit_snell,
                "N_SNELL_PORT": snell_port if exit_snell == "1" else "",
                "N_SNELL_VER": snell_ver if exit_snell == "1" else "",
                "N_SNELL_PSK": snell_psk if exit_snell == "1" else "",
                "N_SNELL_OBFS": snell_obfs if exit_snell == "1" else "",
                "N_SNELL_OBFS_HOST": snell_obfs_host if (exit_snell == "1" and snell_obfs == "http") else "",
                "N_SNELL_MODE": snell_mode if (exit_snell == "1" and snell_ver == "6") else "",
                "N_PROBE_PRIV": probe_priv,
                "N_PROBE_PUB": probe_pub,
                "N_AGENT_KEY": ag_key,
                "N_RELAY_VIA": relay_via,
                "N_RELAY_HOST": relay_host,
                "N_RELAY_PORT": relay_port,
            })
            write_kv_file(self.ctl / "nodes" / f"{name}.env", NODE_KEYS, rec)
            self.mark_dirty()
            return rec

    def delete_node(self, name: str) -> None:
        with self.lock:
            if not valid_name(name):
                raise ValueError("节点名称无效")
            p = self.ctl / "nodes" / f"{name}.env"
            if not p.is_file():
                raise KeyError(f"节点 {name} 不存在")
            cv = self.load_chains()
            using = [c for c, ch in cv.items() if name in ch.get("C_NODES", "").split()]
            if using:
                raise ValueError(f"节点 {name} 正被链路 {', '.join(using)} 使用，请先删除或修改对应链路")
            p.unlink()
            (self.ctl / "forwards" / f"{name}.list").unlink(missing_ok=True)
            (self.ctl / "state" / f"{name}.hash").unlink(missing_ok=True)
            self.mark_dirty()

    def create_or_update_chain(self, payload: dict[str, Any], edit_name: str | None = None) -> dict[str, Any]:
        with self.lock:
            nv = self.load_nodes()
            cv = self.load_chains()
            name = edit_name or sanitize_val(payload.get("name", ""))
            if not valid_name(name):
                raise ValueError("链路代号需为 1-16 位字母/数字/-/_")
            is_edit = edit_name is not None
            if is_edit and name not in cv:
                raise KeyError(f"链路 {name} 不存在")
            if not is_edit and name in cv:
                raise ValueError(f"链路 {name} 已存在")

            prev = cv.get(name, {})
            label = sanitize_val(payload.get("label", prev.get("C_LABEL") or name))
            nodes_in = payload.get("nodes", prev.get("C_NODES", "").split())
            hops_in = payload.get("hops", prev.get("C_HOPS", "").split())
            if isinstance(nodes_in, str):
                nodes_in = nodes_in.split()
            if isinstance(hops_in, str):
                hops_in = hops_in.split()
            if not nodes_in or len(nodes_in) > 6:
                raise ValueError("链路节点数量需在 1-6 之间")
            if len(set(nodes_in)) != len(nodes_in):
                raise ValueError("链路中不能重复经过同一节点")
            if len(hops_in) != len(nodes_in) - 1:
                raise ValueError("跳数与节点数量不匹配")
            for h in hops_in:
                if h not in ("wg", "wg-tcp", "direct", "direct-lan"):
                    raise ValueError(f"不支持的跳类型：{h}")

            svc = sanitize_val(payload.get("svc", prev.get("C_SVC") or "snell"))
            if svc not in ("wg", "wgtcp", "ss", "snell"):
                raise ValueError("无效的落地协议")

            port = sanitize_val(payload.get("port", prev.get("C_PORT", "")))
            if len(nodes_in) > 1:
                if not valid_port(port):
                    raise ValueError("入口监听端口无效")
            else:
                port = self.svc_port(nv.get(nodes_in[0], {}), svc)

            entry_addr = sanitize_val(payload.get("entry_addr", prev.get("C_ENTRY_ADDR", "")))
            if entry_addr and not valid_host(entry_addr):
                raise ValueError("自定义入口地址无效")

            mtu = sanitize_val(payload.get("mtu", prev.get("C_MTU") or "1280"))
            dns = sanitize_val(payload.get("dns", prev.get("C_DNS") or "1.1.1.1, 8.8.8.8"))
            if svc in ("wg", "wgtcp"):
                try:
                    if not (1200 <= int(mtu) <= 1500):
                        raise ValueError()
                except ValueError:
                    raise ValueError("客户端 MTU 需在 1200-1500 之间")
                if not VALID_DNS_RE.match(dns):
                    raise ValueError("DNS 格式无效")

            snell_reuse = "true" if bool(payload.get("snell_reuse", (prev.get("C_SNELL_REUSE") or "true") == "true")) else "false"
            snell_tfo = "true" if bool(payload.get("snell_tfo", prev.get("C_SNELL_TFO") == "true")) else "false"

            rec = {
                "C_NAME": name,
                "C_LABEL": label or name,
                "C_NODES": " ".join(nodes_in),
                "C_HOPS": " ".join(hops_in),
                "C_PORT": port,
                "C_SVC": svc,
                "C_ENTRY_ADDR": entry_addr,
                "C_MTU": mtu if svc in ("wg", "wgtcp") else "",
                "C_DNS": dns if svc in ("wg", "wgtcp") else "",
                "C_SNELL_REUSE": snell_reuse if svc == "snell" else "",
                "C_SNELL_TFO": snell_tfo if svc == "snell" else "",
            }
            err = self.chain_check(nv, rec)
            if err:
                raise ValueError(err)

            write_kv_file(self.ctl / "chains" / f"{name}.env", CHAIN_KEYS, rec)
            if svc in ("wg", "wgtcp") and not self.load_clients(name):
                self.add_client(name, "surge")
            self.mark_dirty()
            return rec

    def delete_chain(self, name: str) -> None:
        with self.lock:
            if not valid_name(name):
                raise ValueError("链路名称无效")
            p = self.ctl / "chains" / f"{name}.env"
            if not p.is_file():
                raise KeyError(f"链路 {name} 不存在")
            p.unlink()
            shutil.rmtree(self.ctl / "clients" / name, ignore_errors=True)
            self.mark_dirty()

    def add_client(self, chain_name: str, client_name: str) -> dict[str, str]:
        with self.lock:
            if not valid_name(chain_name) or not valid_name(client_name):
                raise ValueError("名称无效")
            nv = self.load_nodes()
            cv = self.load_chains()
            if chain_name not in cv:
                raise KeyError(f"链路 {chain_name} 不存在")
            ch = cv[chain_name]
            if ch["C_SVC"] not in ("wg", "wgtcp"):
                raise ValueError("只有 WireGuard / WG-TCP 链路支持独立设备客户端")
            cpath = self.ctl / "clients" / chain_name / f"{client_name}.env"
            if cpath.exists():
                raise ValueError(f"客户端 {client_name} 已存在")
            exit_node = ch["C_NODES"].split()[-1]
            ip = self._next_client_ip(nv, cv, exit_node)
            priv, pub = gen_wg_keypair()
            psk = gen_wg_psk()
            rec = {"K_NAME": client_name, "K_IP": ip, "K_PRIV": priv, "K_PUB": pub, "K_PSK": psk}
            write_kv_file(cpath, CLIENT_KEYS, rec)
            self.mark_dirty()
            return rec

    def delete_client(self, chain_name: str, client_name: str) -> None:
        with self.lock:
            if not valid_name(chain_name) or not valid_name(client_name):
                raise ValueError("名称无效")
            clients = self.load_clients(chain_name)
            if len(clients) <= 1:
                raise ValueError("至少需要保留一个客户端")
            cpath = self.ctl / "clients" / chain_name / f"{client_name}.env"
            if not cpath.is_file():
                raise KeyError(f"客户端 {client_name} 不存在")
            cpath.unlink()
            self.mark_dirty()

    def add_forward(self, payload: dict[str, Any]) -> dict[str, Any]:
        with self.lock:
            nv = self.load_nodes()
            node = sanitize_val(payload.get("node", ""))
            proto = sanitize_val(payload.get("proto", "both")).lower()
            lp = sanitize_val(payload.get("listen_port", ""))
            th = sanitize_val(payload.get("target_host", ""))
            tp = sanitize_val(payload.get("target_port", ""))
            if node not in nv:
                raise ValueError("监听节点不存在")
            if proto not in ("tcp", "udp", "both"):
                raise ValueError("协议需为 tcp、udp 或 both")
            if not valid_port(lp) or not valid_port(tp):
                raise ValueError("端口无效 (1-65535)")
            if not valid_host(th):
                raise ValueError("目标地址无效（需为 IPv4 或域名）")

            existing = self.load_forwards()
            for fw in existing:
                if fw["node"] == node and str(fw["listen_port"]) == lp:
                    raise ValueError(f"节点 {node} 的端口 {lp} 已有转发规则")

            name = f"f{lp}"
            fpath = self.ctl / "forwards" / f"{node}.list"
            fpath.parent.mkdir(parents=True, exist_ok=True)
            with fpath.open("a", encoding="utf-8") as fh:
                fh.write(f"{proto} {lp} {th} {tp} {name}\n")
            os.chmod(fpath, 0o600)
            self.mark_dirty()
            return {"node": node, "proto": proto, "listen_port": int(lp), "target_host": th, "target_port": int(tp), "name": name}

    def delete_forward(self, node: str, listen_port: str) -> None:
        with self.lock:
            if not valid_name(node) or not valid_port(listen_port):
                raise ValueError("参数无效")
            fpath = self.ctl / "forwards" / f"{node}.list"
            if not fpath.is_file():
                raise KeyError("转发规则不存在")
            lines = fpath.read_text(encoding="utf-8", errors="replace").splitlines()
            kept = [ln for ln in lines if len(ln.split()) >= 2 and ln.split()[1] != str(listen_port)]
            if len(kept) == len(lines):
                raise KeyError("转发规则不存在")
            fpath.write_text("\n".join(kept) + ("\n" if kept else ""), encoding="utf-8")
            self.mark_dirty()

    def build_state_snapshot(self) -> dict[str, Any]:
        with self.lock:
            nv = self.load_nodes()
            cv = self.load_chains()
            errs = {c: self.chain_check(nv, ch) for c, ch in cv.items()}
            forwards = self.load_forwards()
            srv_env = self.load_server_env()

            sync_states = self.compute_sync_states(nv)
            nodes_out: list[dict[str, Any]] = []
            fw_by_node: dict[str, list[dict[str, str]]] = {}
            for nname, nd in nv.items():
                sync_state = sync_states.get(nname, "never")
                fw_by_node[nname] = self.fw_ports_for_node(nv, cv, errs, forwards, srv_env, nname)
                nodes_out.append({
                    "name": nname,
                    "id": int(nd["N_ID"]) if nd["N_ID"].isdigit() else 0,
                    "bb_ip": f"{BB_NET}.{nd['N_ID']}" if nd["N_ID"] else "",
                    "mode": nd["N_MODE"],
                    "ssh_host": nd["N_SSH_HOST"],
                    "ssh_port": nd["N_SSH_PORT"] or "22",
                    "ssh_user": nd["N_SSH_USER"] or "root",
                    "ssh_jump": nd["N_SSH_JUMP"],
                    "pub": nd["N_PUB"],
                    "lan": nd["N_LAN"],
                    "wg": nd["N_WG"] == "1",
                    "wg_port": nd["N_WG_PORT"],
                    "wg_tcp": nd["N_WG_TCP"] == "1",
                    "wg_tcp_port": nd["N_WG_TCP_PORT"],
                    "wg_pub": nd["N_WG_PUB"],
                    "mtu": nd["N_MTU"] or "1380",
                    "exit_wg": nd["N_EXIT_WG"] == "1",
                    "exit_wg_port": nd["N_EXIT_WG_PORT"],
                    "exit_wg_pub": nd["N_EXIT_WG_PUB"],
                    "exit_wgtcp": nd["N_EXIT_WGTCP"] == "1",
                    "exit_wgtcp_port": nd["N_EXIT_WGTCP_PORT"],
                    "exit_ss": nd["N_EXIT_SS"] == "1",
                    "ss_port": nd["N_SS_PORT"],
                    "ss_method": nd["N_SS_METHOD"],
                    "exit_snell": nd["N_EXIT_SNELL"] == "1",
                    "snell_port": nd["N_SNELL_PORT"],
                    "snell_ver": nd["N_SNELL_VER"] or "5",
                    "snell_obfs": nd["N_SNELL_OBFS"] or "off",
                    "snell_obfs_host": nd["N_SNELL_OBFS_HOST"],
                    "snell_mode": nd["N_SNELL_MODE"] or "default",
                    "bbr_profile": nd["N_BBR_PROFILE"],
                    "bbr_rtt": nd["N_BBR_RTT"],
                    "bbr_bw": nd["N_BBR_BW"],
                    "bbr_cca": nd["N_BBR_CCA"],
                    "bbr_qdisc": nd["N_BBR_QDISC"],
                    "relay_via": nd["N_RELAY_VIA"],
                    "relay_host": nd["N_RELAY_HOST"],
                    "relay_port": nd["N_RELAY_PORT"],
                    "sync_state": sync_state,
                    "is_exit": self.is_exit_node(nv, nname),
                    "fw_count": len(fw_by_node[nname]),
                })

            chains_out: list[dict[str, Any]] = []
            for cname, ch in cv.items():
                ns = ch["C_NODES"].split()
                hs = ch["C_HOPS"].split()
                clients = [
                    {"name": cl["K_NAME"], "ip": cl["K_IP"], "pub": cl["K_PUB"]}
                    for cl in self.load_clients(cname)
                ]
                exit_n = nv.get(ns[-1], {}) if ns else {}
                svc = ch["C_SVC"]
                svc_label = {
                    "wg": "WireGuard",
                    "wgtcp": "WG-TCP",
                    "ss": "SS2022",
                    "snell": f"Snell v{exit_n.get('N_SNELL_VER') or '5'}",
                }.get(svc, svc)
                chains_out.append({
                    "name": cname,
                    "label": self.proxy_name(ch),
                    "nodes": ns,
                    "hops": hs,
                    "port": ch["C_PORT"],
                    "effective_port": self.chain_port(nv, ch),
                    "entry_addr": ch["C_ENTRY_ADDR"],
                    "effective_host": self.chain_host(nv, ch),
                    "svc": svc,
                    "svc_label": svc_label,
                    "proto": self.chain_fw_proto(nv, ch),
                    "mtu": ch["C_MTU"] or "1280",
                    "dns": ch["C_DNS"] or "1.1.1.1, 8.8.8.8",
                    "snell_reuse": (ch.get("C_SNELL_REUSE") or "true") == "true",
                    "snell_tfo": ch.get("C_SNELL_TFO") == "true",
                    "clients": clients,
                    "error": errs.get(cname, ""),
                })

            # Build hop feasibility matrix so UI chain builder validates instantaneously
            hop_matrix: dict[str, dict[str, list[str]]] = {}
            for a in nv:
                hop_matrix[a] = {}
                for b in nv:
                    if a == b:
                        continue
                    ok_types = [t for t in ("wg-tcp", "wg", "direct-lan", "direct") if self.hop_ok(nv, a, b, t)]
                    if ok_types:
                        hop_matrix[a][b] = ok_types

            return {
                "version": VERSION,
                "hostname": "demo-controller" if self.demo else socket.gethostname(),
                "demo": self.demo,
                "dirty": any(s in ("pending", "never") for s in sync_states.values()),
                "server": {
                    "enabled": bool(srv_env.get("SRV_HOST") and srv_env.get("SRV_PORT")),
                    "host": srv_env.get("SRV_HOST", ""),
                    "port": srv_env.get("SRV_PORT", ""),
                },
                "nodes": nodes_out,
                "chains": chains_out,
                "forwards": forwards,
                "firewall": fw_by_node,
                "hop_matrix": hop_matrix,
            }

    def node_deploy_command(self, name: str) -> dict[str, str]:
        with self.lock:
            nv = self.load_nodes()
            if name not in nv:
                raise KeyError(f"节点 {name} 不存在")
            nd = nv[name]
            mode = nd["N_MODE"]
            if mode in ("local", "ssh"):
                return {"mode": mode, "command": "", "note": f"{name} 由控制端直接管理，点击「同步部署」即可自动下发。"}
            if self.demo:
                if mode == "agent":
                    return {
                        "mode": "agent",
                        "command": f"curl -fsSL http://120.79.42.18:37820/w | bash -s -- join http://120.79.42.18:37820 {nd['N_AGENT_KEY'][:16]}...",
                        "note": "（演示模式示例命令）在目标被控端 VPS 以 root 执行即可自动接入控制端并每 30 秒同步。",
                    }
                return {
                    "mode": "manual",
                    "command": f"wgr _import '<demo-base64-bundle-for-{name}>'",
                    "note": "（演示模式示例命令）复制到手动节点以 root 执行。",
                }
            if not self.wgr_bin.is_file():
                raise RuntimeError(f"未找到 {self.wgr_bin}")
            proc = subprocess.run(
                [str(self.wgr_bin), "export", name],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                timeout=30,
                check=False,
            )
            if proc.returncode != 0:
                raise RuntimeError((proc.stderr or proc.stdout).strip() or "导出命令失败")
            return {
                "mode": mode,
                "command": proc.stdout.strip(),
                "note": "在目标服务器以 root 身份执行上述命令。",
            }


# ============================================================
#  Telemetry Engine & Live Ring Buffer
# ============================================================

def parse_status_output(text: str) -> dict[str, Any]:
    res: dict[str, Any] = {
        "ok": False,
        "hostname": "",
        "ver": "",
        "uptime": 0,
        "load": 0.0,
        "mem": 0,
        "now": int(time.time()),
        "fwdon": 0,
        "bbr": {},
        "ips": [],
        "ifaces": {},
        "pt": {},
        "svcs": {},
        "rules": "",
        "peers": {"wgr0": {}, "wgc0": {}},
        "fwds": {},
        "pings": {},
        "agent": None,
    }
    for line in text.splitlines():
        parts = line.split()
        if not parts:
            continue
        t = parts[0]
        if t == "OK" and len(parts) >= 3:
            res["ok"] = True
            res["hostname"] = parts[1]
            res["ver"] = parts[2]
        elif t == "SYS" and len(parts) >= 4:
            res["uptime"] = int(parts[1]) if parts[1].isdigit() else 0
            try:
                res["load"] = float(parts[2])
            except ValueError:
                res["load"] = 0.0
            res["mem"] = int(parts[3]) if parts[3].isdigit() else 0
        elif t == "NOW" and len(parts) >= 2 and parts[1].isdigit():
            res["now"] = int(parts[1])
        elif t == "FWDON" and len(parts) >= 2:
            res["fwdon"] = 1 if parts[1] == "1" else 0
        elif t == "BBR" and len(parts) >= 7:
            res["bbr"] = {
                "cca": parts[1],
                "qdisc": parts[2],
                "profile": parts[3],
                "ver": parts[4],
                "kernel": parts[5],
                "mem_mb": int(parts[6]) if parts[6].isdigit() else 0,
                "cpus": int(parts[7]) if len(parts) >= 8 and parts[7].isdigit() else 1,
            }
        elif t == "IPS":
            res["ips"] = parts[1:]
        elif t == "IF" and len(parts) >= 3:
            res["ifaces"][parts[1]] = parts[2]
        elif t == "PT" and len(parts) >= 4:
            res["pt"][parts[1]] = {"state": parts[2], "role": parts[3]}
        elif t == "SVC" and len(parts) >= 3:
            res["svcs"][parts[1]] = parts[2]
        elif t == "RULES" and len(parts) >= 2:
            res["rules"] = parts[1]
        elif t == "PEER" and len(parts) >= 7:
            ifc, pub = parts[1], parts[2]
            res["peers"].setdefault(ifc, {})[pub] = {
                "hs": int(parts[3]) if parts[3].isdigit() else 0,
                "rx": int(parts[4]) if parts[4].isdigit() else 0,
                "tx": int(parts[5]) if parts[5].isdigit() else 0,
                "ep": parts[6],
            }
        elif t == "FWD" and len(parts) >= 4:
            res["fwds"][parts[1]] = {
                "up": int(parts[2]) if parts[2].isdigit() else 0,
                "dn": int(parts[3]) if parts[3].isdigit() else 0,
            }
        elif t == "PING" and len(parts) >= 3:
            try:
                res["pings"][parts[1]] = int(parts[2])
            except ValueError:
                res["pings"][parts[1]] = -1
        elif t == "AGENT" and len(parts) >= 4:
            res["agent"] = {
                "ts": int(parts[1]) if parts[1].isdigit() else 0,
                "rc": int(parts[2]) if parts[2].lstrip("-").isdigit() else 0,
                "hash": parts[3],
            }
    return res


def hs_state(hs_ts: int, now_ts: int) -> str:
    if hs_ts <= 0:
        return "dead"
    diff = max(0, now_ts - hs_ts)
    if diff <= 180:
        return "good"
    if diff <= 600:
        return "stale"
    return "dead"


class TelemetryEngine:
    def __init__(self, store: WgrStore):
        self.store = store
        self.lock = threading.RLock()
        self.history: collections.deque[dict[str, Any]] = collections.deque(maxlen=1200)
        self.latest: dict[str, Any] = {}
        self._prev_counters: dict[str, tuple[float, int, int]] = {}
        self._last_ui_ping = time.time()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, name="wgr-telemetry", daemon=True)
        # Demo cumulative counters
        self._demo_tick = 0
        self._demo_chain_bytes: dict[str, list[int]] = {}
        self._demo_fwd_bytes: dict[str, list[int]] = {}
        self._demo_tunnel_bytes: dict[str, list[int]] = {}

        if self.store.demo:
            self._seed_demo_history()

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def touch(self) -> None:
        self._last_ui_ping = time.time()

    def _run(self) -> None:
        while not self._stop.is_set():
            try:
                if self.store.demo:
                    self._collect_demo_sample(time.time())
                    wait_s = 2.0
                else:
                    self._collect_real_sample()
                    idle = (time.time() - self._last_ui_ping) > 35.0
                    wait_s = 25.0 if idle else 3.0
            except Exception:
                wait_s = 5.0
            self._stop.wait(wait_s)

    def _speed_of(self, key: str, now_f: float, up: int, dn: int) -> tuple[float, float]:
        prev = self._prev_counters.get(key)
        self._prev_counters[key] = (now_f, up, dn)
        if not prev:
            return 0.0, 0.0
        dt = now_f - prev[0]
        if dt <= 0.1:
            return 0.0, 0.0
        du = max(0, up - prev[1])
        dd = max(0, dn - prev[2])
        return (du * 8.0) / dt, (dd * 8.0) / dt  # bits per second

    def _poll_one_node(self, nv: dict[str, dict[str, str]], name: str) -> tuple[str, dict[str, Any]]:
        nd = nv[name]
        mode = nd["N_MODE"]
        if mode == "manual":
            return name, {"status": "manual", "reason": "手动节点无法远程采集（可改为被控端模式）"}
        if mode == "local":
            try:
                proc = subprocess.run(
                    [str(self.store.wgr_bin), "_status"],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    timeout=8,
                    check=False,
                )
                if proc.returncode == 0 and proc.stdout.strip():
                    p = parse_status_output(proc.stdout)
                    p["status"] = "online" if p["ok"] else "offline"
                    return name, p
            except Exception:
                pass
            return name, {"status": "offline", "reason": "本机采集失败"}

        if mode == "agent":
            key = nd.get("N_AGENT_KEY", "")
            if not key:
                return name, {"status": "offline", "reason": "缺少被控端接入密钥"}
            sfile = self.store.ctl / "serve" / "s" / agent_id(key)
            if not sfile.is_file():
                return name, {"status": "offline", "reason": "被控端尚未接入"}
            age = int(time.time() - sfile.stat().st_mtime)
            raw = sfile.read_bytes()
            plain = unseal_text(key, raw)
            if plain is None:
                return name, {"status": "offline", "reason": "上报数据签名校验失败"}
            if age > 120:
                return name, {"status": "offline", "reason": f"被控端已离线 ({age}s 未上报)", "stale_sec": age}
            p = parse_status_output(plain)
            p["status"] = "online" if p["ok"] else "offline"
            p["report_age"] = age
            return name, p

        # SSH mode
        host = nd.get("N_SSH_HOST", "")
        port = nd.get("N_SSH_PORT") or "22"
        user = nd.get("N_SSH_USER") or "root"
        if not host:
            return name, {"status": "offline", "reason": "未配置 SSH 地址"}
        cmd = [str(self.store.wgr_bin), "_status"]
        remote_cmd = " ".join(cmd) if user == "root" else f"sudo -n {self.store.wgr_bin} _status"
        ssh_cmd = ["ssh", *SSH_OPTS]
        jump = nd.get("N_SSH_JUMP", "")
        if jump and jump in nv and nv[jump].get("N_MODE") == "ssh" and nv[jump].get("N_SSH_HOST"):
            jd = nv[jump]
            jp = jd.get("N_SSH_PORT") or "22"
            ju = jd.get("N_SSH_USER") or "root"
            jh = jd["N_SSH_HOST"]
            ssh_cmd.extend(["-o", f"ProxyCommand=ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 -o LogLevel=ERROR -p {jp} {ju}@{jh} -W %h:%p"])
        ssh_cmd.extend(["-p", port, f"{user}@{host}", remote_cmd])
        try:
            proc = subprocess.run(
                ssh_cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                stdin=subprocess.DEVNULL,
                text=True,
                timeout=10,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                p = parse_status_output(proc.stdout)
                p["status"] = "online" if p["ok"] else "offline"
                return name, p
        except Exception:
            pass
        return name, {"status": "offline", "reason": "SSH 连接失败或未部署"}

    def _collect_real_sample(self) -> None:
        with self.store.lock:
            nv = self.store.load_nodes()
            cv = self.store.load_chains()
            errs = {c: self.store.chain_check(nv, ch) for c, ch in cv.items()}
            forwards = self.store.load_forwards()
            clients_map = {c: self.store.load_clients(c) for c in cv}

        now_f = time.time()
        now_i = int(now_f)
        node_raw: dict[str, dict[str, Any]] = {}
        if nv:
            with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, max(1, len(nv)))) as ex:
                futs = [ex.submit(self._poll_one_node, nv, n) for n in nv]
                for fut in concurrent.futures.as_completed(futs):
                    n, data = fut.result()
                    node_raw[n] = data

        self._assemble_snapshot(now_f, now_i, nv, cv, errs, forwards, clients_map, node_raw)

    def _assemble_snapshot(
        self,
        now_f: float,
        now_i: int,
        nv: dict[str, dict[str, str]],
        cv: dict[str, dict[str, str]],
        errs: dict[str, str],
        forwards: list[dict[str, Any]],
        clients_map: dict[str, list[dict[str, str]]],
        node_raw: dict[str, dict[str, Any]],
    ) -> None:
        nodes_tel: dict[str, dict[str, Any]] = {}
        for n, nd in nv.items():
            raw = node_raw.get(n, {"status": "offline"})
            online = raw.get("status") == "online"
            comps: list[dict[str, str]] = []
            if online:
                if "wgr0" in raw.get("ifaces", {}):
                    comps.append({"id": "wgr0", "label": "骨干WG", "state": raw["ifaces"]["wgr0"]})
                if "pt" in raw.get("svcs", {}):
                    comps.append({"id": "pt", "label": "WG-TCP", "state": raw["svcs"]["pt"]})
                if "wgc0" in raw.get("ifaces", {}):
                    comps.append({"id": "wgc0", "label": "落地WG", "state": raw["ifaces"]["wgc0"]})
                if "ss" in raw.get("svcs", {}):
                    comps.append({"id": "ss", "label": "SS2022", "state": raw["svcs"]["ss"]})
                if "snell" in raw.get("svcs", {}):
                    comps.append({"id": "snell", "label": f"Snell v{nd.get('N_SNELL_VER') or '5'}", "state": raw["svcs"]["snell"]})
                if raw.get("rules"):
                    comps.append({"id": "rules", "label": "转发规则", "state": "up" if raw["rules"] == "ok" else "down"})
            nodes_tel[n] = {
                "status": raw.get("status", "offline"),
                "reason": raw.get("reason", ""),
                "ver": raw.get("ver", ""),
                "uptime": raw.get("uptime", 0),
                "load": raw.get("load", 0.0),
                "mem": raw.get("mem", 0),
                "fwdon": raw.get("fwdon", 0),
                "bbr": raw.get("bbr", {}),
                "components": comps,
                "agent": raw.get("agent"),
                "report_age": raw.get("report_age"),
            }

        # Backbone tunnels
        tunnels_tel: list[dict[str, Any]] = []
        seen_pairs: set[tuple[str, str]] = set()
        tcp_pairs: set[tuple[str, str]] = set()
        for cname, ch in cv.items():
            if errs.get(cname):
                continue
            ns = ch["C_NODES"].split()
            hs = ch["C_HOPS"].split()
            for j, h in enumerate(hs):
                if h == "wg-tcp":
                    tcp_pairs.add((ns[j], ns[j + 1]))
                    tcp_pairs.add((ns[j + 1], ns[j]))
        for cname, ch in cv.items():
            if errs.get(cname):
                continue
            ns = ch["C_NODES"].split()
            hs = ch["C_HOPS"].split()
            for j, h in enumerate(hs):
                if h not in ("wg", "wg-tcp"):
                    continue
                a, b = ns[j], ns[j + 1]
                pair = (a, b) if a < b else (b, a)
                if pair in seen_pairs:
                    continue
                seen_pairs.add(pair)
                is_tcp = (a, b) in tcp_pairs
                obs, other = None, None
                if node_raw.get(a, {}).get("status") == "online":
                    obs, other = a, b
                elif node_raw.get(b, {}).get("status") == "online":
                    obs, other = b, a
                bb_b = f"{BB_NET}.{nv[b]['N_ID']}"
                bb_a = f"{BB_NET}.{nv[a]['N_ID']}"
                lat = node_raw.get(a, {}).get("pings", {}).get(bb_b)
                if lat is None:
                    lat = node_raw.get(b, {}).get("pings", {}).get(bb_a, -1)
                st = "unknown"
                hs_ts = 0
                rx = tx = 0
                ep = ""
                nnow = now_i
                if obs and other:
                    nnow = node_raw[obs].get("now", now_i)
                    peer = node_raw[obs].get("peers", {}).get("wgr0", {}).get(nv[other].get("N_WG_PUB", ""))
                    if peer:
                        hs_ts = peer["hs"]
                        rx = peer["rx"]
                        tx = peer["tx"]
                        ep = peer["ep"]
                    st = hs_state(hs_ts, nnow)
                up_bps, dn_bps = self._speed_of(f"tun:{pair[0]}:{pair[1]}", now_f, tx, rx)
                tunnels_tel.append({
                    "id": f"{a}-{b}",
                    "a": a,
                    "b": b,
                    "proto": "wg-tcp" if is_tcp else "wg",
                    "state": st,
                    "handshake_ago": max(0, nnow - hs_ts) if hs_ts > 0 else -1,
                    "tx_bytes": tx,
                    "rx_bytes": rx,
                    "up_bps": round(up_bps, 1),
                    "dn_bps": round(dn_bps, 1),
                    "rtt_ms": lat if lat is not None else -1,
                    "endpoint": ep,
                })

        # Chains
        chains_tel: dict[str, dict[str, Any]] = {}
        total_up_bps = 0.0
        total_dn_bps = 0.0
        total_up_bytes = 0
        total_dn_bytes = 0
        chain_rates_point: dict[str, list[float]] = {}

        for cname, ch in cv.items():
            ns = ch["C_NODES"].split()
            hs = ch["C_HOPS"].split()
            if not ns or errs.get(cname):
                chains_tel[cname] = {"valid": False, "error": errs.get(cname, "无效")}
                continue
            k = len(ns) - 1
            entry, exit_n = ns[0], ns[k]
            hop_stats: list[dict[str, Any]] = []
            e2e_rtt = 0
            e2e_ok = True
            for j in range(k):
                a, b = ns[j], ns[j + 1]
                ht = hs[j]
                ra = node_raw.get(a, {})
                rb = node_raw.get(b, {})
                if ht in ("wg", "wg-tcp"):
                    tgt = f"{BB_NET}.{nv[b]['N_ID']}"
                    lat = ra.get("pings", {}).get(tgt, -1)
                    peer = ra.get("peers", {}).get("wgr0", {}).get(nv[b].get("N_WG_PUB", ""))
                    nnow = ra.get("now", now_i)
                    if not peer:
                        peer = rb.get("peers", {}).get("wgr0", {}).get(nv[a].get("N_WG_PUB", ""))
                        nnow = rb.get("now", now_i)
                    stt = hs_state(peer["hs"] if peer else 0, nnow)
                elif ht == "direct-lan":
                    tgt = nv[b].get("N_LAN", "")
                    lat = ra.get("pings", {}).get(tgt, -1)
                    stt = "good" if (ra.get("status") == "online" and rb.get("status") == "online") else "unknown"
                else:
                    tgt = nv[b].get("N_PUB", "")
                    lat = ra.get("pings", {}).get(tgt, -1)
                    stt = "good" if (ra.get("status") == "online" and rb.get("status") == "online") else "unknown"
                if lat is not None and lat >= 0:
                    e2e_rtt += lat
                else:
                    e2e_ok = False
                hop_stats.append({"from": a, "to": b, "type": ht, "rtt_ms": lat if lat is not None else -1, "state": stt})

            up_b = dn_b = 0
            has_traffic = False
            eraw = node_raw.get(entry, {})
            xraw = node_raw.get(exit_n, {})
            if k > 0 and f"chain:{cname}" in eraw.get("fwds", {}):
                f = eraw["fwds"][f"chain:{cname}"]
                up_b, dn_b = f["up"], f["dn"]
                has_traffic = True
            elif ch["C_SVC"] in ("wg", "wgtcp") and xraw.get("status") == "online":
                has_traffic = True
                for cl in clients_map.get(cname, []):
                    p = xraw.get("peers", {}).get("wgc0", {}).get(cl["K_PUB"])
                    if p:
                        up_b += p["rx"]
                        dn_b += p["tx"]

            up_bps, dn_bps = self._speed_of(f"chain:{cname}", now_f, up_b, dn_b) if has_traffic else (0.0, 0.0)
            total_up_bps += up_bps
            total_dn_bps += dn_bps
            total_up_bytes += up_b
            total_dn_bytes += dn_b
            chain_rates_point[cname] = [round(up_bps, 1), round(dn_bps, 1)]

            client_states: list[dict[str, Any]] = []
            if ch["C_SVC"] in ("wg", "wgtcp"):
                xnow = xraw.get("now", now_i)
                for cl in clients_map.get(cname, []):
                    p = xraw.get("peers", {}).get("wgc0", {}).get(cl["K_PUB"])
                    hsv = p["hs"] if p else 0
                    client_states.append({
                        "name": cl["K_NAME"],
                        "ip": cl["K_IP"],
                        "state": hs_state(hsv, xnow) if xraw.get("status") == "online" else "unknown",
                        "handshake_ago": max(0, xnow - hsv) if hsv > 0 else -1,
                        "up_bytes": p["rx"] if p else 0,
                        "dn_bytes": p["tx"] if p else 0,
                    })

            exit_svc_state = "unknown"
            if xraw.get("status") == "online":
                if ch["C_SVC"] == "wg":
                    exit_svc_state = xraw.get("ifaces", {}).get("wgc0", "unknown")
                elif ch["C_SVC"] == "wgtcp":
                    pt_s = xraw.get("pt", {}).get("wgp1", {}).get("state", "unknown")
                    wgc_s = xraw.get("ifaces", {}).get("wgc0", "unknown")
                    exit_svc_state = "up" if (pt_s == "up" and wgc_s == "up") else "down"
                elif ch["C_SVC"] == "ss":
                    exit_svc_state = xraw.get("svcs", {}).get("ss", "unknown")
                elif ch["C_SVC"] == "snell":
                    exit_svc_state = xraw.get("svcs", {}).get("snell", "unknown")

            chains_tel[cname] = {
                "valid": True,
                "hops": hop_stats,
                "e2e_rtt_ms": e2e_rtt if (e2e_ok and k > 0) else -1,
                "up_bytes": up_b,
                "dn_bytes": dn_b,
                "up_bps": round(up_bps, 1),
                "dn_bps": round(dn_bps, 1),
                "exit_svc_state": exit_svc_state,
                "clients": client_states,
                "healthy": exit_svc_state == "up" and all(h["state"] != "dead" for h in hop_stats),
            }

        # Forwards
        fwds_tel: dict[str, dict[str, Any]] = {}
        for fw in forwards:
            fkey = f"{fw['node']}:{fw['listen_port']}"
            nraw = node_raw.get(fw["node"], {})
            cnt = nraw.get("fwds", {}).get(f"fwd:{fw['name']}", {"up": 0, "dn": 0})
            up_bps, dn_bps = self._speed_of(f"fwd:{fkey}", now_f, cnt["up"], cnt["dn"])
            total_up_bps += up_bps
            total_dn_bps += dn_bps
            total_up_bytes += cnt["up"]
            total_dn_bytes += cnt["dn"]
            fwds_tel[fkey] = {
                "up_bytes": cnt["up"],
                "dn_bytes": cnt["dn"],
                "up_bps": round(up_bps, 1),
                "dn_bps": round(dn_bps, 1),
            }

        point = {
            "ts": now_i,
            "up_bps": round(total_up_bps, 1),
            "dn_bps": round(total_dn_bps, 1),
            "chains": chain_rates_point,
        }
        with self.lock:
            self.history.append(point)
            self.latest = {
                "ts": now_i,
                "summary": {
                    "nodes_total": len(nv),
                    "nodes_online": sum(1 for d in nodes_tel.values() if d["status"] == "online"),
                    "chains_total": len(cv),
                    "chains_healthy": sum(1 for d in chains_tel.values() if d.get("healthy")),
                    "tunnels_total": len(tunnels_tel),
                    "tunnels_up": sum(1 for t in tunnels_tel if t["state"] == "good"),
                    "up_bps": round(total_up_bps, 1),
                    "dn_bps": round(total_dn_bps, 1),
                    "up_bytes": total_up_bytes,
                    "dn_bytes": total_dn_bytes,
                },
                "nodes": nodes_tel,
                "tunnels": tunnels_tel,
                "chains": chains_tel,
                "forwards": fwds_tel,
            }

    # ---- Demo Telemetry Generator ----

    def _seed_demo_history(self) -> None:
        now = time.time()
        # Generate 240 historical points (every 3s = 12 minutes of realistic curves)
        for idx in range(240, 0, -1):
            t = now - idx * 3.0
            self._collect_demo_sample(t, dt=3.0)

    def _collect_demo_sample(self, now_f: float, dt: float = 2.0) -> None:
        with self.store.lock:
            nv = self.store.load_nodes()
            cv = self.store.load_chains()
            errs = {c: self.store.chain_check(nv, ch) for c, ch in cv.items()}
            forwards = self.store.load_forwards()
            clients_map = {c: self.store.load_clients(c) for c in cv}

        self._demo_tick += 1
        t = self._demo_tick
        now_i = int(now_f)

        # Smooth multi-harmonic traffic patterns (looks like genuine streaming + browsing + burst activity)
        base_profiles = {
            "hk_snell": (18_500_000, 148_000_000, 0.0),
            "jp_ss": (11_200_000, 86_000_000, 1.4),
            "hk_wg": (6_800_000, 42_000_000, 2.7),
            "hk_wgtcp": (9_400_000, 64_000_000, 4.1),
        }

        node_raw: dict[str, dict[str, Any]] = {}
        bbr_demo = {
            "cn": {"cca": "bbr", "qdisc": "fq", "profile": "highspeed", "ver": "bbr1", "kernel": "6.8.0-49-generic", "mem_mb": 4096, "cpus": 4},
            "ix": {"cca": "bbr", "qdisc": "fq", "profile": "auto", "ver": "bbr1", "kernel": "6.6.15-amd64", "mem_mb": 2048, "cpus": 2},
            "hk": {"cca": "bbr", "qdisc": "cake", "profile": "cake", "ver": "bbr3", "kernel": "6.11.4-xanmod1", "mem_mb": 4096, "cpus": 4},
            "jp": {"cca": "bbr", "qdisc": "fq", "profile": "balanced", "ver": "bbr1", "kernel": "6.8.0-45-generic", "mem_mb": 2048, "cpus": 2},
        }
        for idx, (n, nd) in enumerate(nv.items()):
            load = round(0.18 + 0.14 * math.sin(t * 0.05 + idx) + 0.05 * math.cos(t * 0.17 + idx * 2), 2)
            mem = int(26 + idx * 7 + 3 * math.sin(t * 0.03 + idx))
            ifaces = {}
            svcs = {}
            pt = {}
            if nd["N_WG"] == "1":
                ifaces["wgr0"] = "up"
            if nd["N_WG_TCP"] == "1" or nd["N_EXIT_WGTCP"] == "1":
                svcs["pt"] = "up"
                if nd["N_EXIT_WGTCP"] == "1":
                    pt["wgp1"] = {"state": "up", "role": "server"}
            if nd["N_EXIT_WG"] == "1" or nd["N_EXIT_WGTCP"] == "1":
                ifaces["wgc0"] = "up"
            if nd["N_EXIT_SS"] == "1":
                svcs["ss"] = "up"
            if nd["N_EXIT_SNELL"] == "1":
                svcs["snell"] = "up"
            bbr = dict(bbr_demo.get(n, {"cca": "bbr", "qdisc": "fq", "profile": nd.get("N_BBR_PROFILE") or "auto", "ver": "bbr1", "kernel": "6.8.0-generic", "mem_mb": 2048, "cpus": 2}))
            if nd.get("N_BBR_PROFILE"):
                bbr["profile"] = nd["N_BBR_PROFILE"]
            node_raw[n] = {
                "status": "online",
                "ok": True,
                "hostname": n,
                "ver": VERSION,
                "uptime": 86400 * (14 + idx * 9) + t * 2,
                "load": max(0.04, load),
                "mem": max(12, min(88, mem)),
                "now": now_i,
                "fwdon": 1,
                "bbr": bbr,
                "ifaces": ifaces,
                "pt": pt,
                "svcs": svcs,
                "rules": "ok",
                "peers": {"wgr0": {}, "wgc0": {}},
                "fwds": {},
                "pings": {},
            }

        # Populate realistic latencies & tunnel counters
        rtt_table = {
            ("cn", "ix"): 4, ("ix", "hk"): 8, ("cn", "hk"): 32, ("cn", "jp"): 58, ("ix", "jp"): 44,
        }
        for cname, ch in cv.items():
            if errs.get(cname):
                continue
            ns = ch["C_NODES"].split()
            hs = ch["C_HOPS"].split()
            up_base, dn_base, phase = base_profiles.get(cname, (5_000_000, 32_000_000, hash(cname) % 6))
            wave = 0.62 + 0.34 * math.sin(t * 0.045 + phase) + 0.16 * math.sin(t * 0.13 + phase * 1.7)
            burst = 1.45 if ((t + int(phase * 10)) % 47 in (0, 1, 2)) else 1.0
            jitter = 0.92 + 0.16 * math.sin(t * 0.37 + phase * 3.1)
            up_bps = max(350_000, up_base * wave * burst * jitter)
            dn_bps = max(1_200_000, dn_base * wave * burst * jitter)
            acc = self._demo_chain_bytes.setdefault(cname, [int(up_base * 680), int(dn_base * 920)])
            acc[0] += int(up_bps * dt / 8.0)
            acc[1] += int(dn_bps * dt / 8.0)

            entry, exit_n = ns[0], ns[-1]
            if len(ns) > 1 and entry in node_raw:
                node_raw[entry]["fwds"][f"chain:{cname}"] = {"up": acc[0], "dn": acc[1]}
            if ch["C_SVC"] in ("wg", "wgtcp") and exit_n in node_raw:
                cls = clients_map.get(cname, [])
                for cidx, cl in enumerate(cls):
                    share = 0.65 if cidx == 0 else (0.35 / max(1, len(cls) - 1))
                    hs_offset = (12 + cidx * 27 + (t * 2) % 45) if cidx < 2 else 310
                    node_raw[exit_n]["peers"]["wgc0"][cl["K_PUB"]] = {
                        "hs": now_i - hs_offset,
                        "rx": int(acc[0] * share),
                        "tx": int(acc[1] * share),
                        "ep": f"10.66.0.{nv[entry]['N_ID']}:{31000 + cidx}",
                    }

            for j in range(len(hs)):
                a, b, ht = ns[j], ns[j + 1], hs[j]
                base_r = rtt_table.get((a, b), rtt_table.get((b, a), 24))
                r_ms = max(1, int(round(base_r + 1.5 * math.sin(t * 0.11 + j + phase))))
                if ht in ("wg", "wg-tcp"):
                    bb_b = f"{BB_NET}.{nv[b]['N_ID']}"
                    node_raw[a]["pings"][bb_b] = r_ms
                    tkey = f"{min(a, b)}-{max(a, b)}"
                    tacc = self._demo_tunnel_bytes.setdefault(tkey, [int(acc[0] * 1.15), int(acc[1] * 1.15)])
                    tacc[0] += int(up_bps * dt / 8.0)
                    tacc[1] += int(dn_bps * dt / 8.0)
                    node_raw[a]["peers"]["wgr0"][nv[b]["N_WG_PUB"]] = {
                        "hs": now_i - (8 + (t * 2) % 38),
                        "rx": tacc[1],
                        "tx": tacc[0],
                        "ep": f"{nv[b].get('N_PUB') or nv[b].get('N_LAN') or '127.0.0.1'}:{nv[b].get('N_WG_PORT') or '51820'}",
                    }
                elif ht == "direct-lan" and nv[b].get("N_LAN"):
                    node_raw[a]["pings"][nv[b]["N_LAN"]] = r_ms
                elif nv[b].get("N_PUB"):
                    node_raw[a]["pings"][nv[b]["N_PUB"]] = r_ms

        for idx, fw in enumerate(forwards):
            fkey = f"{fw['node']}:{fw['listen_port']}"
            facc = self._demo_fwd_bytes.setdefault(fkey, [420_000_000 + idx * 95_000_000, 1_850_000_000 + idx * 310_000_000])
            w = 0.65 + 0.35 * math.sin(t * 0.08 + idx * 1.9)
            facc[0] += int(2_400_000 * w * dt / 8.0)
            facc[1] += int(14_000_000 * w * dt / 8.0)
            if fw["node"] in node_raw:
                node_raw[fw["node"]]["fwds"][f"fwd:{fw['name']}"] = {"up": facc[0], "dn": facc[1]}

        self._assemble_snapshot(now_f, now_i, nv, cv, errs, forwards, clients_map, node_raw)

    def get_telemetry(self, window_sec: int = 600, scope: str = "all") -> dict[str, Any]:
        self.touch()
        window_sec = max(60, min(3600, window_sec))
        cutoff = int(time.time()) - window_sec
        with self.lock:
            series: list[dict[str, Any]] = []
            chain_name = scope[6:] if scope.startswith("chain:") else ""
            for pt in self.history:
                if pt["ts"] < cutoff:
                    continue
                if chain_name:
                    pair = pt["chains"].get(chain_name, [0.0, 0.0])
                    series.append({"ts": pt["ts"], "up_bps": pair[0], "dn_bps": pair[1]})
                else:
                    series.append({"ts": pt["ts"], "up_bps": pt["up_bps"], "dn_bps": pt["dn_bps"]})
            return {
                "latest": self.latest,
                "series": series,
                "window": window_sec,
                "scope": scope,
            }


# ============================================================
#  Async Job Manager (deploy, test, check, BBR studio)
# ============================================================

class JobManager:
    def __init__(self, store: WgrStore):
        self.store = store
        self.lock = threading.RLock()
        self.jobs: dict[str, dict[str, Any]] = {}
        self.order: collections.deque[str] = collections.deque(maxlen=40)

    def start_job(self, kind: str, params: dict[str, Any]) -> dict[str, Any]:
        jid = secrets.token_hex(6)
        title, cmd = self._build_command(kind, params)
        job = {
            "id": jid,
            "kind": kind,
            "title": title,
            "status": "running",
            "returncode": None,
            "started_at": int(time.time()),
            "finished_at": None,
            "output": [],
        }
        with self.lock:
            self.jobs[jid] = job
            self.order.appendleft(jid)
            while len(self.jobs) > 40:
                oldest = [k for k in self.jobs if k not in self.order]
                for k in oldest:
                    self.jobs.pop(k, None)
        t = threading.Thread(target=self._run_job, args=(jid, kind, params, cmd), daemon=True)
        t.start()
        return self.get_job(jid)

    def _build_command(self, kind: str, params: dict[str, Any]) -> tuple[str, list[str]]:
        wgr = str(self.store.wgr_bin)
        nv = self.store.load_nodes()
        if kind == "deploy":
            node = sanitize_val(params.get("node", ""))
            if node:
                if node not in nv:
                    raise ValueError(f"节点 {node} 不存在")
                return f"同步部署节点 {node}", [wgr, "deploy", node]
            return "一键同步部署全部节点", [wgr, "deploy"]
        if kind == "test":
            return "全链路实测与故障诊断", [wgr, "test"]
        if kind == "node_check":
            node = sanitize_val(params.get("node", ""))
            if node not in nv:
                raise ValueError(f"节点 {node} 不存在")
            return f"节点 {node} 自检与深度诊断", ["__node_check__", node]
        if kind == "bbr_apply":
            target = sanitize_val(params.get("target", "all"))
            if target != "all" and target not in nv:
                raise ValueError(f"节点 {target} 不存在")
            profile = sanitize_val(params.get("profile", "auto"))
            if profile not in VALID_BBR_PROFILES:
                raise ValueError("不支持的 BBR 方案")
            rtt = sanitize_val(params.get("rtt", "60"))
            bw = sanitize_val(params.get("bw", "500"))
            cca = sanitize_val(params.get("cca", "bbr"))
            qdisc = sanitize_val(params.get("qdisc", ""))
            if not rtt.isdigit() or not (1 <= int(rtt) <= 2000):
                raise ValueError("RTT 需在 1-2000 ms 之间")
            if not bw.isdigit() or not (10 <= int(bw) <= 100000):
                raise ValueError("带宽需在 10-100000 Mbps 之间")
            if cca not in VALID_BBR_CCAS:
                raise ValueError("不支持的拥塞控制算法")
            if qdisc not in VALID_BBR_QDISCS:
                raise ValueError("不支持的队列算法")
            args = [wgr, "bbr", "profile", target, profile, rtt, bw, cca]
            if qdisc:
                args.append(qdisc)
            return f"应用 BBR 方案 ({profile}) → {target}", args
        if kind == "bbr_bench":
            node_a = sanitize_val(params.get("node_a", ""))
            node_b = sanitize_val(params.get("node_b", "--public"))
            if node_a not in nv:
                raise ValueError(f"主测节点 {node_a} 不存在")
            if node_b != "--public" and (node_b not in nv or node_b == node_a):
                raise ValueError("对端节点无效")
            lbl = "公网基准" if node_b == "--public" else node_b
            return f"BBR 实测优选 ({node_a} ⇄ {lbl})", [wgr, "bbr", "bench", node_a, node_b]
        if kind == "bbr_rollback":
            target = sanitize_val(params.get("target", "all"))
            if target != "all" and target not in nv:
                raise ValueError(f"节点 {target} 不存在")
            return f"回滚 BBR 参数 → {target}", [wgr, "bbr", "rollback", target]
        raise ValueError(f"不支持的任务类型: {kind}")

    def _append(self, jid: str, line: str) -> None:
        with self.lock:
            if jid in self.jobs:
                self.jobs[jid]["output"].append(line)

    def _finish(self, jid: str, rc: int) -> None:
        with self.lock:
            if jid in self.jobs:
                self.jobs[jid]["returncode"] = rc
                self.jobs[jid]["status"] = "succeeded" if rc == 0 else "failed"
                self.jobs[jid]["finished_at"] = int(time.time())

    def _run_job(self, jid: str, kind: str, params: dict[str, Any], cmd: list[str]) -> None:
        if self.store.demo:
            self._run_demo_job(jid, kind, params)
            return
        try:
            env = os.environ.copy()
            env["NO_COLOR"] = "1"
            if cmd and cmd[0] == "__node_check__":
                node = cmd[1]
                nv = self.store.load_nodes()
                nd = nv[node]
                if nd["N_MODE"] == "local":
                    real_cmd = [str(self.store.wgr_bin), "check"]
                    real_cmd2 = [str(self.store.wgr_bin), "_diag"]
                    rc = self._stream_cmd(jid, real_cmd, env)
                    self._append(jid, "")
                    self._stream_cmd(jid, real_cmd2, env)
                    self._finish(jid, rc)
                    return
                elif nd["N_MODE"] == "ssh":
                    host, port, user = nd["N_SSH_HOST"], nd.get("N_SSH_PORT") or "22", nd.get("N_SSH_USER") or "root"
                    rcmd = f"{self.store.wgr_bin} check; echo; {self.store.wgr_bin} _diag"
                    if user != "root":
                        rcmd = f"sudo -n bash -c '{rcmd}'"
                    ssh_cmd = ["ssh", *SSH_OPTS, "-p", port, f"{user}@{host}", rcmd]
                    rc = self._stream_cmd(jid, ssh_cmd, env)
                    self._finish(jid, rc)
                    return
                else:
                    self._append(jid, f"[i] 节点 {node} 为 {nd['N_MODE']} 模式，请在该机器直接执行: wgr check")
                    self._finish(jid, 0)
                    return

            rc = self._stream_cmd(jid, cmd, env)
            if kind == "deploy":
                dirty_p = self.store.ctl / "state" / "dirty"
                dirty_m = dirty_p.stat().st_mtime if dirty_p.is_file() else 0.0
                target_n = sanitize_val(params.get("node", ""))
                if rc == 0 and target_n:
                    hf = self.store.ctl / "state" / f"{target_n}.hash"
                    if hf.is_file():
                        t = max(time.time(), dirty_m + 0.05)
                        try:
                            os.utime(hf, (t, t))
                        except OSError:
                            pass
                elif rc == 0 and not target_n:
                    self.store.clear_dirty()
                self.store.invalidate_sync_cache()
            self._finish(jid, rc)
        except Exception as exc:
            self._append(jid, f"[✗] 执行异常: {exc}")
            self._finish(jid, 1)

    def _stream_cmd(self, jid: str, cmd: list[str], env: dict[str, str]) -> int:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            stdin=subprocess.DEVNULL,
            text=True,
            bufsize=1,
            env=env,
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            self._append(jid, line.rstrip("\r\n"))
        return proc.wait()

    def _run_demo_job(self, jid: str, kind: str, params: dict[str, Any]) -> None:
        nv = self.store.load_nodes()
        cv = self.store.load_chains()
        lines: list[str] = []
        if kind == "deploy":
            target = sanitize_val(params.get("node", ""))
            targets = [target] if target else list(nv.keys())
            lines.append("━━━ 开始编译并同步节点配置（演示模式） ━━━")
            for n in targets:
                mode = nv[n]["N_MODE"]
                lines.append(f"[i] 编译节点 {n} 配置包（模式: {mode}）...")
                lines.append(f"    生成 wgr0.conf / phantun.list / forwards / ports ...")
                lines.append(f"[✓] 节点 {n} 已同步并重启生效（bundle hash: {secrets.token_hex(6)}）")
            lines.append("[✓] 已刷新 Surge / URI / Base64 导出文件")
            for ln in lines:
                self._append(jid, ln)
                time.sleep(0.28)
            dirty_p = self.store.ctl / "state" / "dirty"
            dirty_m = dirty_p.stat().st_mtime if dirty_p.is_file() else 0.0
            t = max(time.time(), dirty_m + 0.05)
            for n in targets:
                hf = self.store.ctl / "state" / f"{n}.hash"
                hf.write_text(secrets.token_hex(6), encoding="utf-8")
                try:
                    os.utime(hf, (t, t))
                except OSError:
                    pass
            if not target:
                self.store.clear_dirty()
            self.store.invalidate_sync_cache()
            self._finish(jid, 0)
            return

        if kind == "test":
            lines = [
                "━━━ 全链路实测与端到端诊断（演示模式） ━━━",
                "[i] 第 1 阶段：验证全部节点 WireGuard 骨干隧道与 WG-TCP 伪装服务...",
                "[✓] 节点 cn ⇄ ix  IX内网直转  RTT 4ms  丢包 0%",
                "[✓] 节点 ix ⇄ hk  WG-TCP (FakeTCP) 握手 14秒前  RTT 8ms  wgp0: UP",
                "[✓] 节点 cn ⇄ jp  WG-TCP (FakeTCP) 握手 19秒前  RTT 58ms  wgp0: UP",
                "[✓] 节点 cn ⇄ hk  WireGuard 骨干 握手 11秒前  RTT 32ms  wgr0: UP",
                "",
                "[i] 第 2 阶段：逐条链路端到端连通性验证...",
            ]
            for cname, ch in cv.items():
                lines.append(f"[✓] 链路「{self.store.proxy_name(ch)}」[{ch['C_SVC'].upper()}] 入口 {self.store.chain_host(nv, ch)}:{self.store.chain_port(nv, ch)} → 落地出口正常")
            lines.append("")
            lines.append("[✓] 全部检查通过，无配置告警。")
            for ln in lines:
                self._append(jid, ln)
                time.sleep(0.22)
            self._finish(jid, 0)
            return

        if kind == "node_check":
            node = sanitize_val(params.get("node", ""))
            nd = nv.get(node, {})
            lines = [
                f"━━━ 节点 {node} 自检报告（演示模式） ━━━",
                f"[✓] 内核 IPv4 转发 net.ipv4.ip_forward = 1",
                f"[✓] 防火墙规则 WGR_PRE / WGR_FWD / WGR_POST 已加载",
                f"[✓] WireGuard 接口 wgr0 UP (MTU {nd.get('N_MTU') or '1380'}, 端口 {nd.get('N_WG_PORT') or '51820'})",
                f"[✓] Phantun FakeTCP 伪装服务活跃 (conntrack tcp_be_liberal = 1)",
                f"[✓] BBR 拥塞控制生效: profile={nd.get('N_BBR_PROFILE') or 'auto'}",
                f"[✓] 本节点无错误项。",
            ]
            for ln in lines:
                self._append(jid, ln)
                time.sleep(0.2)
            self._finish(jid, 0)
            return

        if kind == "bbr_apply":
            target = sanitize_val(params.get("target", "all"))
            prof = sanitize_val(params.get("profile", "auto"))
            rtt = sanitize_val(params.get("rtt", "60"))
            bw = sanitize_val(params.get("bw", "500"))
            cca = sanitize_val(params.get("cca", "bbr"))
            qd = sanitize_val(params.get("qdisc", "")) or ("cake" if prof == "cake" else ("fq_codel" if prof == "fq_codel" else "fq"))
            targets = list(nv.keys()) if target == "all" else [target]
            bdp_mb = max(4, min(64, int(round(int(bw) * int(rtt) / 8000.0 * 3.0))))
            lines = [f"━━━ BBR 智能调优下发（方案: {prof} · RTT {rtt}ms · 带宽 {bw}Mbps · 目标缓冲 {bdp_mb}MB） ━━━"]
            for n in targets:
                lines.append(f"[i] 计算 {n} BDP 窗口与内核参数 -> CCA={cca}, qdisc={qd}, rmem/wmem={bdp_mb}MB...")
                lines.append(f"[✓] {n} 已写入 /etc/sysctl.d/99-zz-wgrelay-bbr.conf 并实时应用")
                with self.store.lock:
                    d = self.store.load_nodes()[n]
                    d["N_BBR_PROFILE"] = prof
                    d["N_BBR_RTT"] = rtt
                    d["N_BBR_BW"] = bw
                    d["N_BBR_CCA"] = cca
                    d["N_BBR_QDISC"] = qd
                    write_kv_file(self.store.ctl / "nodes" / f"{n}.env", NODE_KEYS, d)
            for ln in lines:
                self._append(jid, ln)
                time.sleep(0.25)
            self._finish(jid, 0)
            return

        if kind == "bbr_bench":
            node_a = sanitize_val(params.get("node_a", "cn"))
            node_b = sanitize_val(params.get("node_b", "hk"))
            lbl = "公网基准" if node_b == "--public" else node_b
            lines = [
                f"━━━ BBR 多方案上下行双向实测优选：{node_a} ⇄ {lbl}（演示模式） ━━━",
                "[i] 第 1 步：探测当前内核版本、RTT 基线与可用队列调度算法 (fq / fq_codel / cake)...",
                "[i] 基线 RTT = 32ms · 开启临时测速端口 37891（测完自动关闭）",
                "",
                "  方案             上行 Mbps    下行 Mbps    RTT     重传    综合得分",
                "  ──────────────────────────────────────────────────────────────────",
                "  balanced (fq)      412.4        628.1     32ms     14       514.2",
                "  highspeed (fq)     486.8        792.6     34ms     28       624.8",
                "  cake (bbr+cake)    518.2        841.5     31ms      3       671.4  ◀ 最优",
                "  fq_codel           451.0        735.2     32ms      9       586.1",
                "",
                f"[✓] 自动锁定综合最优方案: cake (bbr + cake) 并持久化到 {node_a}",
                "[✓] 临时测速端口 37891 已清理关闭。",
            ]
            for ln in lines:
                self._append(jid, ln)
                time.sleep(0.28)
            self._finish(jid, 0)
            return

        if kind == "bbr_rollback":
            target = sanitize_val(params.get("target", "all"))
            targets = list(nv.keys()) if target == "all" else [target]
            for n in targets:
                self._append(jid, f"[✓] 节点 {n} 已恢复原始 sysctl 网络参数并清理 99-zz-wgrelay-bbr.conf")
                with self.store.lock:
                    d = self.store.load_nodes()[n]
                    for k in ("N_BBR_PROFILE", "N_BBR_RTT", "N_BBR_BW", "N_BBR_CCA", "N_BBR_QDISC"):
                        d[k] = ""
                    write_kv_file(self.store.ctl / "nodes" / f"{n}.env", NODE_KEYS, d)
                time.sleep(0.2)
            self._finish(jid, 0)
            return

        self._finish(jid, 0)

    def list_jobs(self) -> list[dict[str, Any]]:
        with self.lock:
            return [
                {k: v for k, v in self.jobs[jid].items() if k != "output"} | {"lines": len(self.jobs[jid]["output"])}
                for jid in self.order
                if jid in self.jobs
            ]

    def get_job(self, jid: str) -> dict[str, Any] | None:
        with self.lock:
            j = self.jobs.get(jid)
            if not j:
                return None
            return dict(j) | {"output": list(j["output"])}


# ============================================================
#  Auth, Session & Brute-Force Guard
# ============================================================

class AuthManager:
    SESSION_TTL = 12 * 3600
    MAX_FAILS = 5
    LOCK_WINDOW = 300

    def __init__(self, env_path: Path, demo: bool = False):
        self.env_path = env_path
        self.demo = demo
        self.lock = threading.RLock()
        self._fails: dict[str, list[float]] = {}
        self._locked_until: dict[str, float] = {}
        self.pass_hash = ""
        self.secret = ""
        self._load_or_init()

    def _load_or_init(self) -> None:
        if self.demo:
            self.pass_hash = hash_password("demo", iterations=50000)
            self.secret = secrets.token_hex(32)
            return
        kv = read_kv_file(self.env_path)
        self.pass_hash = kv.get("WEB_PASS_HASH", "")
        self.secret = kv.get("WEB_SECRET", "")
        changed = False
        if not self.secret:
            self.secret = secrets.token_hex(32)
            changed = True
        if not self.pass_hash:
            # Generate a strong initial password if server started directly without setup
            init_pw = secrets.token_urlsafe(12)
            self.pass_hash = hash_password(init_pw)
            changed = True
            print(f"[wgr-web] 未发现 web.env，已自动生成初始登录密码: {init_pw}", file=sys.stderr, flush=True)
        if changed:
            kv["WEB_PASS_HASH"] = self.pass_hash
            kv["WEB_SECRET"] = self.secret
            self.env_path.parent.mkdir(parents=True, exist_ok=True)
            lines = [f"{k}='{sanitize_val(v)}'\n" for k, v in kv.items()]
            tmp = self.env_path.with_suffix(".env.tmp")
            tmp.write_text("".join(lines), encoding="utf-8")
            os.chmod(tmp, 0o600)
            os.replace(tmp, self.env_path)

    def check_lockout(self, ip: str) -> int:
        with self.lock:
            until = self._locked_until.get(ip, 0.0)
            rem = int(until - time.time())
            return rem if rem > 0 else 0

    def record_fail(self, ip: str) -> None:
        now = time.time()
        with self.lock:
            arr = [t for t in self._fails.get(ip, []) if now - t < self.LOCK_WINDOW]
            arr.append(now)
            self._fails[ip] = arr
            if len(arr) >= self.MAX_FAILS:
                self._locked_until[ip] = now + self.LOCK_WINDOW
                self._fails[ip] = []

    def clear_fails(self, ip: str) -> None:
        with self.lock:
            self._fails.pop(ip, None)
            self._locked_until.pop(ip, None)

    def authenticate(self, ip: str, password: str) -> tuple[bool, int]:
        rem = self.check_lockout(ip)
        if rem > 0:
            return False, rem
        if verify_password(password, self.pass_hash):
            self.clear_fails(ip)
            return True, 0
        self.record_fail(ip)
        return False, self.check_lockout(ip)

    def change_password(self, old_pw: str, new_pw: str) -> None:
        if len(new_pw) < 8:
            raise ValueError("新密码长度至少 8 位")
        if not verify_password(old_pw, self.pass_hash):
            raise ValueError("当前密码不正确")
        new_hash = hash_password(new_pw)
        with self.lock:
            self.pass_hash = new_hash
            if not self.demo:
                kv = read_kv_file(self.env_path)
                kv["WEB_PASS_HASH"] = new_hash
                kv["WEB_SECRET"] = self.secret
                lines = [f"{k}='{sanitize_val(v)}'\n" for k, v in kv.items()]
                tmp = self.env_path.with_suffix(".env.tmp")
                tmp.write_text("".join(lines), encoding="utf-8")
                os.chmod(tmp, 0o600)
                os.replace(tmp, self.env_path)

    def issue_session(self) -> tuple[str, str]:
        exp = int(time.time()) + self.SESSION_TTL
        nonce = secrets.token_hex(12)
        csrf = secrets.token_hex(16)
        payload = f"{exp}.{nonce}.{csrf}"
        sig = hmac.new(self.secret.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256).hexdigest()
        return f"{payload}.{sig}", csrf

    def verify_session(self, token: str) -> str | None:
        if not token:
            return None
        try:
            exp_s, nonce, csrf, sig = token.split(".", 3)
            if int(exp_s) < int(time.time()):
                return None
            payload = f"{exp_s}.{nonce}.{csrf}"
            expect = hmac.new(self.secret.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256).hexdigest()
            if not hmac.compare_digest(expect, sig):
                return None
            return csrf
        except Exception:
            return None


# ============================================================
#  Demo Dataset Seeder
# ============================================================

def create_demo_ctl() -> Path:
    root = Path(tempfile.mkdtemp(prefix="wgr-demo-"))
    store = WgrStore(root, Path("/usr/local/bin/wgr"), demo=True)

    # 4 realistic nodes
    store.create_or_update_node({
        "name": "cn", "mode": "local", "pub": "120.79.42.18", "lan": "10.18.0.10",
        "wg": True, "wg_port": "51820", "wg_tcp": True, "wg_tcp_port": "51822", "mtu": "1380",
    })
    store.create_or_update_node({
        "name": "ix", "mode": "agent", "pub": "", "lan": "10.18.0.25", "relay_via": "cn",
        "wg": True, "wg_port": "51820", "wg_tcp": True, "wg_tcp_port": "51822", "mtu": "1380",
    })
    store.create_or_update_node({
        "name": "hk", "mode": "ssh", "ssh_host": "45.142.198.61", "ssh_port": "22", "ssh_user": "root",
        "pub": "45.142.198.61", "lan": "",
        "wg": True, "wg_port": "51820", "wg_tcp": True, "wg_tcp_port": "51822", "mtu": "1380",
        "exit_snell": True, "snell_port": "44380", "snell_ver": "5",
        "exit_wg": True, "exit_wg_port": "51821",
        "exit_wgtcp": True, "exit_wgtcp_port": "51823",
    })
    store.create_or_update_node({
        "name": "jp", "mode": "agent", "pub": "103.219.164.88", "lan": "",
        "wg": True, "wg_port": "51820", "wg_tcp": True, "wg_tcp_port": "51822", "mtu": "1380",
        "exit_ss": True, "ss_port": "39210", "ss_method": "2022-blake3-aes-128-gcm",
        "exit_snell": True, "snell_port": "48100", "snell_ver": "6", "snell_mode": "default",
    })

    # Populate BBR profiles
    for n, prof, rtt, bw, qd in [
        ("cn", "highspeed", "32", "1000", "fq"),
        ("ix", "auto", "8", "1000", "fq"),
        ("hk", "cake", "32", "1000", "cake"),
        ("jp", "balanced", "58", "500", "fq"),
    ]:
        d = store.load_nodes()[n]
        d["N_BBR_PROFILE"] = prof
        d["N_BBR_RTT"] = rtt
        d["N_BBR_BW"] = bw
        d["N_BBR_CCA"] = "bbr"
        d["N_BBR_QDISC"] = qd
        write_kv_file(root / "nodes" / f"{n}.env", NODE_KEYS, d)
        (root / "state" / f"{n}.hash").write_text(secrets.token_hex(6), encoding="utf-8")

    # Server env
    write_kv_file(root / "server.env", ["SRV_HOST", "SRV_PORT"], {"SRV_HOST": "120.79.42.18", "SRV_PORT": "37820"})

    # 4 chains covering all protocols & hop types
    store.create_or_update_chain({
        "name": "hk_snell", "label": "HK-IEPL-Snell",
        "nodes": ["cn", "ix", "hk"], "hops": ["direct-lan", "wg-tcp"],
        "port": "24430", "svc": "snell", "snell_reuse": True, "snell_tfo": True,
    })
    store.create_or_update_chain({
        "name": "jp_ss", "label": "JP-FakeTCP-SS",
        "nodes": ["cn", "jp"], "hops": ["wg-tcp"],
        "port": "25430", "svc": "ss",
    })
    store.create_or_update_chain({
        "name": "hk_wg", "label": "HK-WireGuard",
        "nodes": ["cn", "hk"], "hops": ["wg"],
        "port": "26430", "svc": "wg", "mtu": "1280", "dns": "1.1.1.1, 8.8.8.8",
    })
    store.add_client("hk_wg", "iphone")
    store.add_client("hk_wg", "mac")
    store.create_or_update_chain({
        "name": "hk_wgtcp", "label": "HK-WG-TCP-Router",
        "nodes": ["cn", "ix", "hk"], "hops": ["direct-lan", "wg-tcp"],
        "port": "27430", "svc": "wgtcp", "mtu": "1280", "dns": "1.1.1.1, 8.8.8.8",
    })

    # 2 port forwards
    store.add_forward({"node": "cn", "proto": "tcp", "listen_port": "30880", "target_host": "media.example.net", "target_port": "8080"})
    store.add_forward({"node": "cn", "proto": "both", "listen_port": "34433", "target_host": "198.51.100.22", "target_port": "443"})
    store.clear_dirty()
    return root


# ============================================================
#  HTTP Request Handler
# ============================================================

MIME_MAP = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "application/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".ico": "image/x-icon",
    ".json": "application/json; charset=utf-8",
}


class WgrHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(
        self,
        addr: tuple[str, int],
        store: WgrStore,
        telemetry: TelemetryEngine,
        jobs: JobManager,
        auth: AuthManager,
        web_dir: Path,
        is_tls: bool = False,
        domain: str = "",
        proxy_mode: str = "",
        trust_proxy: bool = False,
    ):
        self.store = store
        self.telemetry = telemetry
        self.jobs = jobs
        self.auth = auth
        self.web_dir = web_dir.resolve()
        self.is_tls = is_tls
        self.domain = domain.strip().lower().rstrip(".")
        self.proxy_mode = proxy_mode.strip().lower()
        self.trust_proxy = trust_proxy
        super().__init__(addr, WgrRequestHandler)


class WgrRequestHandler(BaseHTTPRequestHandler):
    server: WgrHTTPServer  # type: ignore[assignment]
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args: Any) -> None:
        return  # Keep systemd journal clean

    def _client_ip(self) -> str:
        peer = self.client_address[0] if self.client_address else "unknown"
        if self.server.trust_proxy and peer in ("127.0.0.1", "::1"):
            for hdr in ("CF-Connecting-IP", "X-Real-IP", "X-Forwarded-For"):
                val = (self.headers.get(hdr) or "").strip()
                if val:
                    first = val.split(",")[0].strip()
                    if first:
                        return first
        return peer

    def _is_https_request(self) -> bool:
        if self.server.is_tls:
            return True
        if self.server.trust_proxy:
            proto = (self.headers.get("X-Forwarded-Proto") or "").split(",")[0].strip().lower()
            if proto == "https":
                return True
        return False

    def _check_domain_host(self, path: str) -> bool:
        """Enforce reverse-proxy domain Host header; allow local loopback /api/health probe."""
        expected = self.server.domain
        if not expected:
            return True
        peer = self.client_address[0] if self.client_address else ""
        if path == "/api/health" and peer in ("127.0.0.1", "::1"):
            return True
        raw_host = (self.headers.get("Host") or "").strip().lower()
        host_only = raw_host.split(":", 1)[0].rstrip(".")
        if host_only != expected:
            self._send_json(
                HTTPStatus.MISDIRECTED_REQUEST,
                {"error": "仅允许通过已绑定的反向代理域名访问此控制面板"},
            )
            return False
        return True

    def _send_security_headers(self, is_api: bool = False) -> None:
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
            "script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'",
        )
        if is_api:
            self.send_header("Cache-Control", "no-store, max-age=0")

    def parse_request(self) -> bool:
        self._body_consumed = False
        return super().parse_request()

    def _drain_body(self) -> None:
        if getattr(self, "_body_consumed", False):
            return
        self._body_consumed = True
        try:
            length = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            self.close_connection = True
            return
        if length <= 0:
            return
        if length > 256 * 1024:
            self.close_connection = True
            return
        try:
            self.rfile.read(length)
        except Exception:
            self.close_connection = True

    def _send_json(self, status: int, data: Any, extra_headers: dict[str, str] | None = None) -> None:
        self._drain_body()
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        if self.close_connection:
            self.send_header("Connection", "close")
        self._send_security_headers(is_api=True)
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict[str, Any]:
        self._body_consumed = True
        length = int(self.headers.get("Content-Length") or "0")
        if length > 256 * 1024:
            self.close_connection = True
            raise ValueError("请求体过大")
        raw = self.rfile.read(length) if length > 0 else b"{}"
        if not raw.strip():
            return {}
        data = json.loads(raw.decode("utf-8"))
        if not isinstance(data, dict):
            raise ValueError("JSON 负载必须为对象")
        return data

    def _session_csrf(self) -> str | None:
        raw = self.headers.get("Cookie", "")
        if not raw:
            return None
        ck = http.cookies.SimpleCookie()
        try:
            ck.load(raw)
        except Exception:
            return None
        m = ck.get("wgr_sess")
        if not m:
            return None
        return self.server.auth.verify_session(m.value)

    def _require_auth(self, check_csrf: bool = False) -> bool:
        csrf = self._session_csrf()
        if not csrf:
            self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "未登录或会话已过期"})
            return False
        if check_csrf:
            hdr = self.headers.get("X-WGR-CSRF", "")
            if not hdr or not hmac.compare_digest(hdr, csrf):
                self._send_json(HTTPStatus.FORBIDDEN, {"error": "CSRF 校验失败，请刷新页面重试"})
                return False
        return True

    def _asset_hash(self, filename: str) -> str:
        p = self.server.web_dir / filename
        try:
            return hashlib.sha256(p.read_bytes()).hexdigest()[:10]
        except OSError:
            return VERSION

    def _serve_static(self, rel_path: str) -> None:
        if rel_path in ("", "/"):
            rel_path = "index.html"
        else:
            rel_path = rel_path.lstrip("/")
        target = (self.server.web_dir / rel_path).resolve()
        if not str(target).startswith(str(self.server.web_dir)) or not target.is_file():
            # SPA fallback for non-API routes
            target = self.server.web_dir / "index.html"
            if not target.is_file():
                self.send_error(HTTPStatus.NOT_FOUND)
                return
        data = target.read_bytes()
        is_html = target.suffix.lower() == ".html"
        if is_html:
            css_v = self._asset_hash("styles.css")
            js_v = self._asset_hash("app.js")
            html = data.decode("utf-8", errors="replace")
            html = re.sub(r'href="/styles\.css(?:\?[^"]*)?"', f'href="/styles.css?v={css_v}"', html)
            html = re.sub(r'src="/app\.js(?:\?[^"]*)?"', f'src="/app.js?v={js_v}"', html)
            data = html.encode("utf-8")
        mime = MIME_MAP.get(target.suffix.lower(), "application/octet-stream")
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        if is_html:
            self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
            self.send_header("Pragma", "no-cache")
        else:
            self.send_header("Cache-Control", "no-cache, must-revalidate")
            self.send_header("ETag", f'"{hashlib.sha256(data).hexdigest()[:16]}"')
        self._send_security_headers(is_api=False)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        qs = urllib.parse.parse_qs(parsed.query)

        if not self._check_domain_host(path):
            return

        if not path.startswith("/api/"):
            self._serve_static(path)
            return

        if path == "/api/health":
            self._send_json(HTTPStatus.OK, {"ok": True})
            return

        if path == "/api/auth/me":
            csrf = self._session_csrf()
            self._send_json(HTTPStatus.OK, {
                "authenticated": bool(csrf),
                "csrf": csrf or "",
                "demo": self.server.store.demo,
                "version": VERSION,
                "tls": self._is_https_request(),
                "domain": self.server.domain,
                "proxy_mode": self.server.proxy_mode,
            })
            return

        if not self._require_auth(check_csrf=False):
            return

        try:
            if path == "/api/state":
                self._send_json(HTTPStatus.OK, self.server.store.build_state_snapshot())
            elif path == "/api/telemetry":
                w = int(qs.get("window", ["600"])[0])
                sc = qs.get("scope", ["all"])[0]
                self._send_json(HTTPStatus.OK, self.server.telemetry.get_telemetry(w, sc))
            elif path == "/api/exports":
                self._send_json(HTTPStatus.OK, self.server.store.build_exports())
            elif path == "/api/jobs":
                self._send_json(HTTPStatus.OK, {"jobs": self.server.jobs.list_jobs()})
            elif path.startswith("/api/jobs/"):
                jid = path[len("/api/jobs/"):].strip("/")
                j = self.server.jobs.get_job(jid)
                if not j:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "任务不存在"})
                else:
                    self._send_json(HTTPStatus.OK, j)
            elif path.startswith("/api/nodes/") and path.endswith("/command"):
                name = urllib.parse.unquote(path[len("/api/nodes/"):-len("/command")].strip("/"))
                self._send_json(HTTPStatus.OK, self.server.store.node_deploy_command(name))
            elif path == "/api/backup":
                self._serve_backup()
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "接口不存在"})
        except KeyError as exc:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": str(exc).strip("'")})
        except ValueError as exc:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def _serve_backup(self) -> None:
        buf = io.BytesIO()
        ctl = self.server.store.ctl
        with self.server.store.lock:
            with tarfile.open(fileobj=buf, mode="w:gz") as tf:
                for sub in ("nodes", "chains", "clients", "forwards", "links", "state", "server.env"):
                    p = ctl / sub
                    if p.exists():
                        tf.add(p, arcname=f"ctl/{sub}")
        blob = buf.getvalue()
        fname = f"wgrelay-backup-{time.strftime('%Y%m%d-%H%M%S')}.tar.gz"
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/gzip")
        self.send_header("Content-Disposition", f'attachment; filename="{fname}"')
        self.send_header("Content-Length", str(len(blob)))
        self._send_security_headers(is_api=True)
        self.end_headers()
        self.wfile.write(blob)

    def do_POST(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        if not self._check_domain_host(path):
            return
        if not path.startswith("/api/"):
            self._send_json(HTTPStatus.METHOD_NOT_ALLOWED, {"error": "不支持的方法"})
            return

        if path == "/api/auth/login":
            try:
                body = self._read_json()
            except Exception as exc:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                return
            ip = self._client_ip()
            ok, rem = self.server.auth.authenticate(ip, str(body.get("password", "")))
            if not ok:
                if rem > 0:
                    self._send_json(
                        HTTPStatus.TOO_MANY_REQUESTS,
                        {"error": f"密码连续错误过多，请 {rem} 秒后再试", "retry_after": rem},
                        {"Retry-After": str(rem)},
                    )
                else:
                    self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "密码错误"})
                return
            token, csrf = self.server.auth.issue_session()
            cookie = f"wgr_sess={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age={AuthManager.SESSION_TTL}"
            if self._is_https_request():
                cookie += "; Secure"
            self._send_json(
                HTTPStatus.OK,
                {"authenticated": True, "csrf": csrf, "demo": self.server.store.demo},
                {"Set-Cookie": cookie},
            )
            return

        if not self._require_auth(check_csrf=True):
            return

        try:
            if path == "/api/auth/logout":
                cookie = "wgr_sess=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"
                if self._is_https_request():
                    cookie += "; Secure"
                self._send_json(HTTPStatus.OK, {"ok": True}, {"Set-Cookie": cookie})
                return

            body = self._read_json()
            if path == "/api/auth/password":
                self.server.auth.change_password(str(body.get("old_password", "")), str(body.get("new_password", "")))
                self._send_json(HTTPStatus.OK, {"ok": True})
            elif path == "/api/nodes":
                rec = self.server.store.create_or_update_node(body)
                self._send_json(HTTPStatus.CREATED, {"node": rec["N_NAME"]})
            elif path == "/api/chains":
                rec = self.server.store.create_or_update_chain(body)
                self._send_json(HTTPStatus.CREATED, {"chain": rec["C_NAME"]})
            elif path.startswith("/api/chains/") and path.endswith("/clients"):
                cname = urllib.parse.unquote(path[len("/api/chains/"):-len("/clients")].strip("/"))
                cl = self.server.store.add_client(cname, sanitize_val(body.get("name", "")))
                self._send_json(HTTPStatus.CREATED, {"client": cl["K_NAME"], "ip": cl["K_IP"]})
            elif path == "/api/forwards":
                fw = self.server.store.add_forward(body)
                self._send_json(HTTPStatus.CREATED, {"forward": fw})
            elif path == "/api/jobs":
                kind = sanitize_val(body.get("kind", ""))
                params = body.get("params") if isinstance(body.get("params"), dict) else {}
                job = self.server.jobs.start_job(kind, params)
                self._send_json(HTTPStatus.ACCEPTED, job)
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "接口不存在"})
        except KeyError as exc:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": str(exc).strip("'")})
        except ValueError as exc:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def do_PUT(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        if not self._check_domain_host(path):
            return
        if not path.startswith("/api/"):
            self._send_json(HTTPStatus.METHOD_NOT_ALLOWED, {"error": "不支持的方法"})
            return
        if not self._require_auth(check_csrf=True):
            return
        try:
            body = self._read_json()
            if path.startswith("/api/nodes/"):
                name = urllib.parse.unquote(path[len("/api/nodes/"):].strip("/"))
                rec = self.server.store.create_or_update_node(body, edit_name=name)
                self._send_json(HTTPStatus.OK, {"node": rec["N_NAME"]})
            elif path.startswith("/api/chains/"):
                name = urllib.parse.unquote(path[len("/api/chains/"):].strip("/"))
                rec = self.server.store.create_or_update_chain(body, edit_name=name)
                self._send_json(HTTPStatus.OK, {"chain": rec["C_NAME"]})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "接口不存在"})
        except KeyError as exc:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": str(exc).strip("'")})
        except ValueError as exc:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def do_DELETE(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        if not self._check_domain_host(path):
            return
        if not path.startswith("/api/"):
            self._send_json(HTTPStatus.METHOD_NOT_ALLOWED, {"error": "不支持的方法"})
            return
        if not self._require_auth(check_csrf=True):
            return
        try:
            if path.startswith("/api/nodes/"):
                name = urllib.parse.unquote(path[len("/api/nodes/"):].strip("/"))
                self.server.store.delete_node(name)
                self._send_json(HTTPStatus.OK, {"ok": True})
            elif "/clients/" in path and path.startswith("/api/chains/"):
                rest = path[len("/api/chains/"):]
                cname, kname = rest.split("/clients/", 1)
                self.server.store.delete_client(urllib.parse.unquote(cname.strip("/")), urllib.parse.unquote(kname.strip("/")))
                self._send_json(HTTPStatus.OK, {"ok": True})
            elif path.startswith("/api/chains/"):
                name = urllib.parse.unquote(path[len("/api/chains/"):].strip("/"))
                self.server.store.delete_chain(name)
                self._send_json(HTTPStatus.OK, {"ok": True})
            elif path.startswith("/api/forwards/"):
                rest = path[len("/api/forwards/"):].strip("/")
                parts = rest.split("/")
                if len(parts) != 2:
                    raise ValueError("路径格式应为 /api/forwards/<node>/<port>")
                self.server.store.delete_forward(urllib.parse.unquote(parts[0]), urllib.parse.unquote(parts[1]))
                self._send_json(HTTPStatus.OK, {"ok": True})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "接口不存在"})
        except KeyError as exc:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": str(exc).strip("'")})
        except ValueError as exc:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})


# ============================================================
#  Entrypoint
# ============================================================

def main() -> None:
    ap = argparse.ArgumentParser(description="WireGuard-Relay Web Control Panel")
    ap.add_argument("--host", default="127.0.0.1", help="监听地址 (默认 127.0.0.1)")
    ap.add_argument("--port", type=int, default=37830, help="监听端口 (默认 37830)")
    ap.add_argument("--ctl", default="/etc/wgrelay/ctl", help="控制端数据目录")
    ap.add_argument("--bin", default="/usr/local/bin/wgr", help="wgr 脚本路径")
    ap.add_argument("--web-dir", default=str(Path(__file__).resolve().parent), help="前端静态资源目录")
    ap.add_argument("--env", default="", help="Web 认证配置文件 (默认 <ctl>/web.env)")
    ap.add_argument("--tls-cert", default="", help="TLS 证书路径 (PEM)")
    ap.add_argument("--tls-key", default="", help="TLS 私钥路径 (PEM)")
    ap.add_argument("--domain", default="", help="强制校验的反向代理访问域名 (如 panel.example.com)")
    ap.add_argument("--proxy-mode", default="", help="反向代理类型标识 (caddy/nginx/external)")
    ap.add_argument("--trust-proxy", action="store_true", help="信任来自本机回环反向代理的 X-Forwarded-* 请求头")
    ap.add_argument("--demo", action="store_true", help="启动内置演示模式（模拟 4 节点实时流量与全功能操作，登录密码: demo）")
    args = ap.parse_args()

    demo_dir: Path | None = None
    if args.demo:
        demo_dir = create_demo_ctl()
        ctl_dir = demo_dir
    else:
        ctl_dir = Path(args.ctl)

    env_path = Path(args.env) if args.env else (ctl_dir / "web.env")
    env_kv = read_kv_file(env_path) if not args.demo else {}
    domain = args.domain or env_kv.get("WEB_DOMAIN", "")
    proxy_mode = args.proxy_mode or env_kv.get("WEB_PROXY", "")
    trust_proxy = bool(args.trust_proxy or domain)

    store = WgrStore(ctl_dir, Path(args.bin), demo=args.demo)
    auth = AuthManager(env_path, demo=args.demo)
    telemetry = TelemetryEngine(store)
    jobs = JobManager(store)

    is_tls = bool(args.tls_cert and args.tls_key)
    httpd = WgrHTTPServer(
        (args.host, args.port),
        store=store,
        telemetry=telemetry,
        jobs=jobs,
        auth=auth,
        web_dir=Path(args.web_dir),
        is_tls=is_tls,
        domain=domain,
        proxy_mode=proxy_mode,
        trust_proxy=trust_proxy,
    )
    if is_tls:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(certfile=args.tls_cert, keyfile=args.tls_key)
        httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)

    telemetry.start()
    scheme = "https" if is_tls else "http"
    dom_tag = f" [domain={domain} proxy={proxy_mode or 'reverse-proxy'}]" if domain else ""
    mode_tag = " [DEMO 演示模式 · 密码: demo]" if args.demo else ""
    print(f"[wgr-web] WireGuard-Relay Control Panel v{VERSION} listening on {scheme}://{args.host}:{args.port}{dom_tag}{mode_tag}", flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        telemetry.stop()
        httpd.server_close()
        if demo_dir and demo_dir.exists():
            shutil.rmtree(demo_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
