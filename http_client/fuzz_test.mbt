///|
/// 边界模糊测试（2.2 恶意 HTTP 服务 / 2.4 解析边界）：
/// 用固定种子的 xorshift PRNG 生成随机/结构化/变异输入，断言
/// 「不 panic、不超时挂死、成功结果满足安全不变量、错误类型可预期」。
///
/// 固定种子保证失败可复现；修改生成器后同一组种子可重复跑。

///|
struct FuzzRng {
  mut state : UInt64
}

///|
fn FuzzRng::new(seed : UInt64) -> FuzzRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FuzzRng::next(self : FuzzRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FuzzRng::below(self : FuzzRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FuzzRng::pick(self : FuzzRng, pool : String) -> Char {
  let n = pool.char_length()
  if n <= 0 {
    return 'a'
  }
  match pool.get_char(self.below(n)) {
    Some(ch) => ch
    None => 'a'
  }
}

///|
fn FuzzRng::text(self : FuzzRng, pool : String, max_len : Int32) -> String {
  let len = self.below(max_len + 1)
  let buf = StringBuilder()
  for _ in 0..<len {
    buf.write_char(self.pick(pool))
  }
  buf.to_string()
}

///|
fn fuzz_random_bytes(rng : FuzzRng, max_len : Int32) -> Bytes {
  let len = rng.below(max_len + 1)
  let buf = @buffer.Buffer()
  for _ in 0..<len {
    buf.write_byte(rng.next().to_byte())
  }
  buf.to_bytes()
}

///|
/// 成功解析后响应头名必须仍是 RFC 7230 token（无冒号/空格/分隔符）。
fn fz_header_name_safe(name : String) -> Bool {
  if name.is_empty() {
    return false
  }
  for ch in name {
    let c = ch.to_int()
    if c <= 32 || c >= 127 {
      return false
    }
    match ch {
      ':'
      | '('
      | ')'
      | '<'
      | '>'
      | '@'
      | ','
      | ';'
      | '\\'
      | '"'
      | '/'
      | '['
      | ']'
      | '?'
      | '='
      | '{'
      | '}' => return false
      _ => ()
    }
  }
  true
}

///|
/// 成功解析后头值 / 状态短语只允许 HTAB 与可见字符（无 C0/C1/DEL 控制符）。
fn fz_text_safe(text : String) -> Bool {
  for ch in text {
    let c = ch.to_int()
    if c == 0x09 {
      continue
    }
    if c < 0x20 || c == 0x7f || (c >= 0x80 && c <= 0x9f) {
      return false
    }
  }
  true
}

///|
/// 结构化/随机拼装的响应头（含非法控制符与畸形头行），用来喂解析器。
fn fz_make_headish(rng : FuzzRng) -> Bytes {
  let status_pool = "HTTP/1.1 200 OK\r\nHTTP/1.0 204 No Content\r\nHTTP/1.1 302 Found\r\n\r\n\t\u{1b}\u{0}"
  let line_pool = "Content-Length: 3\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\nX-Test: a\tb\n\u{1b}\u{0}:;,()"
  let name_pool = "X-TestHEADER_09\u{1b}() :"
  let value_pool = "abcXYZ0123456789 \t;,\r\n\u{1b}\u{0}\u{7f}"
  let buf = @buffer.Buffer()
  match rng.below(6) {
    0 => buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
    1 => buf.write_string_utf8("HTTP/1.0 204 No Content\r\n")
    2 => buf.write_string_utf8("HTTP/1.1 302 Found\r\n")
    3 =>
      buf.write_string_utf8(
        "HTTP/1.1 " + (100 + rng.below(900)).to_string() + " X\r\n",
      )
    4 => buf.write_string_utf8(rng.text(status_pool, 40))
    _ => buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
  }
  for _ in 0..<rng.below(6) {
    if rng.below(3) == 0 {
      buf.write_string_utf8(rng.text(line_pool, 24))
    } else {
      buf.write_string_utf8(rng.text(name_pool, 8))
      buf.write_string_utf8(": ")
      buf.write_string_utf8(rng.text(value_pool, 20))
    }
    buf.write_string_utf8("\r\n")
  }
  buf.write_string_utf8("\r\n")
  if rng.below(2) == 0 {
    buf.write_bytesview(fuzz_random_bytes(rng, 32))
  }
  buf.to_bytes()
}

///|
test "fuzz: 响应解析随机字节不 panic，成功结果满足安全不变量" {
  let rng = FuzzRng::new(0x51A7C0DEUL)
  for iter in 0..<2000 {
    let input = if iter % 3 == 0 {
      fuzz_random_bytes(rng, 192)
    } else if iter % 3 == 1 {
      fz_make_headish(rng)
    } else {
      // 看似合法的响应头 + 随机长度/编码声明
      let payload = fuzz_random_bytes(rng, 40)
      let buf = @buffer.Buffer()
      buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
      match rng.below(5) {
        0 => {
          let n = rng.below(500) - 50
          buf.write_string_utf8("Content-Length: " + n.to_string() + "\r\n")
        }
        1 => buf.write_string_utf8("Transfer-Encoding: chunked\r\n")
        2 => {
          buf.write_string_utf8("Content-Length: ")
          buf.write_string_utf8(rng.text("0123456789,-+abc ", 12))
          buf.write_string_utf8("\r\n")
        }
        3 => buf.write_string_utf8("Content-Encoding: gzip\r\n")
        _ => buf.write_string_utf8("Content-Length: 3\r\nContent-Length: 5\r\n")
      }
      buf.write_string_utf8("\r\n")
      buf.write_bytesview(payload)
      buf.to_bytes()
    }
    let max_body = match rng.below(5) {
      0 => -1
      1 => 0
      2 => 4
      3 => 64
      _ => 1024
    }
    let max_head = match rng.below(4) {
      0 => 0
      1 => 16
      2 => 128
      _ => 4096
    }
    let outcome = try {
      let resp = @http_client.parse_response_bytes(
        input,
        max_body_bytes=max_body,
        max_head_bytes=max_head,
      )
      let limit = if max_body < 0 { 0 } else { max_body }
      if resp.body.length() > limit {
        fail("body over max_body_bytes")
      }
      if resp.status < 100 || resp.status > 999 {
        fail("status out of range")
      }
      if !fz_text_safe(resp.reason) {
        fail("unsafe status reason")
      }
      for h in resp.headers {
        if !fz_header_name_safe(h.name) {
          fail("unsafe header name: " + h.name)
        }
        if !fz_text_safe(h.value) {
          fail("unsafe header value: " + h.value)
        }
      }
      Ok(())
    } catch {
      @http_client.BadResponse(_)
      | @http_client.BadChunked(_)
      | @http_client.Decompress(_) => Ok(())
      _ => Err("unexpected error type")
    }
    match outcome {
      Ok(_) => ()
      Err(msg) => fail("iter \{iter}: \{msg}")
    }
  }
}

///|
fn fz_hex(rng : FuzzRng, n : Int32) -> String {
  let text = n.to_string(radix=16)
  if rng.below(2) == 0 {
    text.to_upper()
  } else {
    text
  }
}

///|
/// 生成一份合法但形状随机的 chunked 流：块大小 1..17、大小写十六进制、
/// 可选 chunk extension 与 trailer。
fn fz_make_chunked(rng : FuzzRng, payload : Bytes) -> Bytes {
  let buf = @buffer.Buffer()
  let mut off = 0
  while off < payload.length() {
    let remain = payload.length() - off
    let max_len = if remain < 17 { remain } else { 17 }
    let len = 1 + rng.below(max_len)
    buf.write_string_utf8(fz_hex(rng, len))
    if rng.below(4) == 0 {
      buf.write_string_utf8(";ext=" + rng.below(999).to_string())
    }
    buf.write_string_utf8("\r\n")
    buf.write_bytesview(payload[off:off + len])
    buf.write_string_utf8("\r\n")
    off = off + len
  }
  buf.write_string_utf8("0\r\n")
  if rng.below(3) == 0 {
    buf.write_string_utf8("X-Trailer: " + rng.below(99).to_string() + "\r\n")
  }
  buf.write_string_utf8("\r\n")
  buf.to_bytes()
}

///|
test "fuzz: chunked 解码随机字节不 panic，结构化截断边界精确" {
  let rng = FuzzRng::new(0xC0DEC0DEUL)
  for iter in 0..<1500 {
    let max = match rng.below(6) {
      0 => -1
      1 => 0
      2 => 1
      3 => 8
      4 => 64
      _ => 1024
    }
    let limit = if max < 0 { 0 } else { max }
    if iter % 3 == 0 {
      // 随机字节：只能成功或 BadChunked，成功时输出不超过上限
      let raw = fuzz_random_bytes(rng, 96)
      let outcome = try {
        let (out, _) = @http_client.decode_chunked_bytes(raw, max)
        if out.length() > limit {
          fail("chunked output over limit")
        }
        Ok(())
      } catch {
        @http_client.BadChunked(_) => Ok(())
        _ => Err("unexpected error type")
      }
      match outcome {
        Ok(_) => ()
        Err(msg) => fail("iter \{iter}: \{msg}")
      }
    } else {
      // 结构化合法流：解出的字节与截断标记必须与「payload 截到 limit」一致
      let payload = fuzz_random_bytes(rng, 80)
      let encoded = fz_make_chunked(rng, payload)
      let (out, truncated) = @http_client.decode_chunked_bytes(encoded, max) catch {
        err =>
          fail(
            "iter \{iter}: structured chunked failed: \{@http_client.error_text(err)}",
          )
      }
      let keep = if payload.length() < limit { payload.length() } else { limit }
      let expected = payload[:keep].to_owned()
      if out != expected {
        fail("iter \{iter}: decoded payload mismatch")
      }
      if truncated != (payload.length() > limit) {
        fail("iter \{iter}: truncated flag mismatch")
      }
    }
  }
}

///|
test "fuzz: SSE 解析随机字节与随机切分不 panic，单事件不超限" {
  let rng = FuzzRng::new(0x55E0F00DUL)
  let pool = "data: event: id: retry: : \n\r\t abcXYZ0123456789{}[]中文"
  for iter in 0..<800 {
    let raw = if iter % 3 == 0 {
      fuzz_random_bytes(rng, 160)
    } else {
      let b = StringBuilder()
      for _ in 0..<rng.below(8) {
        match rng.below(7) {
          0 => b.write_string("data: ")
          1 => b.write_string("event: ")
          2 => b.write_string("id: ")
          3 => b.write_string("retry: ")
          4 => b.write_string(":")
          _ => ()
        }
        b.write_string(rng.text(pool, 24))
        if rng.below(4) == 0 {
          b.write_string("\r\n")
        } else {
          b.write_string("\n")
        }
      }
      @utf8.encode(b.to_string())
    }
    let parser = @http_client.SseParser::new()
    let events : Array[@http_client.SseEvent] = []
    let mut outcome = "ok"
    let mut off = 0
    while off < raw.length() && outcome == "ok" {
      let step = 1 + rng.below(17)
      let end = if off + step < raw.length() {
        off + step
      } else {
        raw.length()
      }
      try {
        for ev in parser.feed(raw[off:end]) {
          events.push(ev)
        }
      } catch {
        @http_client.BadResponse(_) => outcome = "limit"
        _ => outcome = "other"
      }
      off = end
    }
    if outcome == "ok" {
      try {
        for ev in parser.finish() {
          events.push(ev)
        }
      } catch {
        @http_client.BadResponse(_) => outcome = "limit"
        _ => outcome = "other"
      }
    }
    if outcome == "other" {
      fail("iter \{iter}: unexpected SSE error type")
    }
    for ev in events {
      if ev.data.length() > @http_client.max_sse_event_bytes {
        fail("iter \{iter}: SSE event data exceeds limit")
      }
    }
  }
}

///|
test "fuzz: URL 解析随机输入不 panic，成功结果可安全回写并往返" {
  let rng = FuzzRng::new(0xBADC0FFEEUL)
  let pool = "abcXYZ0123456789:/?#[]@!$&'()*+,;=%._~- \\\t\r\n\u{1b}中文"
  let schemes = [
    "", "http://", "https://", "ws://", "wss://", "ftp://", "HTTP://", "//",
  ]
  for iter in 0..<1500 {
    let scheme = schemes[rng.below(schemes.length())]
    let text = scheme + rng.text(pool, 40)
    let parsed = Ok(@http_client.HttpUrl::parse(text[:])) catch {
      @http_client.InvalidUrl(_) | @http_client.UnsupportedScheme(_) => Err(())
      _ => fail("iter \{iter}: unexpected URL error type")
    }
    match parsed {
      Err(_) => ()
      Ok(url) => {
        let target = url.request_target()
        if !target.has_prefix("/") {
          fail("iter \{iter}: target does not start with /")
        }
        for ch in target {
          let c = ch.to_int()
          if c < 33 || c > 126 {
            fail(
              "iter \{iter}: unsafe request target char \\{c} for input \\{text}",
            )
          }
        }
        let host = url.host_header()
        if host.is_empty() {
          fail("iter \{iter}: empty host header")
        }
        for ch in host {
          let c = ch.to_int()
          if c < 33 || c > 126 {
            fail("iter \{iter}: unsafe host header char \\{c}")
          }
        }
        let printed = url.to_string()
        for ch in printed {
          let c = ch.to_int()
          if c < 33 || c > 126 {
            fail("iter \{iter}: unsafe to_string char \\{c}")
          }
        }
        let again = @http_client.HttpUrl::parse(printed[:]) catch {
          err =>
            fail(
              "iter \{iter}: roundtrip parse failed for \{printed}: \{@http_client.error_text(err)}",
            )
        }
        if again.request_target() != target {
          fail("iter \{iter}: target changed after roundtrip")
        }
        if again.host_header() != host {
          fail("iter \{iter}: host header changed after roundtrip")
        }
      }
    }
  }
}

///|
/// 给网络路径随机拼一条响应（随机字节 / 畸形头 / 结构化 CL·chunked·gzip）。
fn fz_make_response(rng : FuzzRng) -> Bytes {
  match rng.below(5) {
    0 => fuzz_random_bytes(rng, 160)
    1 => fz_make_headish(rng)
    2 => {
      let payload = fuzz_random_bytes(rng, 64)
      let buf = @buffer.Buffer()
      buf.write_string_utf8("HTTP/1.1 200 OK\r\nContent-Length: ")
      if rng.below(3) == 0 {
        buf.write_string_utf8(
          (payload.length() + rng.below(30) - 10).to_string(),
        )
      } else {
        buf.write_string_utf8(payload.length().to_string())
      }
      buf.write_string_utf8("\r\n\r\n")
      buf.write_bytesview(payload)
      buf.to_bytes()
    }
    3 => {
      let payload = fuzz_random_bytes(rng, 64)
      let buf = @buffer.Buffer()
      buf.write_string_utf8(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n",
      )
      buf.write_bytesview(fz_make_chunked(rng, payload))
      buf.to_bytes()
    }
    _ => {
      let payload = fuzz_random_bytes(rng, 32)
      let buf = @buffer.Buffer()
      buf.write_string_utf8(
        "HTTP/1.1 200 OK\r\nContent-Length: " +
        payload.length().to_string() +
        "\r\nContent-Encoding: gzip\r\n\r\n",
      )
      buf.write_bytesview(payload)
      buf.to_bytes()
    }
  }
}

///|
async test "fuzz: 本地服务器随机/畸形响应经网络路径有界返回不 panic" {
  let (server, port) = start_server()
  defer server.close()
  let rng = FuzzRng::new(0x0BADC0DEUL)
  let responses : Array[Bytes] = []
  for _ in 0..<40 {
    responses.push(fz_make_response(rng))
  }
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      for resp in responses {
        serve_once(server, resp)
      }
    }
    for i, _resp in responses {
      let max_body = match i % 4 {
        0 => 0
        1 => 1
        2 => 8
        _ => 64
      }
      let url = @http_client.HttpUrl::parse(
        "http://127.0.0.1:" + port.to_string() + "/fuzz/" + i.to_string(),
      )
      let opts = @http_client.RequestOptions::default()
        .with_timeout(400)
        .with_connect_timeout(200)
        .with_max_body_bytes(max_body)
      let started = @async.now()
      let outcome = try {
        let resp = @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        )
        Ok(resp.body.length())
      } catch {
        err => {
          if @http_client.error_text(err).is_empty() {
            fail("empty error text on case \{i}")
          }
          Err(())
        }
      }
      match outcome {
        Ok(len) =>
          if len > max_body {
            fail("case \{i}: network body over max_body_bytes")
          }
        Err(_) => ()
      }
      if @async.now() - started >= 3000L {
        fail("case \{i}: network path took too long")
      }
    }
  }
}

