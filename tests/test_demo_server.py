#!/usr/bin/env python3
"""scripts/demo_server.py 的完整单元测试。

覆盖：
- 全部标准 HTTP 方法（GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS）及自定义方法（PROPFIND/MKCOL/REPORT）
- 全部数据类型提交（none / raw(json/xml/html/text) / urlencoded / formdata(文本+文件) / 二进制 file / graphql）
- 边界与特殊路由（非法 JSON、chunked 请求体、204 无体、404/500、重定向链、重定向循环、307 保留方法与体、gzip/deflate/chunked 响应、delay、SSE、WebSocket）
- Cookie 路由（单值/多值 Set-Cookie、属性、带逗号的 Expires、清理、单行多对与多行 Cookie 请求头、非法配置拒绝）
"""

import base64
import hashlib
import http.client
import json
import os
import socket
import struct
import sys
import threading
import unittest
import zlib
from unittest import mock
from urllib.parse import urlencode

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts"))

from demo_server import WS_GUID, create_server  # noqa: E402


def _ws_pack_client_frame(opcode: int, payload: bytes = b"") -> bytes:
    """构造客户端发出的掩码 RFC 6455 WebSocket 帧。"""
    first = 0x80 | (opcode & 0x0F)
    mask_key = os.urandom(4)
    n = len(payload)
    if n < 126:
        header = bytes([first, 0x80 | n])
    elif n <= 0xFFFF:
        header = struct.pack("!BBH", first, 0x80 | 126, n)
    else:
        header = struct.pack("!BBQ", first, 0x80 | 127, n)
    masked = bytes(b ^ mask_key[i & 3] for i, b in enumerate(payload))
    return header + mask_key + masked


def _ws_read_server_frame(sock: socket.socket):
    """从 socket 读取服务端发出的非掩码 RFC 6455 帧。"""
    def read_exact(n: int) -> bytes:
        buf = bytearray()
        while len(buf) < n:
            chunk = sock.recv(n - len(buf))
            if not chunk:
                raise EOFError("unexpected EOF reading ws frame")
            buf.extend(chunk)
        return bytes(buf)

    b1, b2 = read_exact(2)
    opcode = b1 & 0x0F
    length = b2 & 0x7F
    if length == 126:
        length = struct.unpack("!H", read_exact(2))[0]
    elif length == 127:
        length = struct.unpack("!Q", read_exact(8))[0]
    payload = read_exact(length)
    return opcode, payload


class DemoServerTestCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = create_server("127.0.0.1", 0)
        cls.port = cls.server.server_address[1]
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=2)

    def _request(self, method: str, path: str, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            raw = resp.read()
            return resp.status, dict(resp.getheaders()), raw
        finally:
            conn.close()

    def _request_with_headers(self, method: str, path: str, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            raw = resp.read()
            return resp.status, resp.getheaders(), raw
        finally:
            conn.close()

    @staticmethod
    def _set_cookie_headers(headers):
        return [v for k, v in headers if k.lower() == "set-cookie"]

    # ── 1. 兼容原有最小路由 ───────────────────────────────────────────
    def test_legacy_routes(self):
        status, _, raw = self._request("POST", "/auth/login", b'{"user":"a"}', {"Content-Type": "application/json"})
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(raw), {"token": "abc123", "expires_in": 3600})

        status, _, raw = self._request("GET", "/users")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(raw), {"users": [{"id": 1, "name": "ada"}]})

    # ── 2. 全部 HTTP 方法（标准 7 种 + 自定义方法） ─────────────────────
    def test_all_http_methods(self):
        for method in ("GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "PROPFIND", "MKCOL", "REPORT"):
            with self.subTest(method=method):
                body = b'{"ok":true}' if method in ("POST", "PUT", "PATCH", "PROPFIND") else None
                headers = {"Content-Type": "application/json"} if body else {}
                status, resp_headers, raw = self._request(method, "/echo?k=v", body=body, headers=headers)
                self.assertEqual(status, 200)
                data = json.loads(raw)
                self.assertEqual(data["method"], method)
                self.assertEqual(data["path"], "/echo")
                self.assertEqual(data["query"], {"k": "v"})
                if method == "OPTIONS":
                    self.assertIn("PROPFIND", resp_headers.get("Allow", ""))

    def test_head_has_no_body(self):
        status, headers, raw = self._request("HEAD", "/echo")
        self.assertEqual(status, 200)
        self.assertGreater(int(headers["Content-Length"]), 0)
        self.assertEqual(raw, b"")

    def test_options_preflight_204(self):
        status, headers, raw = self._request("OPTIONS", "/options")
        self.assertEqual(status, 204)
        self.assertEqual(raw, b"")
        self.assertIn("DELETE", headers.get("Allow", ""))

    # ── 3. 全部数据类型提交 ────────────────────────────────────────────
    def test_raw_json_xml_html_text(self):
        cases = [
            ("application/json", '{"hello":"世界"}', True),
            ("application/xml", "<root><id>42</id></root>", False),
            ("text/html", "<h1>hi</h1>", False),
            ("text/plain", "plain text line", False),
        ]
        for ct, text, is_json in cases:
            with self.subTest(content_type=ct):
                status, _, raw = self._request(
                    "POST",
                    "/echo",
                    body=text.encode("utf-8"),
                    headers={"Content-Type": ct},
                )
                self.assertEqual(status, 200)
                data = json.loads(raw)
                self.assertEqual(data["data"], text)
                if is_json:
                    self.assertEqual(data["json"], {"hello": "世界"})
                else:
                    self.assertIsNone(data["json"])

    def test_urlencoded_submission(self):
        encoded = urlencode([("user", "alice"), ("role", "admin"), ("tag", "a&b=c")])
        status, _, raw = self._request(
            "POST",
            "/echo",
            body=encoded.encode("utf-8"),
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["form"], {"user": "alice", "role": "admin", "tag": "a&b=c"})

    def test_formdata_mixed_text_and_file(self):
        boundary = "----TestBoundary12345"
        file_bytes = b"\x89PNG\r\n\x1a\nhello-binary"
        parts = [
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\n测试上传\r\n".encode("utf-8"),
            (
                f"--{boundary}\r\n"
                f"Content-Disposition: form-data; name=\"avatar\"; filename=\"pic.png\"\r\n"
                f"Content-Type: image/png\r\n\r\n"
            ).encode("utf-8")
            + file_bytes
            + b"\r\n",
            f"--{boundary}--\r\n".encode("utf-8"),
        ]
        body = b"".join(parts)
        status, _, raw = self._request(
            "POST",
            "/echo",
            body=body,
            headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["form"], {"title": "测试上传"})
        self.assertIn("avatar", data["files"])
        finfo = data["files"]["avatar"]
        self.assertEqual(finfo["filename"], "pic.png")
        self.assertEqual(finfo["content_type"], "image/png")
        self.assertEqual(finfo["size"], len(file_bytes))
        self.assertEqual(finfo["sha256"], hashlib.sha256(file_bytes).hexdigest())

    def test_binary_file_submission(self):
        payload = bytes(range(256))
        status, _, raw = self._request(
            "PUT",
            "/echo",
            body=payload,
            headers={"Content-Type": "application/octet-stream"},
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["method"], "PUT")
        self.assertEqual(data["raw_size"], len(payload))
        self.assertEqual(data["sha256"], hashlib.sha256(payload).hexdigest())

    def test_graphql_submission(self):
        gql = {"query": "query ($id: Int!) { user(id: $id) { name } }", "variables": {"id": 7}}
        status, _, raw = self._request(
            "POST",
            "/echo",
            body=json.dumps(gql).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["json"], gql)

    # ── 4. 边界情况与特殊路由 ──────────────────────────────────────────
    def test_invalid_json_does_not_crash(self):
        status, _, raw = self._request(
            "POST",
            "/echo",
            body=b"{not-valid-json",
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["data"], "{not-valid-json")
        self.assertIn("json_error", data)
        self.assertIsNone(data["json"])

    def test_chunked_request_body(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.putrequest("POST", "/echo")
            conn.putheader("Content-Type", "text/plain")
            conn.putheader("Transfer-Encoding", "chunked")
            conn.endheaders()
            conn.send(b"5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n")
            resp = conn.getresponse()
            data = json.loads(resp.read())
            self.assertEqual(resp.status, 200)
            self.assertEqual(data["data"], "hello world")
            self.assertEqual(data["raw_size"], 11)
        finally:
            conn.close()

    def test_status_codes_and_204(self):
        status, _, raw = self._request("DELETE", "/status/204")
        self.assertEqual(status, 204)
        self.assertEqual(raw, b"")

        status, _, raw = self._request("GET", "/status/500")
        self.assertEqual(status, 500)
        self.assertEqual(json.loads(raw)["status"], 500)

        status, _, _ = self._request("GET", "/unknown-route")
        self.assertEqual(status, 404)

    def test_redirects_and_loop(self):
        status, headers, _ = self._request("GET", "/redirect/3")
        self.assertEqual(status, 302)
        self.assertEqual(headers["Location"], "/redirect/2")

        status, headers, _ = self._request("GET", "/redirect/1")
        self.assertEqual(status, 302)
        self.assertEqual(headers["Location"], "/echo?from=redirect")

        status, headers, _ = self._request("GET", "/redirect-loop")
        self.assertEqual(status, 302)
        self.assertEqual(headers["Location"], "/redirect-loop")

        for code in (301, 302, 303, 307, 308):
            status, headers, _ = self._request("POST", f"/redirect-{code}", b"x")
            self.assertEqual(status, code)
            self.assertEqual(headers["Location"], f"/echo?from=redirect-{code}")

    def test_gzip_deflate_chunked_responses(self):
        status, headers, raw = self._request("GET", "/gzip")
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Encoding"], "gzip")
        obj = json.loads(zlib.decompress(raw, 16 + zlib.MAX_WBITS))
        self.assertTrue(obj["gzipped"])

        status, headers, raw = self._request("GET", "/deflate")
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Encoding"], "deflate")
        obj = json.loads(zlib.decompress(raw))
        self.assertTrue(obj["deflated"])

        status, headers, raw = self._request("GET", "/chunked")
        self.assertEqual(status, 200)
        self.assertIn("chunked", headers.get("Transfer-Encoding", "").lower())
        obj = json.loads(raw)
        self.assertTrue(obj["chunked"])

    def test_delay_route(self):
        status, _, raw = self._request("GET", "/delay/50")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(raw)["delayed_ms"], 50)

    # ── 5. SSE 与 WebSocket ───────────────────────────────────────────
    def test_sse_stream_and_head(self):
        status, headers, raw = self._request("GET", "/sse?count=3")
        self.assertEqual(status, 200)
        self.assertEqual(headers.get("Content-Type"), "text/event-stream")
        text = raw.decode("utf-8")
        self.assertIn(": connected\n\n", text)
        for i in (1, 2, 3):
            self.assertIn(f"id: {i}\nevent: message\ndata: event-{i}\n\n", text)

        status, headers, raw = self._request("HEAD", "/sse?count=3")
        self.assertEqual(status, 200)
        self.assertEqual(headers.get("Content-Type"), "text/event-stream")
        self.assertEqual(raw, b"")

    def test_ws_requires_upgrade_headers(self):
        status, _, raw = self._request("GET", "/ws")
        self.assertEqual(status, 400)
        self.assertIn("error", json.loads(raw))

    def test_ws_handshake_text_binary_ping_close(self):
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        expected_accept = base64.b64encode(
            hashlib.sha1((key + WS_GUID).encode("ascii")).digest()
        ).decode("ascii")

        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as sock:
            req = (
                "GET /ws HTTP/1.1\r\n"
                f"Host: 127.0.0.1:{self.port}\r\n"
                "Upgrade: websocket\r\n"
                "Connection: Upgrade\r\n"
                f"Sec-WebSocket-Key: {key}\r\n"
                "Sec-WebSocket-Version: 13\r\n\r\n"
            ).encode("ascii")
            sock.sendall(req)

            head = bytearray()
            while b"\r\n\r\n" not in head:
                chunk = sock.recv(1024)
                self.assertTrue(chunk)
                head.extend(chunk)
            header_text = bytes(head).decode("ascii")
            self.assertIn("101 Switching Protocols", header_text)
            self.assertIn(f"Sec-WebSocket-Accept: {expected_accept}", header_text)

            # 1) 文本帧回显
            sock.sendall(_ws_pack_client_frame(0x1, b"hello ws"))
            opcode, payload = _ws_read_server_frame(sock)
            self.assertEqual(opcode, 0x1)
            self.assertEqual(payload, b"echo:hello ws")

            # 2) 二进制帧回显
            binary_payload = b"\x00\x01\xfe\xff"
            sock.sendall(_ws_pack_client_frame(0x2, binary_payload))
            opcode, payload = _ws_read_server_frame(sock)
            self.assertEqual(opcode, 0x2)
            self.assertEqual(payload, binary_payload)

            # 3) Ping -> Pong
            sock.sendall(_ws_pack_client_frame(0x9, b"hb"))
            opcode, payload = _ws_read_server_frame(sock)
            self.assertEqual(opcode, 0xA)
            self.assertEqual(payload, b"hb")

            # 4) Close -> Close(1000)
            sock.sendall(_ws_pack_client_frame(0x8, struct.pack("!H", 1000)))
            opcode, payload = _ws_read_server_frame(sock)
            self.assertEqual(opcode, 0x8)
            self.assertEqual(struct.unpack("!H", payload[:2])[0], 1000)


    # ── 6. Cookie 路由 ────────────────────────────────────────────────
    def test_cookie_set_single_value(self):
        query = urlencode({"cookie": "sid=abc", "path": "/"})
        status, headers, raw = self._request_with_headers("GET", "/cookies/set?" + query)
        self.assertEqual(status, 200)
        self.assertEqual(self._set_cookie_headers(headers), ["sid=abc; Path=/"])
        data = json.loads(raw)
        self.assertEqual(data["set_cookie_count"], 1)
        self.assertEqual(data["set_cookie"], ["sid=abc; Path=/"])

    def test_cookie_set_multi_values_and_attributes(self):
        query = urlencode(
            [
                ("cookie", "a=1"),
                ("cookie", "b=x=y"),
                ("path", "/api"),
                ("max_age", "60"),
                ("secure", "1"),
                ("httponly", "true"),
                ("samesite", "lax"),
            ]
        )
        status, headers, raw = self._request_with_headers("GET", "/cookies/set?" + query)
        self.assertEqual(status, 200)
        expected = [
            "a=1; Path=/api; Max-Age=60; Secure; HttpOnly; SameSite=Lax",
            "b=x=y; Path=/api; Max-Age=60; Secure; HttpOnly; SameSite=Lax",
        ]
        self.assertEqual(self._set_cookie_headers(headers), expected)
        self.assertEqual(json.loads(raw)["set_cookie_count"], 2)

    def test_cookie_set_expires_comma_single_header(self):
        query = urlencode(
            [
                ("cookie", "exp=1"),
                ("expires", "Wed, 21 Oct 2015 07:28:00 GMT"),
            ]
        )
        status, headers, _ = self._request_with_headers("GET", "/cookies/set?" + query)
        self.assertEqual(status, 200)
        self.assertEqual(
            self._set_cookie_headers(headers),
            ["exp=1; Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT"],
        )

    def test_cookie_set_rejects_invalid_config(self):
        cases = [
            "",
            "cookie=sid",
            urlencode({"cookie": "bad name=1"}),
            urlencode({"cookie": "a=1;b=2"}),
            urlencode({"cookie": "a=1", "path": "relative"}),
            urlencode({"cookie": "a=1", "max_age": "abc"}),
            urlencode({"cookie": "a=1", "samesite": "weird"}),
            urlencode({"cookie": "a=1", "domain": "bad domain"}),
            urlencode({"cookie": "a=1\r\nX-Injected: 1"}),
        ]
        for query in cases:
            with self.subTest(query=query):
                status, _, raw = self._request("GET", "/cookies/set?" + query)
                self.assertEqual(status, 400)
                self.assertIn("error", json.loads(raw))

    def test_cookie_clear(self):
        query = urlencode([("name", "sid"), ("name", "theme")])
        status, headers, raw = self._request_with_headers("GET", "/cookies/clear?" + query)
        self.assertEqual(status, 200)
        self.assertEqual(
            self._set_cookie_headers(headers),
            ["sid=; Max-Age=0; Path=/", "theme=; Max-Age=0; Path=/"],
        )
        self.assertEqual(json.loads(raw)["cleared"], 2)
        status, _, _ = self._request("GET", "/cookies/clear")
        self.assertEqual(status, 400)
        status, _, _ = self._request("GET", "/cookies/clear?" + urlencode({"name": "bad name"}))
        self.assertEqual(status, 400)

    def test_cookie_echo_single_and_multi(self):
        status, _, raw = self._request("GET", "/cookies")
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["cookie"], "")
        self.assertEqual(data["cookie_headers"], [])
        self.assertEqual(data["cookie_pairs"], [])
        self.assertEqual(data["cookies"], {})
        self.assertEqual(data["cookie_count"], 0)
        self.assertEqual(data["cookie_header_count"], 0)

        status, _, raw = self._request("GET", "/cookies", headers={"Cookie": "sid=abc"})
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["cookie"], "sid=abc")
        self.assertEqual(data["cookie_headers"], ["sid=abc"])
        self.assertEqual(data["cookies"], {"sid": "abc"})
        self.assertEqual(data["cookie_pairs"], [{"name": "sid", "value": "abc"}])
        self.assertEqual(data["cookie_count"], 1)

        status, _, raw = self._request(
            "GET", "/cookies", headers={"Cookie": "a=1; b=2; token=x=y; b=3"}
        )
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["cookie"], "a=1; b=2; token=x=y; b=3")
        self.assertEqual(data["cookie_count"], 4)
        self.assertEqual(
            data["cookie_pairs"],
            [
                {"name": "a", "value": "1"},
                {"name": "b", "value": "2"},
                {"name": "token", "value": "x=y"},
                {"name": "b", "value": "3"},
            ],
        )
        # 同名多值在 map 里取最后一条
        self.assertEqual(data["cookies"], {"a": "1", "b": "3", "token": "x=y"})

    def test_cookie_echo_multiple_header_lines(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.putrequest("GET", "/cookies")
            conn.putheader("Cookie", "a=1")
            conn.putheader("Cookie", "b=2")
            conn.endheaders()
            resp = conn.getresponse()
            raw = resp.read()
            status = resp.status
        finally:
            conn.close()
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["cookie_headers"], ["a=1", "b=2"])
        self.assertEqual(data["cookie_header_count"], 2)
        self.assertEqual(data["cookie"], "a=1; b=2")
        self.assertEqual(data["cookie_count"], 2)
        self.assertEqual(
            data["cookie_pairs"],
            [
                {"name": "a", "value": "1"},
                {"name": "b", "value": "2"},
            ],
        )


class DemoServerStartupTest(unittest.TestCase):
    def test_bind_does_not_call_reverse_dns(self):
        # HTTPServer.server_bind() normally calls socket.getfqdn(host), which
        # stalls for tens of seconds on GitHub's macOS runners before listen().
        with mock.patch("socket.getfqdn", side_effect=AssertionError("reverse DNS lookup on bind")) as getfqdn:
            server = create_server("127.0.0.1", 0)
            try:
                self.assertEqual(server.server_name, "127.0.0.1")
                self.assertEqual(server.server_port, server.server_address[1])
                self.assertGreater(server.server_port, 0)
            finally:
                server.server_close()
            getfqdn.assert_not_called()


if __name__ == "__main__":
    unittest.main()
