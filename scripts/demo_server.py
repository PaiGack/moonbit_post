#!/usr/bin/env python3
"""本地演示与测试服务端：配合 runner fixtures 及端到端测试使用。

启动方式：
    python3 scripts/demo_server.py [port]   # 默认 8080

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
- `GET  /sse`                   -> `text/event-stream` SSE 事件流（支持 `count`、`delay_ms` 查询参数）
- `GET  /ws`                    -> RFC 6455 WebSocket 回显（文本返回 `echo:<text>`，二进制原样回显，支持 Ping/Close）

Cookie 路由：
- `ANY  /cookies/set`           -> 按查询参数写 `Set-Cookie`：重复 `cookie=name=value` 时每个值一条
  独立 `Set-Cookie` 头（单值/多值均可）；可选 `path`（默认 `/`）、`domain`、`max_age`、
  `expires`、`secure`、`httponly`、`samesite` 统一套用到本次所有 Cookie
- `ANY  /cookies/clear`         -> 删除 Cookie：重复 `name=<cookie>`，每个回一条
  `name=; Max-Age=0; Path=<path>`（`path` 默认 `/`）
- `GET  /cookies`               -> 回显请求 Cookie：`cookie`（合并值）、`cookie_headers`（原始
  请求头逐行）、`cookies`（name→value，重复取最后）、`cookie_pairs`（有序 name/value 对，
  保留同名多值）、`cookie_count`、`cookie_header_count`
"""

import base64
import hashlib
import json
import socketserver
import struct
import sys
import time
import zlib
from email.parser import BytesParser
from email.policy import default as email_policy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ALLOW_METHODS = "GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS, PROPFIND, MKCOL, REPORT"
MAX_DELAY_MS = 30_000
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def _read_exact(rfile, n: int) -> bytes:
    """从流中精确读取 n 字节，遇到 EOF 返回空字节串。"""
    if n <= 0:
        return b""
    buf = bytearray()
    while len(buf) < n:
        chunk = rfile.read(n - len(buf))
        if not chunk:
            return b""
        buf.extend(chunk)
    return bytes(buf)


def _ws_recv_frame(rfile):
    """读取一个 RFC 6455 WebSocket 帧，返回 (fin, opcode, payload) 或 None（EOF）。"""
    header = _read_exact(rfile, 2)
    if len(header) < 2:
        return None
    b1, b2 = header[0], header[1]
    fin = (b1 & 0x80) != 0
    opcode = b1 & 0x0F
    masked = (b2 & 0x80) != 0
    length = b2 & 0x7F

    if length == 126:
        ext = _read_exact(rfile, 2)
        if len(ext) < 2:
            return None
        length = struct.unpack("!H", ext)[0]
    elif length == 127:
        ext = _read_exact(rfile, 8)
        if len(ext) < 8:
            return None
        length = struct.unpack("!Q", ext)[0]

    mask_key = _read_exact(rfile, 4) if masked else b""
    if masked and len(mask_key) < 4:
        return None

    payload = _read_exact(rfile, length)
    if len(payload) < length:
        return None

    if masked:
        payload = bytes(b ^ mask_key[i & 3] for i, b in enumerate(payload))

    return fin, opcode, payload


def _ws_build_frame(opcode: int, payload: bytes = b"", fin: bool = True) -> bytes:
    """构造服务端发出的非掩码 RFC 6455 WebSocket 帧。"""
    first = (0x80 if fin else 0) | (opcode & 0x0F)
    n = len(payload)
    if n < 126:
        header = bytes([first, n])
    elif n <= 0xFFFF:
        header = struct.pack("!BBH", first, 126, n)
    else:
        header = struct.pack("!BBQ", first, 127, n)
    return header + payload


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


_COOKIE_TOKEN_EXTRA = "!#$%&'*+-.^_`|~"


def _cookie_name_ok(name: str) -> bool:
    if not name:
        return False
    for ch in name:
        if ch.isascii() and (ch.isalnum() or ch in _COOKIE_TOKEN_EXTRA):
            continue
        return False
    return True


def _cookie_value_ok(value: str) -> bool:
    for ch in value:
        code = ord(ch)
        if code < 0x20 or code > 0x7E or ch == ";":
            return False
    return True


def _cookie_attr_text_ok(value: str) -> bool:
    for ch in value:
        code = ord(ch)
        if code < 0x20 or code > 0x7E or ch == ";":
            return False
    return True


def _cookie_domain_ok(domain: str) -> bool:
    if not domain:
        return False
    for ch in domain:
        code = ord(ch)
        if code <= 32 or code >= 127:
            return False
        if ch in ";,/()@":
            return False
    return True


