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
    BadChunked(_) => "bad-chunked"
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
    Decompress(_) => "decompress"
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

///|
test "response: 重复且不等的 Content-Length 报 BadResponse" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nContent-Length: 5\r\n\r\nabc", "",
  )
  assert_eq(err_of(raw), "bad response: conflicting content-length: 3 vs 5")
  let comma = fixture("HTTP/1.1 200 OK\r\nContent-Length: 3, 5\r\n\r\nabc", "")
  assert_eq(err_of(comma), "bad response: conflicting content-length: 3 vs 5")
}

///|
test "response: 相同值的重复 Content-Length 照收" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nContent-Length: 3\r\n\r\nabc", "",
  )
  assert_eq(@http_client.parse_response_bytes(raw).text(), "abc")
}

///|
test "response: 负 / 非数字 / 越界的 Content-Length 报 BadResponse" {
  assert_eq(
    err_of(fixture("HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\n", "")),
    "bad response: bad content-length: -1",
  )
  assert_eq(
    err_of(fixture("HTTP/1.1 200 OK\r\nContent-Length: 12abc\r\n\r\n", "")),
    "bad response: bad content-length: 12abc",
  )
  assert_eq(
    err_of(
      fixture("HTTP/1.1 200 OK\r\nContent-Length: 99999999999\r\n\r\n", ""),
    ),
    "bad response: content-length out of range: 99999999999",
  )
}

///|
test "response: Content-Length 与 Transfer-Encoding 并存以 TE 为准并留告警" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nContent-Length: 99\r\nTransfer-Encoding: chunked\r\n\r\n",
    "4\r\nabcd\r\n0\r\n\r\n",
  )
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.text(), "abcd")
  assert_false(r.truncated)
  assert_true(
    r.timeline.any(fn(e) { e.text.contains("ignoring content-length") }),
  )
}

///|
test "response: 响应头超 max_head_bytes 报 BadResponse" {
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
  for i in 0..<200 {
    buf.write_string_utf8(
      "X-Pad-" + i.to_string() + ": " + "x".repeat(16) + "\r\n",
    )
  }
  buf.write_string_utf8("\r\n")
  let raw = buf.to_bytes()
  assert_eq(
    err_of(raw, max_head_bytes=1024),
    "bad response: response head too large",
  )
  // 上限放宽就正常解析
  let r = @http_client.parse_response_bytes(raw, max_head_bytes=1024 * 1024)
  assert_eq(r.status, 200)
}

///|
test "response: 响应头条数超上限报 BadResponse" {
  let ok_buf = @buffer.Buffer()
  ok_buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
  for _ in 0..<1024 {
    ok_buf.write_string_utf8("X: 1\r\n")
  }
  ok_buf.write_string_utf8("\r\n")
  let ok_resp = @http_client.parse_response_bytes(
    ok_buf.to_bytes(),
    max_head_bytes=64 * 1024,
  )
  assert_eq(ok_resp.headers.length(), 1024)
  let bad_buf = @buffer.Buffer()
  bad_buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
  for _ in 0..<1025 {
    bad_buf.write_string_utf8("X: 1\r\n")
  }
  bad_buf.write_string_utf8("\r\n")
  assert_eq(
    err_of(bad_buf.to_bytes(), max_head_bytes=64 * 1024),
    "bad response: too many response headers",
  )
}

///|
test "response: 找不到头结束且已超上限 → response head too large" {
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
  for i in 0..<200 {
    buf.write_string_utf8(
      "X-Pad-" + i.to_string() + ": " + "x".repeat(16) + "\r\n",
    )
  }
  assert_eq(
    err_of(buf.to_bytes(), max_head_bytes=1024),
    "bad response: response head too large",
  )
}

///|
test "response: chunked size 行超长报 BadChunked" {
  let buf = @buffer.Buffer()
  buf.write_string_utf8(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4;",
  )
  buf.write_string_utf8("x".repeat(2048))
  buf.write_string_utf8("\r\nabcd\r\n0\r\n\r\n")
  assert_true(err_of(buf.to_bytes()).contains("chunk size line too long"))
}

