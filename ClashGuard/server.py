#!/usr/bin/env python3
# ClashGuard — local, read-only status service for a proxy chain.
# Bundled copy: standard library only. Binds IPv4 loopback on the configured port.
# It NEVER changes Clash config, selections, or system settings: every endpoint is a GET,
# and every probe is the same kind the watchdog / Clash itself already performs.
# The watchdog (clash-force-global.sh) and the incident capture (clash-diag-capture.sh)
# remain the engine; this service is the viewing layer on top of them.
import http.client
from contextlib import closing
import ipaddress
import json
import os
import re
import socket
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOME = os.path.expanduser("~")
HERE = os.path.dirname(os.path.abspath(__file__))
SOCK = os.environ.get("CLASHGUARD_CONTROLLER_SOCKET",
                      f"/var/run/clash-verge-service/users/{os.getuid()}/verge-mihomo.sock")
WATCHDOG_LOG = os.path.join(HOME, ".local/state-clash-force-global.log")
STATE_FILE = os.path.join(HOME, ".local/state-clash-ipcheck")
DIAG_DIR = os.path.join(HOME, ".local/clash-diag")
WANT_IP = None
FRONT_GROUP = os.environ.get("CLASHGUARD_FRONT_GROUP", "前置节点")
RESIDENTIAL_GROUP = os.environ.get("CLASHGUARD_RESIDENTIAL_GROUP", "住宅出口")
PROXY_PORT = 7897
LOCAL_FILES = os.environ.get("CLASHGUARD_LOCAL_FILES") == "1"


def configured_port(key, default):
    try:
        value = int(os.environ.get(key, default))
        if 1 <= value <= 65535:
            return value
    except ValueError:
        pass
    raise SystemExit(f"{key} must be a port from 1 to 65535.")