def _query_flag(query: dict, key: str) -> bool:
    if key not in query:
        return False
    raw = query[key][0].strip().lower()
    if raw == "":
        return True
    return raw in ("1", "true", "yes", "on")


def _parse_cookie_request(values: list[str]) -> dict:
    """解析请求里的所有 `Cookie` 头（支持单行多对与多行同名头）。"""
    pairs = []
    for raw in values:
        for part in raw.split(";"):
            trimmed = part.strip()
            if not trimmed:
                continue
            if "=" in trimmed:
                name, value = trimmed.split("=", 1)
                pairs.append({"name": name.strip(), "value": value.strip()})
            else:
                pairs.append({"name": trimmed, "value": ""})
    cookies = {}
    for pair in pairs:
        cookies[pair["name"]] = pair["value"]
    combined = "; ".join(v.strip() for v in values if v.strip())
    return {
        "cookie": combined,
        "cookie_headers": list(values),
        "cookies": cookies,
        "cookie_pairs": pairs,
        "cookie_count": len(pairs),
        "cookie_header_count": len(values),
    }


def _build_set_cookie_headers(query: dict):
    """把查询参数变成 Set-Cookie 头列表；返回 (headers, error)。"""
    raw_cookies = query.get("cookie", [])
    if not raw_cookies:
        return None, "missing cookie=name=value query parameter"
    path = query.get("path", ["/"])[0]
    if not path.startswith("/") or not _cookie_attr_text_ok(path):
        return None, f"invalid cookie path: {path}"
    domain = query.get("domain", [""])[0]
    if domain and not _cookie_domain_ok(domain):
        return None, f"invalid cookie domain: {domain}"
    max_age = None
    if "max_age" in query:
        raw = query["max_age"][0].strip()
        try:
            max_age = int(raw)
        except ValueError:
            return None, f"invalid max_age: {raw}"
    expires = query.get("expires", [""])[0]
    if expires and not _cookie_attr_text_ok(expires):
        return None, f"invalid expires: {expires}"
    same_site = ""
    if "samesite" in query or "same_site" in query:
        raw = (query.get("samesite") or query.get("same_site"))[0].strip()
        canonical = {"lax": "Lax", "strict": "Strict", "none": "None"}.get(raw.lower())
        if canonical is None:
            return None, f"invalid samesite: {raw}"
        same_site = canonical
    secure = _query_flag(query, "secure")
    http_only = _query_flag(query, "httponly") or _query_flag(query, "http_only")
    headers = []
    for raw_cookie in raw_cookies:
        if "=" not in raw_cookie:
            return None, f"invalid cookie pair: {raw_cookie}"
        name, value = raw_cookie.split("=", 1)
        name = name.strip()
        if not _cookie_name_ok(name) or not _cookie_value_ok(value):
            return None, f"invalid cookie pair: {raw_cookie}"
        parts = [f"{name}={value}", f"Path={path}"]
        if domain:
            parts.append(f"Domain={domain}")
        if max_age is not None:
            parts.append(f"Max-Age={max_age}")
        if expires:
            parts.append(f"Expires={expires}")
        if secure:
            parts.append("Secure")
        if http_only:
            parts.append("HttpOnly")
        if same_site:
            parts.append(f"SameSite={same_site}")
        headers.append("; ".join(parts))
    return headers, None


def _build_clear_cookie_headers(query: dict):
    """把查询参数变成删除 Cookie 的 Set-Cookie 头；返回 (headers, error)。"""
    names = query.get("name", [])
    if not names:
        return None, "missing name=<cookie> query parameter"
    path = query.get("path", ["/"])[0]
    if not path.startswith("/") or not _cookie_attr_text_ok(path):
        return None, f"invalid cookie path: {path}"
    headers = []
    for raw_name in names:
        name = raw_name.strip()
        if not _cookie_name_ok(name):
            return None, f"invalid cookie name: {name}"
        headers.append(f"{name}=; Max-Age=0; Path={path}")
    return headers, None