///|
test "response: chunked trailer 注水报 BadChunked" {
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
  buf.write_string_utf8("1\r\na\r\n0\r\n")
  for i in 0..<400 {
    buf.write_string_utf8(
      "X-T" + i.to_string() + ": " + "y".repeat(32) + "\r\n",
    )
  }
  buf.write_string_utf8("\r\n")
  assert_true(err_of(buf.to_bytes()).contains("chunked trailer too large"))
}

///|
test "response: chunked size 很大（Int32 近上限）不绕回" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "7fffffff\r\nab",
  )
  // 数据不够，纯字节入口报截断的 chunked
  assert_true(err_of(raw).contains("bad chunked body"))
}

///|
test "response: gzip 解压超 max_body_bytes 报 Decompress 并点明限额" {
  let payload = "a".repeat(64 * 1024)
  let gz = @gzip.compress(@utf8.encode(payload))
  let buf = @buffer.Buffer()
  buf.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " +
    gz.length().to_string() +
    "\r\n\r\n",
  )
  buf.write_bytesview(gz)
  let msg = err_of(buf.to_bytes(), max_body_bytes=1024)
  assert_true(msg.contains("max_body_bytes"))
}

///|
test "response: deflate 解压超 max_body_bytes 也报 Decompress 并点明限额" {
  let payload = "a".repeat(64 * 1024)
  let z = @zlib.compress(@utf8.encode(payload))
  let buf = @buffer.Buffer()
  buf.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: deflate\r\nContent-Length: " +
    z.length().to_string() +
    "\r\n\r\n",
  )
  buf.write_bytesview(z)
  let msg = err_of(buf.to_bytes(), max_body_bytes=1024)
  assert_true(msg.contains("max_body_bytes"))
}

///|
fn err_of(
  raw : Bytes,
  max_body_bytes~ : Int32 = 4 * 1024 * 1024,
  max_head_bytes~ : Int32 = 64 * 1024,
) -> String {
  let _ = ignore(
    @http_client.parse_response_bytes(raw, max_body_bytes~, max_head_bytes~),
  ) catch {
    e => return Show::to_string(e)
  }
  "no-error"
}

///|
test "response: chunk 数据后缺 CRLF 报 BadChunked" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "5\r\nhelloXX0\r\n\r\n",
  )
  assert_true(err_of(raw).contains("missing CRLF after chunk data"))
}

///|
test "response: chunk size 带正号或非十六进制字符报 BadChunked" {
  let plus = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "+5\r\nhello\r\n0\r\n\r\n",
  )
  assert_true(err_of(plus).contains("bad chunk size"))
  let neg = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "-5\r\nhello\r\n0\r\n\r\n",
  )
  assert_true(err_of(neg).contains("bad chunk size"))
}

///|
test "response: 非三位状态码报 BadResponse" {
  assert_eq(
    err_of(fixture("HTTP/1.1 -1 OK\r\n\r\n", "")),
    "bad response: bad response head",
  )
  assert_eq(
    err_of(fixture("HTTP/1.1 99999 OK\r\n\r\n", "")),
    "bad response: bad response head",
  )
  assert_eq(
    err_of(fixture("HTTP/1.1 +200 OK\r\n\r\n", "")),
    "bad response: bad response head",
  )
}

///|
test "response: Transfer-Encoding 非 chunked token 不误判为 Chunked" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: notchunked\r\nContent-Length: 2\r\n\r\n",
    "hi",
  )
  let r = @http_client.parse_response_bytes(raw)
  assert_eq(r.text(), "hi")
  assert_true(
    r.timeline.iter().any(fn(e) { e.text.contains("ignoring content-length") }),
  )
}

///|
test "response: HEAD / 204 带 Content-Encoding: gzip 且无 body 时不报错" {
  let head = fixture(
    "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 100\r\n\r\n", "",
  )
  let r1 = @http_client.parse_response_bytes(head, request_verb=Some("HEAD"))
  assert_eq(r1.body, b"")
  let no_content = fixture(
    "HTTP/1.1 204 No Content\r\nContent-Encoding: gzip\r\n\r\n", "",
  )
  let r2 = @http_client.parse_response_bytes(no_content)
  assert_eq(r2.body, b"")
}

///|
test "response: chunked size 行无 CRLF 且超长立即报 BadChunked" {
  let raw = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n",
    "x".repeat(2048),
  )
  assert_true(err_of(raw).contains("chunk size line too long"))
}

