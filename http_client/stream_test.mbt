///|
/// 本地环回 SSE 服务端：读掉请求，写响应头 + 若干块（每块之间停一下）。
async fn serve_sse(
  server : @socket.TcpServer,
  head : String,
  parts : Array[String],
  delay_ms : Int32,
) -> Unit {
  let conn = server.accept() catch { _ => return }
  ignore(read_request_text(conn))
  conn.write(sse_bytes(head)) catch {
    _ => ()
  }
  for part in parts {
    conn.write(sse_bytes(part)) catch {
      _ => break
    }
    if delay_ms > 0 {
      @async.sleep(delay_ms)
    }
  }
  conn.close()
}

///|
async fn sse_server() -> (@socket.TcpServer, Int32) {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  (server, server.local_addr().port.to_int())
}

///|
async test "stream: SSE 响应按事件增量读出来" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_sse(
        server,
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n\r\ndata: one\n\ndata: two\n\n",
        [],
        0,
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/events",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    match @http_client.open_stream(req) {
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.status(), 200)
        assert_eq(stream.header("Content-Type"), Some("text/event-stream"))
        assert_eq(stream.next_event().unwrap().data, "one")
        assert_eq(stream.next_event().unwrap().data, "two")
        assert_true(stream.next_event() is None)
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 分块传输的 SSE 也能流式读" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
      serve_sse(
        server,
        head,
        [
          "b\r\ndata: one\n\n\r\n", "16\r\nevent: delta\ndata: 2\n\n\r\n", "0\r\n\r\n",
        ],
        10,
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/events",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    match @http_client.open_stream(req) {
      Sse(stream) => {
        defer stream.close()
        let first = stream.next_event().unwrap()
        assert_eq(first.data, "one")
        let second = stream.next_event().unwrap()
        assert_eq(second.event_name(), "delta")
        assert_eq(second.data, "2")
        assert_true(stream.next_event() is None)
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 增量到达（先一条，过一会再来一条）" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n"
      serve_sse(server, head, ["data: first\n\n", "data: second\n\n"], 60)
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/events",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        let t0 = @async.now()
        let first = stream.next_event().unwrap()
        assert_eq(first.data, "first")
        assert_true(@async.now() - t0 < 500L)
        let second = stream.next_event().unwrap()
        assert_eq(second.data, "second")
        assert_true(stream.next_event() is None)
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 非 event-stream 响应退回 Full" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_sse(
        server,
        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}",
        [],
        0,
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/json",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Full(resp) => {
        assert_eq(resp.status, 200)
        assert_eq(resp.text(), "{}")
      }
      Sse(_) => fail("expected full response")
    }
  }
}

