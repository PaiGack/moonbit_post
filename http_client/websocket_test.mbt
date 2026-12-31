///|
/// WebSocket 客户端：本地环回真连接（`@websocket.from_http_server` 当服务端，
/// 不用自己撸 RFC 6455）。测握手、收发、二进制、对端 close、没升级成功。

///|
/// 收一条连接并把它升级成 WS，跑完 `handler` 就收摊（与 `stream_test.mbt`
/// 里的一次性 SSE 服务端同款：task group 要等所有子任务结束）。
async fn serve_ws_once(
  server : @http.Server,
  handler : async (@websocket.Conn) -> Unit,
) -> Unit {
  let conn = server.accept() catch { _ => return }
  defer conn.close()
  let request = conn.read_request()
  let ws = @websocket.from_http_server(request, conn) catch { _ => return }
  defer ws.close()
  handler(ws) catch {
    _ => ()
  }
}

///|
fn ws_url_of(port : Int32) -> @http_client.HttpUrl raise @http_client.HttpError {
  @http_client.HttpUrl::parse("ws://127.0.0.1:\{port}/ws")
}

///|
async fn ws_server() -> (@http.Server, Int32) {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  (server, server.local_addr().port.to_int())
}

///|
async test "ws: 握手 + 发文本 + 收文本" {
  let (server, port) = ws_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_ws_once(server, async fn(ws) {
        let msg = ws.recv() catch { _ => return }
        let text = @utf8.decode_lossy(msg.read_all() catch { _ => b"" })
        ws.send_text("echo:" + text)
      })
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let conn = @http_client.ws_connect(req)
    defer conn.close()
    conn.send_text("hello")
    match conn.recv() {
      Text(text) => assert_eq(text, "echo:hello")
      _ => fail("expected text message")
    }
  }
}

///|
async test "ws: 二进制帧原样收下来" {
  let (server, port) = ws_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_ws_once(server, async fn(ws) {
        let msg = ws.recv() catch { _ => return }
        let data = msg.read_all() catch { _ => b"" }
        ws.send_binary(data)
      })
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let conn = @http_client.ws_connect(req)
    defer conn.close()
    let payload : Bytes = b"\x00\x01\xfe\xff"
    conn.send_binary(payload)
    match conn.recv() {
      Binary(data) => assert_eq(data, payload)
      _ => fail("expected binary message")
    }
  }
}

///|
async test "ws: 对端 close 后 recv 返回 Closed（带 close code）" {
  let (server, port) = ws_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_ws_once(server, async fn(ws) {
        ws.send_text("bye")
        ws.send_close()
      })
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let conn = @http_client.ws_connect(req)
    defer conn.close()
    match conn.recv() {
      Text(text) => assert_eq(text, "bye")
      _ => fail("expected text message")
    }
    match conn.recv() {
      Closed(code) => assert_eq(code, Some(1000))
      _ => fail("expected closed")
    }
  }
}

///|
async test "ws: 非 ws scheme 报 InvalidUrl" {
  let req = @http_client.HttpRequest::new(
    "GET",
    @http_client.HttpUrl::parse("http://127.0.0.1:1/x"),
  )
  let outcome = try {
    ignore(@http_client.ws_connect(req))
    "no-error"
  } catch {
    InvalidUrl(_) => "invalid-url"
    _ => "other"
  }
  assert_eq(outcome, "invalid-url")
}

///|
async test "ws: 服务端没升级（返回 200）报 BadResponse" {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  let port = server.local_addr().port.to_int()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      let buf = FixedArray::make(1024, b'\x00')
      ignore(conn.read_into(buf.mut_view()))
      conn.write(@utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi")) catch {
        _ => ()
      }
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let outcome = try {
      ignore(@http_client.ws_connect(req))
      "no-error"
    } catch {
      BadResponse(_) => "bad-response"
      _ => "other"
    }
    assert_eq(outcome, "bad-response")
  }
}

///|
async test "ws: 握手头含 CRLF 注入被拦截报 Io" {
  let req = @http_client.HttpRequest::new("GET", ws_url_of(1))
  req.set_header("X-Bad", "ok\r\nEvil: 1")
  let outcome = try {
    ignore(@http_client.ws_connect(req))
    "no-error"
  } catch {
    Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("invalid control character"))
}

///|
async test "ws: wss TLS 握手卡住命中 connect_timeout_ms 报 ConnectTimeout" {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  let port = server.local_addr().port.to_int()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      // 故意不发 TLS ServerHello，卡在建连阶段
      @async.sleep(600)
      conn.close()
    }
    let req = @http_client.HttpRequest::new(
      "GET",
      @http_client.HttpUrl::parse("wss://127.0.0.1:\{port}/ws"),
    )
    let opts = @http_client.RequestOptions::default()
      .with_connect_timeout(120)
      .with_timeout(5000)
      .with_verify_tls(false)
    let outcome = try {
      ignore(@http_client.ws_connect(req, options=opts))
      "no-error"
    } catch {
      ConnectTimeout(ms) => "connect-timeout:" + ms.to_string()
      Timeout(_) => "timeout"
      _ => "other"
    }
    assert_eq(outcome, "connect-timeout:120")
  }
}

///|
async test "ws: 服务端发送超 max_body_bytes 的消息被拦截报 Io" {
  let (server, port) = ws_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_ws_once(server, async fn(ws) { ws.send_text("x".repeat(8192)) })
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let opts = @http_client.RequestOptions::default().with_max_body_bytes(1024)
    let conn = @http_client.ws_connect(req, options=opts)
    defer conn.close()
    let outcome = try {
      ignore(conn.recv())
      "no-error"
    } catch {
      Io(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("max_body_bytes"))
  }
}

///|
async test "ws: 握手响应头超过 max_head_bytes 报 BadResponse" {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  let port = server.local_addr().port.to_int()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      let buf = FixedArray::make(2048, b'\x00')
      ignore(conn.read_into(buf.mut_view()))
      let big = "HTTP/1.1 101 Switching Protocols\r\n" +
        "Upgrade: websocket\r\nConnection: Upgrade\r\n" +
        "X-Big: " +
        "a".repeat(2048) +
        "\r\n\r\n"
      conn.write(@utf8.encode(big)) catch {
        _ => ()
      }
    }
    let req = @http_client.HttpRequest::new("GET", ws_url_of(port))
    let opts = @http_client.RequestOptions::default().with_max_head_bytes(512)
    let outcome = try {
      ignore(@http_client.ws_connect(req, options=opts))
      "no-error"
    } catch {
      BadResponse(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("response head too large"))
  }
}
