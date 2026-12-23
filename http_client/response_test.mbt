///|
/// 手工构造的响应字节流 fixture。
fn fixture(head : String, body : String) -> Bytes {
  @utf8.encode(head + body)
}

///|
test "response: Content-Length 模式 + 多值头合并 + 大小写不敏感" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\n" +
    "Content-Type: application/json; charset=utf-8\r\n" +
    "Set-Cookie: a=1\r\n" +
    "set-cookie: b=2\r\n" +
    "Content-Length: 7\r\n\r\n",
    "{\"a\":1}",
  )
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.status, 200)
  assert_eq(r.reason, "OK")
  assert_eq(r.http_version, "HTTP/1.1")
  assert_eq(r.text(), "{\"a\":1}")
  assert_eq(r.encoded_size, 7)
  assert_false(r.truncated)
  assert_eq(r.content_type(), "application/json")
  // 多值同名头合并成逗号连接
  assert_eq(r.header("Set-Cookie"), Some("a=1, b=2"))
  assert_eq(r.headers_all("SET-COOKIE").length(), 2)
  assert_eq(r.header("content-length"), Some("7"))
}

///|
test "response: chunked 模式（含扩展、多块、结尾 trailer）" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n" +
    "Content-Type: text/plain\r\n\r\n",
    "5;ext=1\r\nhello\r\n" + "6\r\n world\r\n" + "0\r\nX-Trailer: t\r\n\r\n",
  )
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.status, 200)
  assert_eq(r.text(), "hello world")
  assert_eq(r.encoded_size, 11)
  assert_false(r.truncated)
}

///|
test "response: chunked 截断在 max_body_bytes" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "4\r\nabcd\r\n4\r\nefgh\r\n0\r\n\r\n",
  )
  let r = @http_client.parse_response_bytes(raw, max_body_bytes=6)
  assert_eq(r.text(), "abcdef")
  assert_true(r.truncated)
}

///|
test "response: chunked 中途断掉要报 BadChunked" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "5\r\nhel",
  )
  let err = try {
    ignore(@http_client.parse_response_bytes(raw))
    "no-error"
  } catch {
    @http_client.BadChunked(_) => "bad-chunked"
    _ => "other"
  }
  assert_eq(err, "bad-chunked")
}

///|
test "response: 没有长度信息时读到 EOF" {
  let raw = fixture("HTTP/1.0 200 OK\r\n\r\n", "until-eof")
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.text(), "until-eof")
  assert_false(r.truncated)
}

///|
test "response: Content-Length 比实际数据多时标记截断" {
  let raw = fixture("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n", "abc")
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.text(), "abc")
  assert_true(r.truncated)
}

///|
test "response: 204 / HEAD 响应没有 body" {
  let raw = fixture("HTTP/1.1 204 No Content\r\n\r\n", "ignored")
  let r = @http_client.parse_response_bytes(raw, request_verb=Some("DELETE"))
  assert_eq(r.status, 204)
  assert_eq(r.text(), "")
  let head = fixture("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n", "x")
  let h = @http_client.parse_response_bytes(head, request_verb=Some("HEAD"))
  assert_eq(h.text(), "")
  assert_false(h.truncated)
}

///|
test "response: gzip 解压" {
  let payload = "gzip payload 中文 1234567890"
  let gz = @gzip.compress(@utf8.encode(payload))
  let raw = @buffer.Buffer()
  raw.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " +
    gz.length().to_string() +
    "\r\n\r\n",
  )
  raw.write_bytesview(gz)
  let r = @http_client.parse_response_bytes(raw.to_bytes())
  assert_eq(r.text(), payload)
  assert_eq(r.encoded_size, gz.length())
  assert_eq(r.header("Content-Encoding"), Some("gzip"))
}

///|
test "response: deflate（zlib 包装与裸 deflate）都能解" {
  let payload = "deflate payload 中文 1234567890"
  let plain = @utf8.encode(payload)
  // zlib 包装
  let z = @zlib.compress(plain)
  let raw_z = @buffer.Buffer()
  raw_z.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: deflate\r\nContent-Length: " +
    z.length().to_string() +
    "\r\n\r\n",
  )
  raw_z.write_bytesview(z)
  assert_eq(@http_client.parse_response_bytes(raw_z.to_bytes()).text(), payload)
  // 裸 deflate
  let d = @flate.deflate_all(plain)
  let raw_d = @buffer.Buffer()
  raw_d.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: deflate\r\nContent-Length: " +
    d.length().to_string() +
    "\r\n\r\n",
  )
  raw_d.write_bytesview(d)
  assert_eq(@http_client.parse_response_bytes(raw_d.to_bytes()).text(), payload)
}

///|
test "response: 坏的 gzip 报 Decompress" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 5\r\n\r\n", "notgz",
  )
  let err = try {
    ignore(@http_client.parse_response_bytes(raw))
    "no-error"
  } catch {
    @http_client.Decompress(_) => "decompress"
    _ => "other"
  }
  assert_eq(err, "decompress")
}

///|
test "response: 未知 Content-Encoding 原样返回" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nContent-Encoding: br\r\nContent-Length: 3\r\n\r\n", "abc",
  )
  assert_eq(@http_client.parse_response_bytes(raw).text(), "abc")
}

///|
test "response: 非文本响应字节不丢（二进制按原字节保留）" {
  let raw = @buffer.Buffer()
  raw.write_string_utf8("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n")
  raw.write_bytesview(b"\x00\x01\xff\xfe")
  let r = @http_client.parse_response_bytes(raw.to_bytes())
  assert_eq(r.body.length(), 4)
  assert_eq(r.body[2], b'\xff')
}

///|
test "response: 坏的状态行报 BadResponse" {
  let raw = fixture("NONSENSE\r\n\r\n", "")
  assert_true(parse_fails(raw))
  let raw2 = fixture("HTTP/1.1 abc OK\r\n\r\n", "")
  assert_true(parse_fails(raw2))
}

///|
fn parse_fails(raw : Bytes) -> Bool {
  let _ = ignore(@http_client.parse_response_bytes(raw)) catch {
    _ => return true
  }
  false
}

///|
test "response: hex_dump 前 16 字节" {
  let data = @buffer.Buffer()
  data.write_bytesview(b"Hi\x00")
  let dump = @http_client.hex_dump(data.to_bytes(), 64)
  assert_true(dump.has_prefix("0000  48 69 00 "))
  assert_true(dump.contains("Hi."))
}

///|
test "response: 头不完整时 parse_response_head 返回 None" {
  assert_true(
    @http_client.parse_response_head(b"HTTP/1.1 200 OK\r\nA: 1\r\n") is None,
  )
  assert_true(
    @http_client.parse_response_head(b"HTTP/1.1 200 OK\r\n\r\n") is Some(_),
  )
}