///|
test "response: 响应头含裸 LF 或缺冒号报 BadResponse" {
  let raw_lf = fixture(
    "HTTP/1.1 200 OK\r\nX-A: 1\nContent-Length: 2\r\n\r\n", "hi",
  )
  assert_eq(err_of(raw_lf), "bad response: bad response head")
  let raw_nocolon = fixture(
    "HTTP/1.1 200 OK\r\nBadHeader\r\nContent-Length: 2\r\n\r\n", "hi",
  )
  assert_eq(err_of(raw_nocolon), "bad response: bad response head")
  let raw_badname = fixture(
    "HTTP/1.1 200 OK\r\nX Bad: 1\r\nContent-Length: 2\r\n\r\n", "hi",
  )
  assert_eq(err_of(raw_badname), "bad response: bad response head")
}

///|
test "response: 负 max_body_bytes 安全截断为 0 不 panic" {
  let raw = fixture("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n", "hello")
  let r = @http_client.parse_response_bytes(raw, max_body_bytes=-1)
  assert_eq(r.body, b"")
  assert_true(r.truncated)
}

///|
test "response: 状态行与头值里的控制字符、非 token 头名被拒绝" {
  let esc = "\u{1b}[31m"
  assert_true(
    parse_fails(
      fixture(
        "HTTP/1.1 200 OK\r\nX-A: ok" + esc + "\r\nContent-Length: 2\r\n\r\n",
        "hi",
      ),
    ),
  )
  assert_true(
    parse_fails(
      fixture("HTTP/1.1 200 OK " + esc + "\r\nContent-Length: 2\r\n\r\n", "hi"),
    ),
  )
  assert_true(
    parse_fails(
      fixture("HTTP/1.1 200 OK\r\nX(Bad): 1\r\nContent-Length: 2\r\n\r\n", "hi"),
    ),
  )
  // HTAB 仍按 RFC 允许
  let ok = fixture(
    "HTTP/1.1 200 OK\r\nX-A: a\tb\r\nContent-Length: 2\r\n\r\n", "hi",
  )
  assert_eq(@http_client.parse_response_bytes(ok).header("X-A"), Some("a\tb"))
}

///|
test "response: Transfer-Encoding 严格要求 chunked 唯一且在末尾" {
  let bad_order = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, gzip\r\n\r\n0\r\n\r\n", "",
  )
  assert_true(err_of(bad_order).contains("chunked must be the final encoding"))
  let dup_chunked = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, chunked\r\n\r\n0\r\n\r\n", "",
  )
  assert_true(err_of(dup_chunked).contains("duplicate chunked"))
  let multi_hdr = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: identity\r\n\r\n0\r\n\r\n",
    "",
  )
  assert_true(err_of(multi_hdr).contains("chunked must be the final encoding"))
  let empty_te = fixture("HTTP/1.1 200 OK\r\nTransfer-Encoding:   \r\n\r\n", "")
  assert_true(err_of(empty_te).contains("empty transfer-encoding"))
  let valid_last = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n", "2\r\nhi\r\n0\r\n\r\n",
  )
  assert_eq(@http_client.parse_response_bytes(valid_last).text(), "hi")
  // 非 chunked 结尾的 TE（如仅 gzip）按 EOF 读并忽略 Content-Length
  let non_chunked = fixture(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip\r\nContent-Length: 2\r\n\r\nabcde",
    "",
  )
  let r = @http_client.parse_response_bytes(non_chunked)
  assert_eq(r.text(), "abcde")
  assert_true(
    r.timeline.iter().any(fn(e) { e.text.contains("ignoring content-length") }),
  )
}

///|
test "response: decompress_body 响应 cancelled 回调" {
  let plain = @utf8.encode("hello world ".repeat(100))
  let gz = @gzip.compress(plain)
  let z = @zlib.compress(plain)
  let d = @flate.deflate_all(plain)
  for pair in [("gzip", gz), ("deflate", z), ("deflate", d)] {
    let (enc, data) = pair
    let outcome = try {
      ignore(
        @http_client.decompress_body(enc, data, 1024 * 1024, cancelled=fn() {
          true
        }),
      )
      "no-error"
    } catch {
      Decompress(msg) => msg
      _ => "other"
    }
    assert_eq(outcome, "decompression cancelled")
  }
}