class UnixHTTPConnection(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(4)
        self.sock.connect(SOCK)


def mihomo(path):
    with closing(UnixHTTPConnection("localhost", timeout=4)) as conn:
        conn.request("GET", path)
        with conn.getresponse() as resp:
            if resp.status != 200:
                raise RuntimeError(f"Mihomo controller returned HTTP {resp.status}")
            return json.load(resp)


def mihomo_delay(name, timeout_ms):
    q = urllib.parse.urlencode({"timeout": timeout_ms, "url": "http://www.gstatic.com/generate_204"})
    return mihomo("/proxies/%s/delay?%s" % (urllib.parse.quote(name, safe=""), q))


_cache = {"t": 0.0, "data": None}
_cache_lock = threading.Lock()


def exit_probe(refresh=False):
    with _cache_lock:
        if not refresh and _cache["data"] is not None and time.monotonic() - _cache["t"] < 45:
            return _cache["data"]

        # Use CONNECT explicitly, so system proxy bypass settings cannot send this probe directly.
        try:
            with closing(exit_proxy_connection()) as conn:
                conn.request("GET", "/json", headers={"User-Agent": "ClashGuard/1.0"})
                with conn.getresponse() as response:
                    if response.status != 200:
                        raise RuntimeError("ipinfo.io -> HTTP %s" % response.status)
                    j = json.load(response)
            ip = str(ipaddress.ip_address(j["ip"]))
            data = {"ok": True, "ip": ip, "city": j.get("city"), "region": j.get("region"),
                    "country": j.get("country"), "org": j.get("org"), "timezone": j.get("timezone")}
        except Exception as e:
            data = {"ok": False, "ip": None, "error": str(e)[:140]}

        data["checked_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
        data["matches_expected"] = data["ip"] is not None and data["ip"] == WANT_IP
        _cache.update(t=time.monotonic(), data=data)
        return data


def exit_proxy_connection():
    conn = http.client.HTTPSConnection("127.0.0.1", PROXY_PORT, timeout=8)
    conn.set_tunnel("ipinfo.io", 443)
    return conn


def run(cmd, timeout=4):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.stdout or ""
    except Exception:
        return ""


def system_checks():
    route = run(["/sbin/route", "-n", "get", "1.1.1.1"])
    m = re.search(r"interface:\s*(\S+)", route)
    iface = m.group(1) if m else None
    dns_out = run(["/usr/sbin/scutil", "--dns"])
    servers = []
    for mm in re.finditer(r"nameserver\[\d+\]\s*:\s*(\S+)", dns_out):
        if mm.group(1) not in servers:
            servers.append(mm.group(1))
    ifc = run(["/sbin/ifconfig", "en0"])
    v6 = [a for a in re.findall(r"inet6\s+([0-9a-fA-F:]+)", ifc) if ipaddress.IPv6Address(a).is_global]
    return {
        "route_interface_for_1_1_1_1": iface,
        "route_via_tun": bool(iface and iface.startswith("utun")),
        "system_dns_servers": servers,
        "en0_global_ipv6": v6,
        "ipv6_global_present": len(v6) > 0,
        "pf_note": "PF rules need admin rights to inspect; this service never elevates, so PF state is not read here.",
        "webrtc_note": "WebRTC leak can only be tested inside a browser; use the BrowserLeaks link on the dashboard.",
    }


def watchdog_stats():
    return read_watchdog_stats() if LOCAL_FILES else {
        "current_fail_streak": None, "last_probe_at": None, "wrong_probes_24h": 0,
        "recoveries_24h": 0, "last_recovery_at": None, "diag_events": [], "log_tail": [],
    }


def read_watchdog_stats():
    fails = None
    last_probe = None
    try:
        with open(STATE_FILE, encoding="utf-8") as f:
            parts = f.read().split()
        last_probe = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(int(parts[0])))
        fails = int(parts[1])
    except Exception:
        pass
    tail = []
    wrong_24h = 0
    healed_24h = 0
    last_recovery = None
    diag_events = []
    try:
        with open(WATCHDOG_LOG, errors="replace") as f:
            lines = f.read().splitlines()
        tail = lines[-12:]
        cutoff = time.time() - 86400
        for ln in lines:
            mm = re.match(r"(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) (.*)", ln)
            if not mm:
                continue
            if "diag captured" in mm.group(2):
                diag_events.append(ln)
            try:
                ts = time.mktime(time.strptime(mm.group(1), "%Y-%m-%d %H:%M:%S"))
            except Exception:
                continue
            if ts < cutoff:
                continue
            if "exit IP wrong" in mm.group(2):
                wrong_24h += 1
            if "recovered" in mm.group(2) or "re-select healed" in mm.group(2):
                healed_24h += 1
                last_recovery = mm.group(1)
    except Exception:
        pass
    return {
        "current_fail_streak": fails,
        "last_probe_at": last_probe,
        "wrong_probes_24h": wrong_24h,
        "recoveries_24h": healed_24h,
        "last_recovery_at": last_recovery,
        "diag_events": diag_events[-10:],
        "log_tail": tail,
    }


def list_diag():
    if not LOCAL_FILES:
        return []
    try:
        names = [n for n in os.listdir(DIAG_DIR) if n.startswith("diag-") and n.endswith(".txt")
                 and os.path.isfile(os.path.join(DIAG_DIR, n)) and not os.path.islink(os.path.join(DIAG_DIR, n))]
        return sorted(names, reverse=True)
    except Exception:
        return []


def selected_delay_ms(node, timeout_ms):
    if node:
        try:
            return mihomo_delay(node, timeout_ms).get("delay")
        except Exception:
            pass
    return None


def selected_node(group):
    if group:
        try:
            return mihomo("/proxies/" + urllib.parse.quote(group, safe="")).get("now")
        except (OSError, ValueError, RuntimeError):
            pass
    return None


def build_status(refresh=False):
    st = {"generated_at": time.strftime("%Y-%m-%d %H:%M:%S %Z"), "expected_ip": WANT_IP}
    try:
        cfg = mihomo("/configs")
        clash = {"reachable": True, "mode": cfg.get("mode"), "tun_enabled": (cfg.get("tun") or {}).get("enable")}
        clash["global_now"] = selected_node("GLOBAL")
        clash["front_group_now"] = selected_node(FRONT_GROUP)
        clash["residential_now"] = selected_node(RESIDENTIAL_GROUP)
        clash["front_delay_ms"] = selected_delay_ms(clash["front_group_now"], 3000)
        clash["residential_delay_ms"] = selected_delay_ms(clash["residential_now"], 4000)
        st["clash"] = clash
    except Exception as e:
        st["clash"] = {"reachable": False, "error": str(e)[:140]}
    st["exit"] = exit_probe(refresh)
    st["watchdog"] = watchdog_stats()
    st["system"] = system_checks()
    st["local_files_enabled"] = LOCAL_FILES
    st["diag_files"] = list_diag()
    return st


with open(os.path.join(HERE, "dashboard.html"), encoding="utf-8") as f:
    HTML = f.read()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _send(self, code, body, ctype):
        b = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        port = self.server.server_port
        allowed_hosts = (f"127.0.0.1:{port}", f"localhost:{port}")
        if port == 80:
            allowed_hosts += ("127.0.0.1", "localhost")
        if self.headers.get("Host") not in allowed_hosts:
            self._send(403, "use the loopback address with its port", "text/plain; charset=utf-8")
            return
        u = urllib.parse.urlparse(self.path)
        if u.path == "/api/status":
            self._send(200, json.dumps(build_status(urllib.parse.parse_qs(u.query).get("refresh") == ["1"]), ensure_ascii=False), "application/json; charset=utf-8")
        elif u.path == "/":
            self._send(200, HTML, "text/html; charset=utf-8")
        elif LOCAL_FILES and u.path.startswith("/diag/"):
            name = urllib.parse.unquote(u.path[len("/diag/"):])
            p = os.path.join(DIAG_DIR, name)
            if "/" not in name and name.startswith("diag-") and name.endswith(".txt"):
                try:
                    if os.path.isfile(p):
                        fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                        with os.fdopen(fd, encoding="utf-8", errors="replace") as f:
                            body = f.read()
                        self._send(200, body, "text/plain; charset=utf-8")
                        return
                except OSError:
                    pass
            self._send(404, "not found", "text/plain; charset=utf-8")
        else:
            self._send(404, "not found", "text/plain; charset=utf-8")


if __name__ == "__main__":
    expected = os.environ.get("CLASHGUARD_EXPECTED_IP", "").strip()
    if expected:
        try:
            WANT_IP = str(ipaddress.ip_address(expected))
        except ValueError:
            raise SystemExit("CLASHGUARD_EXPECTED_IP must be an IPv4 or IPv6 address, or empty.") from None
    port = configured_port("CLASHGUARD_PORT", "8787")
    PROXY_PORT = configured_port("CLASHGUARD_PROXY_PORT", "7897")
    try:
        server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    except OSError as error:
        raise SystemExit(f"Could not listen on 127.0.0.1:{port}: {error.strerror}") from None
    with server:
        print(f"ClashGuard on http://127.0.0.1:{port} (read-only)", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