def _iter_header_items(extra_headers):
    if not extra_headers:
        return []
    if hasattr(extra_headers, "items"):
        return list(extra_headers.items())
    return list(extra_headers)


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
        for k, v in _iter_header_items(extra_headers):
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

    def _handle_sse(self, parsed):
        qs = parse_qs(parsed.query, keep_blank_values=True)
        try:
            count = max(0, min(100, int(qs.get("count", ["3"])[0])))
        except ValueError:
            self._send_json(400, {"error": "invalid sse count"})
            return
        try:
            delay_ms = max(0, min(5000, int(qs.get("delay_ms", ["0"])[0])))
        except ValueError:
            self._send_json(400, {"error": "invalid sse delay_ms"})
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.flush()
        if self.command == "HEAD":
            return

        try:
            self.wfile.write(b": connected\n\n")
            self.wfile.flush()
            for i in range(1, count + 1):
                if delay_ms > 0:
                    time.sleep(delay_ms / 1000.0)
                event = f"id: {i}\nevent: message\ndata: event-{i}\n\n".encode("utf-8")
                self.wfile.write(event)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            self.close_connection = True

    def _handle_ws(self):
        upgrade = self.headers.get("Upgrade", "").lower()
        connection = self.headers.get("Connection", "").lower()
        ws_key = self.headers.get("Sec-WebSocket-Key", "").strip()
        if upgrade != "websocket" or "upgrade" not in connection or not ws_key:
            self._send_json(400, {"error": "missing websocket upgrade headers"})
            return

        accept = base64.b64encode(
            hashlib.sha1((ws_key + WS_GUID).encode("ascii")).digest()
        ).decode("ascii")
        resp = (
            "HTTP/1.1 101 Switching Protocols\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Accept: {accept}\r\n\r\n"
        ).encode("ascii")
        self.wfile.write(resp)
        self.wfile.flush()
        self.close_connection = True

        frag_opcode = None
        frag_buf = bytearray()
        try:
            while True:
                frame = _ws_recv_frame(self.rfile)
                if frame is None:
                    break
                fin, opcode, payload = frame

                if opcode == 0x8:  # Close
                    code = struct.unpack("!H", payload[:2])[0] if len(payload) >= 2 else 1000
                    self.wfile.write(_ws_build_frame(0x8, struct.pack("!H", code)))
                    self.wfile.flush()
                    break
                if opcode == 0x9:  # Ping
                    self.wfile.write(_ws_build_frame(0xA, payload))
                    self.wfile.flush()
                    continue
                if opcode == 0xA:  # Pong
                    continue

                if opcode in (0x1, 0x2):
                    if fin:
                        msg_opcode, msg_data = opcode, payload
                    else:
                        frag_opcode = opcode
                        frag_buf = bytearray(payload)
                        continue
                elif opcode == 0x0 and frag_opcode is not None:
                    frag_buf.extend(payload)
                    if not fin:
                        continue
                    msg_opcode, msg_data = frag_opcode, bytes(frag_buf)
                    frag_opcode = None
                    frag_buf = bytearray()
                else:
                    continue

                if msg_opcode == 0x1:
                    text = msg_data.decode("utf-8", errors="replace")
                    reply = f"echo:{text}".encode("utf-8")
                    self.wfile.write(_ws_build_frame(0x1, reply))
                elif msg_opcode == 0x2:
                    self.wfile.write(_ws_build_frame(0x2, msg_data))
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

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

        # 4.5. Cookie 路由
        if path == "/cookies":
            values = self.headers.get_all("Cookie", [])
            self._send_json(200, _parse_cookie_request(values))
            return
        if path == "/cookies/set":
            query = parse_qs(parsed.query, keep_blank_values=True)
            headers, error = _build_set_cookie_headers(query)
            if error is not None:
                self._send_json(400, {"error": error})
                return
            self._send_json(
                200,
                {"set_cookie_count": len(headers), "set_cookie": headers},
                [("Set-Cookie", header) for header in headers],
            )
            return
        if path == "/cookies/clear":
            query = parse_qs(parsed.query, keep_blank_values=True)
            headers, error = _build_clear_cookie_headers(query)
            if error is not None:
                self._send_json(400, {"error": error})
                return
            self._send_json(
                200,
                {"cleared": len(headers), "set_cookie": headers},
                [("Set-Cookie", header) for header in headers],
            )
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

        # 7.5. SSE 与 WebSocket 路由
        if path == "/sse" and self.command in ("GET", "HEAD"):
            self._handle_sse(parsed)
            return
        if path == "/ws" and self.command == "GET":
            self._handle_ws()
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


class DemoHTTPServer(ThreadingHTTPServer):
    """ThreadingHTTPServer that skips the reverse-DNS lookup on bind.

    ``http.server.HTTPServer.server_bind`` calls ``socket.getfqdn(host)`` only to
    fill the informational ``server_name`` field. On hosts with no PTR record
    for loopback (notably GitHub's macOS runners) that lookup can block for tens
    of seconds *before* the socket starts listening, which makes startup wait
    time out. The bound host is enough here.
    """

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = host
        self.server_port = port


def create_server(host: str = "127.0.0.1", port: int = 8080) -> ThreadingHTTPServer:
    return DemoHTTPServer((host, port), Handler)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    server = create_server("127.0.0.1", port)
    actual_port = server.server_address[1]
    print(f"demo server on http://127.0.0.1:{actual_port}", flush=True)
    server.serve_forever()
