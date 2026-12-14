"""Offline tests. Live controller, proxy and system commands are replaced with fixtures."""
from contextlib import contextmanager
import http.client
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
SERVICE = ROOT / "ClashGuard"
spec = importlib.util.spec_from_file_location("clashguard_server", SERVICE / "server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


def fake_mihomo(path):
    replies = {
        "/configs": {"mode": "rule", "tun": {"enable": True}},
        "/proxies/GLOBAL": {"now": "示例组"},
        "/proxies/" + quote(server.RESIDENTIAL_GROUP): {"now": "示例出口"},
    }
    if path.startswith("/proxies/" + quote("示例出口") + "/delay?"):
        return {"delay": 42}
    if path not in replies:
        raise RuntimeError("Mihomo controller returned HTTP 404")
    return replies[path]


def fake_command(command):
    replies = {
        "/sbin/route": "interface: utun0\n",
        "/usr/sbin/scutil": "nameserver[0] : 192.0.2.53\nnameserver[1] : 192.0.2.53\n",
        "/sbin/ifconfig": "inet6 fe80::12%en0 prefixlen 64\n",
    }
    return replies[command[0]]


@contextmanager
def fake_probes():
    exit_result = {"ok": True, "ip": "198.51.100.23", "matches_expected": False, "org": "Example Network"}
    with patch.multiple(server, mihomo=fake_mihomo, run=fake_command, LOCAL_FILES=False, WANT_IP=None), \
            patch.object(server, "exit_probe", return_value=exit_result) as probe:
        yield probe


class ServiceTests(unittest.TestCase):
    def test_missing_group_does_not_hide_controller_status(self):
        with fake_probes():
            status = server.build_status()
        self.assertIsNone(status["expected_ip"])
        self.assertTrue(status["clash"]["reachable"])
        self.assertIsNone(status["clash"]["front_group_now"])
        self.assertEqual(status["clash"]["residential_delay_ms"], 42)
        self.assertEqual(status["system"]["system_dns_servers"], ["192.0.2.53"])
        self.assertEqual(status["system"]["route_interface_for_1_1_1_1"], "utun0")
        self.assertFalse(status["system"]["ipv6_global_present"])
        self.assertEqual(status["diag_files"], [])

    def test_ip_probe_only_uses_configured_proxy(self):
        connection = server.exit_proxy_connection()
        self.assertEqual((connection.host, connection.port), ("127.0.0.1", server.PROXY_PORT))
        self.assertEqual((connection._tunnel_host, connection._tunnel_port), ("ipinfo.io", 443))
        with patch.object(server, "exit_proxy_connection", side_effect=ConnectionRefusedError), \
                patch.object(server, "_cache", {"t": 0.0, "data": None}):
            status = server.exit_probe(refresh=True)
        self.assertFalse(status["ok"])
        self.assertFalse(status["matches_expected"])

    def test_exit_cache_and_refresh(self):
        class Response(io.BytesIO):
            status = 200

        with patch.object(server, "exit_proxy_connection") as factory, \
                patch.object(server, "_cache", {"t": 0.0, "data": None}), \
                patch.object(server, "WANT_IP", "2001:db8::23"):
            factory.return_value.getresponse.side_effect = lambda: Response(b'{"ip":"2001:db8:0::23"}')
            self.assertTrue(server.exit_probe()["matches_expected"])
            self.assertEqual(server.exit_probe()["ip"], "2001:db8::23")
            self.assertEqual(factory.call_count, 1)
            server.exit_probe(refresh=True)
            self.assertEqual(factory.call_count, 2)

    def test_startup_rejects_bad_settings(self):
        with tempfile.TemporaryDirectory() as home:
            clean_env = {"HOME": home, "PATH": os.defpath, "CLASHGUARD_PYTHON": sys.executable}
            for key, value in (
                ("CLASHGUARD_PORT", "70000"),
                ("CLASHGUARD_PROXY_PORT", "zero"),
                ("CLASHGUARD_EXPECTED_IP", "example.invalid"),
            ):
                with self.subTest(key=key):
                    result = subprocess.run(
                        ["/bin/sh", SERVICE / "start.sh"], env={**clean_env, key: value},
                        capture_output=True, text=True, timeout=5,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(key, result.stderr)


class HTTPTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.diag = Path(self.tmp.name)
        self.sample = self.diag / "diag-example.txt"
        self.sample.write_text("Example diagnostic\n", encoding="utf-8")
        (self.diag / "diag-link.txt").symlink_to(self.sample)
        self.mock = fake_probes()
        self.exit_probe = self.mock.__enter__()
        self.addCleanup(self.mock.__exit__, None, None, None)
        self.httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.stop_server)

    def stop_server(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.thread.join()

    def request(self, path, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.httpd.server_port, timeout=3)
        try:
            conn.request("GET", path, headers=headers or {})
            response = conn.getresponse()
            return response.status, response.headers, response.read()
        finally:
            conn.close()

    def test_dashboard_and_status(self):
        self.assertEqual(self.request("/")[0], 200)
        code, headers, body = self.request("/api/status?refresh=1")
        self.assertEqual(code, 200)
        self.assertEqual(headers["Cache-Control"], "no-store")
        self.assertFalse(json.loads(body)["local_files_enabled"])
        self.exit_probe.assert_called_once_with(True)
        self.assertEqual(self.request("/unknown")[0], 404)

    def test_loopback_host_is_required(self):
        self.assertEqual(self.request("/api/status", {"Host": "example.invalid"})[0], 403)
        self.exit_probe.assert_not_called()

    def test_local_diagnostics_require_opt_in(self):
        with patch.object(server, "DIAG_DIR", str(self.diag)):
            self.assertEqual(self.request("/diag/diag-example.txt")[0], 404)
            with patch.object(server, "LOCAL_FILES", True):
                self.assertEqual(server.list_diag(), [self.sample.name])
                code, headers, body = self.request("/diag/diag-example.txt")
                self.assertEqual(code, 200)
                self.assertEqual(headers["Content-Type"], "text/plain; charset=utf-8")
                self.assertEqual(body, b"Example diagnostic\n")
                self.assertEqual(self.request("/diag/diag-link.txt")[0], 404)


if __name__ == "__main__":
    if sys.argv[1:] == ["--emit-status"]:
        with fake_probes():
            print(json.dumps(server.build_status()))
    else:
        unittest.main()