///|
async test "fuzz: 随机 timeout_ms 下慢响应命中 Timeout、快响应正常返回" {
  let (server, port) = start_server()
  defer server.close()
  let rng = FuzzRng::new(0x71E0B0A7UL)
  // (timeout_ms, server_delay_ms)：交替快/慢，慢的延迟 = 超时 + 120ms
  let cases : Array[(Int32, Int32)] = []
  for i in 0..<6 {
    if i % 2 == 0 {
      cases.push((1000, 0))
    } else {
      let timeout = 60 + rng.below(100)
      cases.push((timeout, timeout + 120))
    }
  }
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      for case in cases {
        let (_timeout, delay) = case
        let conn = server.accept() catch { _ => return }
        ignore(read_request_text(conn))
        if delay > 0 {
          @async.sleep(delay)
        }
        conn.write(
          @utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
        ) catch {
          _ => ()
        }
        conn.close()
      }
    }
    for case in cases {
      let (timeout, delay) = case
      let url = @http_client.HttpUrl::parse(
        "http://127.0.0.1:" + port.to_string() + "/timeout",
      )
      let opts = @http_client.RequestOptions::default()
        .with_timeout(timeout)
        .with_connect_timeout(timeout)
      let started = @async.now()
      let outcome = try {
        let resp = @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        )
        if resp.status == 200 && resp.text() == "ok" {
          "ok"
        } else {
          "bad-response"
        }
      } catch {
        @http_client.Timeout(ms) =>
          if ms == timeout {
            "timeout"
          } else {
            "wrong-timeout-value"
          }
        @http_client.ConnectTimeout(_) => "connect-timeout"
        @http_client.Io(_) => "io"
        _ => "other"
      }
      let elapsed = @async.now() - started
      if delay == 0 {
        if outcome != "ok" {
          fail(
            "timeout=\{timeout}: fast response should succeed, got \{outcome}",
          )
        }
        if elapsed >= 2500L {
          fail("timeout=\{timeout}: fast case took too long")
        }
      } else {
        if outcome != "timeout" {
          fail(
            "timeout=\{timeout}, delay=\{delay}: expected Timeout, got \{outcome}",
          )
        }
        if elapsed < timeout.to_int64() - 50L ||
          elapsed >= timeout.to_int64() + 2500L {
          fail("timeout=\{timeout}: elapsed \{elapsed}ms out of bound")
        }
      }
    }
  }
}
