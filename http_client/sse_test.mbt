///|
fn sse_bytes(text : String) -> Bytes {
  @utf8.encode(text)
}

///|
/// 单行 `data: 值` + 空行 → 一个事件，事件名默认 `message`。
test "sse: 基本事件" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes("data: hello\n\n"))
  assert_eq(events.length(), 1)
  assert_eq(events[0].data, "hello")
  assert_eq(events[0].event_name(), "message")
}

///|
test "sse: event / id / retry 字段与多行 data 拼接" {
  let p = @http_client.SseParser::new()
  let events = p.feed(
    sse_bytes("event: delta\nid: 7\nretry: 1500\ndata: a\ndata: b\n\n"),
  )
  assert_eq(events.length(), 1)
  assert_eq(events[0].event, Some("delta"))
  assert_eq(events[0].id, Some("7"))
  assert_eq(events[0].retry, Some(1500))
  assert_eq(events[0].data, "a\nb")
}

///|
test "sse: 注释行忽略、一行里只有一个冒号后空格被吃掉" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes(": ping\n\ndata:  two spaces\n\n"))
  assert_eq(events.length(), 1)
  assert_eq(events[0].data, " two spaces")
}

///|
test "sse: 空 data 的空行不派发事件" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes("event: x\n\n\n\ndata: y\n\n"))
  assert_eq(events.length(), 1)
  assert_eq(events[0].data, "y")
  assert_eq(events[0].event_name(), "message")
}

///|
test "sse: CRLF 与跨块的 CRLF 都能吃" {
  let p = @http_client.SseParser::new()
  let first = p.feed(sse_bytes("data: a\r"))
  assert_eq(first.length(), 0)
  let second = p.feed(sse_bytes("\n\r\ndata: b\r\n\r\n"))
  assert_eq(second.length(), 2)
  assert_eq(second[0].data, "a")
  assert_eq(second[1].data, "b")
}

///|
test "sse: 事件被任意切分（逐字节喂）也拼得回来" {
  let p = @http_client.SseParser::new()
  let raw = sse_bytes("data: hel\ndata: lo\n\ndata: world\n\n")
  let out : Array[@http_client.SseEvent] = []
  for i = 0; i < raw.length(); i = i + 1 {
    for ev in p.feed(raw[i:i + 1]) {
      out.push(ev)
    }
  }
  assert_eq(out.length(), 2)
  assert_eq(out[0].data, "hel\nlo")
  assert_eq(out[1].data, "world")
}

///|
test "sse: 首行前的 BOM 剥掉" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes("\u{feff}data: bom\n\n"))
  assert_eq(events.length(), 1)
  assert_eq(events[0].data, "bom")
}

///|
test "sse: 没等到空行就 EOF 的话 finish 补发一次" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes("data: tail"))
  assert_eq(events.length(), 0)
  let rest = p.finish()
  assert_eq(rest.length(), 1)
  assert_eq(rest[0].data, "tail")
}

///|
test "sse: 单事件 data 超限报 BadResponse" {
  let p = @http_client.SseParser::new()
  let big = "x".repeat(65536)
  let mut outcome = "ok"
  for _ in 0..<80 {
    ignore(p.feed(sse_bytes("data: " + big + "\n"))) catch {
      @http_client.BadResponse(msg) => outcome = msg
      _ => outcome = "other"
    }
  }
  assert_true(outcome.contains("sse event data too large"))
}

///|
test "sse: 非全数字的 retry 忽略" {
  let p = @http_client.SseParser::new()
  let events = p.feed(sse_bytes("retry: 12x\ndata: a\n\n"))
  assert_eq(events.length(), 1)
  assert_eq(events[0].retry, None)
}

///|
test "sse: 大量空 data: 行计入换行预算，超 max_sse_event_bytes 报 BadResponse" {
  let p = @http_client.SseParser::new()
  let batch = sse_bytes("data:\n".repeat(4096))
  let mut outcome = "ok"
  for _ in 0..<1100 {
    ignore(p.feed(batch)) catch {
      @http_client.BadResponse(msg) => {
        outcome = msg
        break
      }
      _ => {
        outcome = "other"
        break
      }
    }
  }
  assert_true(outcome.contains("sse event data too large"))
}
