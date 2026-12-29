#!/usr/bin/env python3
"""examples/demo_server.py 的完整单元测试。

覆盖：
- 全部标准 HTTP 方法（GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS）及自定义方法（PROPFIND/MKCOL/REPORT）
- 全部数据类型提交（none / raw(json/xml/html/text) / urlencoded / formdata(文本+文件) / 二进制 file / graphql）
- 边界与特殊路由（非法 JSON、chunked 请求体、204 无体、404/500、重定向链、重定向循环、307 保留方法与体、gzip/deflate/chunked 响应、delay）
"""

import hashlib
import http.client
import json
import threading
import unittest
import zlib
from urllib.parse import urlencode

from examples.demo_server import create_server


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


if __name__ == "__main__":
    unittest.main()