///|
async test "stream: 空闲超时抛 Timeout" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      ignore(read_request_text(conn))
      conn.write(
        sse_bytes(
          "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\ndata: one\n\n",
        ),
      ) catch {
        _ => ()
      }
      // 连接保持得远比空闲超时长，让 next_event 只能由超时结束，
      // 避免对端关闭与超时定时器在同一轮调度里抢先后。
      @async.sleep(3000)
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/idle",
    )
    let opts = @http_client.RequestOptions::default().with_timeout(120)
    match
      @http_client.open_stream(
        @http_client.HttpRequest::new("GET", url),
        options=opts,
      ) {
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          Timeout(_) => "timeout"
          _ => "other"
        }
        assert_eq(outcome, "timeout")
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 跟重定向到 SSE 端点" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let c1 = server.accept() catch { _ => return }
      ignore(read_request_text(c1))
      c1.write(
        sse_bytes(
          "HTTP/1.1 302 Found\r\nLocation: /events\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c1.close()
      serve_sse(
        server,
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\ndata: after\n\n",
        [],
        0,
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/start",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "after")
        let lines = stream.timeline().map(fn(e) { e.to_string() }).join("\n")
        assert_true(lines.contains("* Redirect 302 ->"))
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: chunked SSE 中途断流报 Io" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
      serve_sse(server, head, ["b\r\ndata: one\n\n\r\n", "5\r\nhe"], 10)
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/events",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          Io(msg) => msg
          _ => "other"
        }
        assert_true(outcome.contains("chunked body ended early"))
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 定长 Content-Length SSE 中途断流报 Io" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: 200\r\n\r\n"
      serve_sse(server, head, ["data: one\n\n"], 0)
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/events",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          Io(msg) => msg
          _ => "other"
        }
        assert_true(outcome.contains("body ended early"))
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: Content-Length: 0 的 SSE 响应立即返回 None（不等超时）" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        sse_bytes(
          "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      // 保持连接不关闭 500ms，验证 Content-Length: 0 不会阻塞等待
      @async.sleep(500)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/empty-sse",
    )
    let opts = @http_client.RequestOptions::default().with_timeout(150)
    match
      @http_client.open_stream(
        @http_client.HttpRequest::new("GET", url),
        options=opts,
      ) {
      Sse(stream) => {
        defer stream.close()
        assert_true(stream.next_event() is None)
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream/send: 重定向到 ws:// 或 wss:// 报 UnsupportedScheme" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      for _ in 0..<2 {
        let conn = server.accept() catch { _ => return }
        ignore(read_request_text(conn))
        conn.write(
          sse_bytes(
            "HTTP/1.1 302 Found\r\nLocation: wss://example.com/ws\r\nContent-Length: 0\r\n\r\n",
          ),
        ) catch {
          _ => ()
        }
        conn.close()
      }
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/redir",
    )
    let stream_err = try {
      ignore(
        @http_client.open_stream(@http_client.HttpRequest::new("GET", url)),
      )
      "none"
    } catch {
      UnsupportedScheme(msg) => msg
      other => other.to_string()
    }
    assert_true(stream_err.contains("wss"))
    let send_err = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "none"
    } catch {
      UnsupportedScheme(msg) => msg
      other => other.to_string()
    }
    assert_true(send_err.contains("wss"))
  }
}

///|
async test "stream: chunked SSE 跨多批到达时压缩前缀且不丢事件" {
  let (server, port) = sse_server()
  defer server.close()
  let count = 200
  let parts : Array[String] = []
  let payload = "data: " + "x".repeat(400) + "\n\n"
  let hex_len = payload.length().to_string(radix=16)
  for _ in 0..<count {
    let chunk = hex_len + "\r\n" + payload + "\r\n"
    // 刻意在块边界之间拆成两段发送，确保 conn.buf 始终有未消费尾字节
    parts.push(chunk[:chunk.length() / 2].to_owned())
    parts.push(chunk[chunk.length() / 2:].to_owned())
  }
  parts.push("0\r\n\r\n")
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
      serve_sse(server, head, parts, 0)
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/many",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        let mut seen = 0
        for ;; {
          match stream.next_event() {
            Some(ev) => {
              assert_eq(ev.data.length(), 400)
              seen = seen + 1
            }
            None => break
          }
        }
        assert_eq(seen, count)
      }
      Full(_) => fail("expected sse stream")
    }
  }
}

///|
async test "stream: 单个 chunked SSE 块超过 8MB 报 BadChunked 而非静默截断" {
  let (server, port) = sse_server()
  defer server.close()
  let chunk_size = 8 * 1024 * 1024 + 64
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      ignore(read_request_text(conn))
      let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
      let prefix = head + chunk_size.to_string(radix=16) + "\r\n"
      conn.write(sse_bytes(prefix)) catch {
        _ => return
      }
      let block = Bytes::make(65536, b'a')
      let mut left = chunk_size
      while left > 0 {
        let take = @cmp.minimum(left, block.length())
        conn.write(block[:take]) catch {
          _ => return
        }
        left = left - take
      }
      conn.write(sse_bytes("\r\n0\r\n\r\n")) catch {
        _ => ()
      }
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/huge-chunk",
    )
    match @http_client.open_stream(@http_client.HttpRequest::new("GET", url)) {
      Sse(stream) => {
        defer stream.close()
        let outcome = try {
          while stream.next_event() is Some(_) {
            ()
          }
          "no-error"
        } catch {
          BadChunked(msg) => "BadChunked:" + msg
          other => other.to_string()
        }
        assert_true(outcome.has_prefix("BadChunked:"))
      }
      Full(_) => fail("expected sse stream")
    }
  }
}
