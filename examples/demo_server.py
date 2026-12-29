#!/usr/bin/env python3
"""本地演示与测试服务端：配合 runner fixtures 及端到端测试使用。

启动方式：
    python3 examples/demo_server.py [port]   # 默认 8080

兼容原有最小路由：
- `POST /auth/login` -> 200 `{"token": "abc123", "expires_in": 3600}`
- `GET  /users`      -> 200 `{"users": [{"id": 1, "name": "ada"}]}`

通用回显与特殊路由：
- `ANY  /echo` (及 `/echo/*`) -> 回显 method、path、query、headers、body 解析结果
  支持 raw (json/xml/html/text)、urlencoded、formdata (含文件)、二进制 file、graphql
- `ANY  /status/<code>`       -> 返回指定 HTTP 状态码（204/304/HEAD 不写响应体）
- `ANY  /redirect/<n>`          -> 302 链式跳转 n 次后到 /echo（用于测重定向及过多重定向）
- `ANY  /redirect-loop`         -> 无限 302 循环跳转（触发 too many redirects）
- `ANY  /redirect-301|302|303|307|308` -> 对应状态码跳转到 /echo（测方法与 body 保留/降级）
- `GET  /gzip`                  -> `Content-Encoding: gzip` 压缩 JSON
- `GET  /deflate`               -> `Content-Encoding: deflate` 压缩 JSON
- `GET  /chunked`               -> `Transfer-Encoding: chunked` 分块响应
- `ANY  /delay/<ms>`            -> 延迟指定毫秒（上限 30000ms）后返回 /echo
"""

import hashlib
import json
import sys
import time
import zlib
from email.parser import BytesParser
from email.policy import default as email_policy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ALLOW_METHODS = "GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS, PROPFIND, MKCOL, REPORT"
MAX_DELAY_MS = 30_000


def _read_body(handler: BaseHTTPRequestHandler) -> bytes:
    """读取请求体，同时支持 Content-Length 与 Transfer-Encoding: chunked。"""
    te = handler.headers.get("Transfer-Encoding", "").lower()
    if "chunked" in te:
        chunks = []
        while True:
            size_line = handler.rfile.readline()
            if not size_line:
                break
            size_str = size_line.split(b";", 1)[0].strip()
            if not size_str:
                continue
            chunk_size = int(size_str, 16)
            if chunk_size == 0:
                # 读取可选 trailer 直到空行
                while True:
                    trailer = handler.rfile.readline()
                    if not trailer or trailer in (b"\r\n", b"\n"):
                        break
                break
            chunks.append(handler.rfile.read(chunk_size))
            handler.rfile.readline()  # 消费块尾 CRLF
        return b"".join(chunks)

    length_hdr = handler.headers.get("Content-Length")
    if not length_hdr:
        return b""
    try:
        length = max(0, int(length_hdr))
    except ValueError:
        return b""
    return handler.rfile.read(length) if length > 0 else b""


def _parse_multipart(content_type: str, raw: bytes):
    """使用标准库 email.parser 解析 multipart/form-data（兼容 Python 3.8–3.13+）。"""
    form = {}
    files = {}
    header_bytes = f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode("utf-8")
    msg = BytesParser(policy=email_policy).parsebytes(header_bytes + raw)
    if not msg.is_multipart():
        return form, files

    for part in msg.iter_parts():
        name = part.get_param("name", header="content-disposition")
        if not name:
            continue
        filename = part.get_filename()
        payload = part.get_payload(decode=True) or b""
        if filename is not None:
            files[name] = {
                "filename": filename,
                "content_type": part.get_content_type(),
                "size": len(payload),
                "sha256": hashlib.sha256(payload).hexdigest(),
                "text": payload.decode("utf-8", errors="replace"),
            }
        else:
            form[name] = payload.decode("utf-8", errors="replace")
    return form, files


