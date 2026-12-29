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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_eq(stream.status(), 200)
        assert_eq(stream.header("Content-Type"), Some("text/event-stream"))
        assert_eq(stream.next_event().unwrap().data, "one")
        assert_eq(stream.next_event().unwrap().data, "two")
        assert_true(stream.next_event() is None)
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        let first = stream.next_event().unwrap()
        assert_eq(first.data, "one")
        let second = stream.next_event().unwrap()
        assert_eq(second.event_name(), "delta")
        assert_eq(second.data, "2")
        assert_true(stream.next_event() is None)
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        let t0 = @async.now()
        let first = stream.next_event().unwrap()
        assert_eq(first.data, "first")
        assert_true(@async.now() - t0 < 500L)
        let second = stream.next_event().unwrap()
        assert_eq(second.data, "second")
        assert_true(stream.next_event() is None)
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Full(resp) => {
        assert_eq(resp.status, 200)
        assert_eq(resp.text(), "{}")
      }
      @http_client.StreamOpen::Sse(_) => fail("expected full response")
    }
  }
}

///|
async test "stream: 空闲超时抛 Timeout" {
  let (server, port) = sse_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        sse_bytes(
          "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\ndata: one\n\n",
        ),
      ) catch {
        _ => ()
      }
      @async.sleep(400)
      conn.close()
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          @http_client.Timeout(_) => "timeout"
          _ => "other"
        }
        assert_eq(outcome, "timeout")
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "after")
        let lines = stream.timeline().map(fn(e) { e.to_string() }).join("\n")
        assert_true(lines.contains("* Redirect 302 ->"))
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          @http_client.Io(msg) => msg
          _ => "other"
        }
        assert_true(outcome.contains("chunked body ended early"))
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_eq(stream.next_event().unwrap().data, "one")
        let outcome = try {
          ignore(stream.next_event())
          "no-error"
        } catch {
          @http_client.Io(msg) => msg
          _ => "other"
        }
        assert_true(outcome.contains("body ended early"))
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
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
      @http_client.StreamOpen::Sse(stream) => {
        defer stream.close()
        assert_true(stream.next_event() is None)
      }
      @http_client.StreamOpen::Full(_) => fail("expected sse stream")
    }
  }
}