def _build_echo_payload(handler: BaseHTTPRequestHandler, parsed_url, raw: bytes) -> dict:
    ct_header = handler.headers.get("Content-Type", "")
    ct_main = ct_header.split(";", 1)[0].strip().lower()
    query = {k: v[0] if len(v) == 1 else v for k, v in parse_qs(parsed_url.query, keep_blank_values=True).items()}
    headers = {k: v for k, v in handler.headers.items()}

    payload = {
        "method": handler.command,
        "path": parsed_url.path,
        "query": query,
        "headers": headers,
        "content_type": ct_header,
        "raw_size": len(raw),
        "sha256": hashlib.sha256(raw).hexdigest(),
        "data": "",
        "json": None,
        "form": {},
        "files": {},
    }

    if not raw:
        return payload

    if ct_main == "application/json" or ct_main.endswith("+json"):
        text = raw.decode("utf-8", errors="replace")
        payload["data"] = text
        try:
            payload["json"] = json.loads(text)
        except json.JSONDecodeError as exc:
            payload["json_error"] = str(exc)
    elif ct_main == "application/x-www-form-urlencoded":
        text = raw.decode("utf-8", errors="replace")
        payload["data"] = text
        parsed_form = parse_qs(text, keep_blank_values=True)
        payload["form"] = {k: v[0] if len(v) == 1 else v for k, v in parsed_form.items()}
    elif ct_main == "multipart/form-data":
        form, files = _parse_multipart(ct_header, raw)
        payload["form"] = form
        payload["files"] = files
    elif ct_main.startswith("text/") or ct_main in ("application/xml", "text/xml"):
        payload["data"] = raw.decode("utf-8", errors="replace")
    else:
        # 二进制文件（如 application/octet-stream / image/png 等）
        payload["data"] = raw.decode("utf-8", errors="replace")

    return payload


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send_bytes(self, status: int, body: bytes, content_type: str = "application/json", extra_headers=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD" and status not in (204, 304) and not (100 <= status < 200):
            self.wfile.write(body)

    def _send_json(self, status: int, obj: dict, extra_headers=None):
        self._send_bytes(status, json.dumps(obj, ensure_ascii=False).encode("utf-8"), "application/json", extra_headers)

    def _send_redirect(self, status: int, location: str):
        body = json.dumps({"redirect": location, "status": status}).encode("utf-8")
        self._send_bytes(status, body, "application/json", {"Location": location})

    def _send_chunked(self, chunks: list[bytes]):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Connection", "close")
        self.end_headers()
        if self.command == "HEAD":
            return
        for chunk in chunks:
            if not chunk:
                continue
            self.wfile.write(f"{len(chunk):x}\r\n".encode("ascii"))
            self.wfile.write(chunk)
            self.wfile.write(b"\r\n")
        self.wfile.write(b"0\r\n\r\n")

    def _dispatch(self):
        raw = _read_body(self)
        parsed = urlparse(self.path)
        path = parsed.path

        # 1. 兼容原有最小路由
        if path == "/auth/login" and self.command == "POST":
            self._send_json(200, {"token": "abc123", "expires_in": 3600})
            return
        if path == "/users" and self.command == "GET":
            self._send_json(200, {"users": [{"id": 1, "name": "ada"}]})
            return

        # 2. OPTIONS 预检支持
        if self.command == "OPTIONS" and path == "/options":
            self._send_bytes(204, b"", "text/plain", {"Allow": ALLOW_METHODS})
            return

        # 3. 通用回显路由
        if path == "/echo" or path.startswith("/echo/"):
            echo = _build_echo_payload(self, parsed, raw)
            extra = {"Allow": ALLOW_METHODS} if self.command == "OPTIONS" else None
            self._send_json(200, echo, extra)
            return

        # 4. 自定义状态码路由 /status/<code>
        if path.startswith("/status/"):
            code_str = path[len("/status/"):].strip("/")
            try:
                code = int(code_str)
            except ValueError:
                self._send_json(400, {"error": f"invalid status code: {code_str}"})
                return
            if not (200 <= code <= 599):
                self._send_json(400, {"error": f"unsupported status code: {code}"})
                return
            if code in (204, 304):
                self._send_bytes(code, b"", "text/plain")
            else:
                self._send_json(code, {"status": code, "method": self.command, "path": path})
            return

        # 5. 重定向路由
        if path == "/redirect-loop":
            self._send_redirect(302, "/redirect-loop")
            return
        if path.startswith("/redirect/"):
            n_str = path[len("/redirect/"):].strip("/")
            try:
                n = int(n_str)
            except ValueError:
                self._send_json(400, {"error": f"invalid redirect count: {n_str}"})
                return
            if n <= 1:
                self._send_redirect(302, "/echo?from=redirect")
            else:
                self._send_redirect(302, f"/redirect/{n - 1}")
            return
        if path in ("/redirect-301", "/redirect-302", "/redirect-303", "/redirect-307", "/redirect-308"):
            code = int(path.rsplit("-", 1)[1])
            self._send_redirect(code, "/echo?from=redirect-" + str(code))
            return

        # 6. 压缩与分块路由
        if path == "/gzip":
            compressed = zlib.compress(
                json.dumps({"gzipped": True, "method": self.command}).encode("utf-8"),
                level=6,
                wbits=16 + zlib.MAX_WBITS,
            )
            self._send_bytes(200, compressed, "application/json", {"Content-Encoding": "gzip"})
            return
        if path == "/deflate":
            compressed = zlib.compress(
                json.dumps({"deflated": True, "method": self.command}).encode("utf-8"),
            )
            self._send_bytes(200, compressed, "application/json", {"Content-Encoding": "deflate"})
            return
        if path == "/chunked":
            body = json.dumps({"chunked": True, "method": self.command}).encode("utf-8")
            mid = max(1, len(body) // 2)
            self._send_chunked([body[:mid], body[mid:]])
            return

        # 7. 延迟路由 /delay/<ms>
        if path.startswith("/delay/"):
            ms_str = path[len("/delay/"):].strip("/")
            try:
                ms = max(0, min(MAX_DELAY_MS, int(ms_str)))
            except ValueError:
                self._send_json(400, {"error": f"invalid delay ms: {ms_str}"})
                return
            if ms > 0:
                time.sleep(ms / 1000.0)
            echo = _build_echo_payload(self, parsed, raw)
            echo["delayed_ms"] = ms
            self._send_json(200, echo)
            return

        # 8. 未匹配路径返回 404
        self._send_json(404, {"error": "not found", "method": self.command, "path": path})

    def handle_one_request(self):
        """重写分发以支持任意合法 HTTP 方法（含 PROPFIND / MKCOL / 自定义方法）。"""
        try:
            self.raw_requestline = self.rfile.readline(65537)
            if len(self.raw_requestline) > 65536:
                self.requestline = ""
                self.request_version = ""
                self.command = ""
                self.send_error(414)
                return
            if not self.raw_requestline:
                self.close_connection = True
                return
            if not self.parse_request():
                return
            self._dispatch()
            self.wfile.flush()
        except TimeoutError as e:
            self.log_error("Request timed out: %r", e)
            self.close_connection = True

    def log_message(self, *args):
        pass


def create_server(host: str = "127.0.0.1", port: int = 8080) -> ThreadingHTTPServer:
    return ThreadingHTTPServer((host, port), Handler)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    server = create_server("127.0.0.1", port)
    actual_port = server.server_address[1]
    print(f"demo server on http://127.0.0.1:{actual_port}", flush=True)
    server.serve_forever()
