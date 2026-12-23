///|
/// 本地环回：一个最小的 TCP 服务端（127.0.0.1:0 取随机端口），
/// 把客户端发来的请求原样读回来。这样客户端整条路径（连、发、收）都能离线测。
async fn read_request_text(conn : @socket.Tcp) -> String {
  let buf = @buffer.Buffer()
  let tmp = FixedArray::make(4096, b'\x00')
  let mut head_end = -1
  let mut content_length = 0
  while true {
    let data = buf.to_bytes()
    if head_end < 0 {
      match data.find(b"\r\n\r\n") {
        Some(i) => {
          head_end = i + 4
          let head = @utf8.decode_lossy(data[:i])
          for line in head.split("\r\n") {
            if line.to_lower().has_prefix("content-length:") {
              content_length = @string.parse_int(line[15:].trim(), radix=10) catch {
                _ => 0
              }
            }
          }
        }
        None => ()
      }
    }
    if head_end >= 0 && data.length() >= head_end + content_length {
      break
    }
    let n = conn.read_into(tmp.mut_view(start=0, end=4096)) catch { _ => 0 }
    if n == 0 {
      break
    }
    buf.write_bytesview(tmp.unsafe_reinterpret_as_bytes()[:n])
  }
  @utf8.decode_lossy(buf.to_bytes())
}

///|
/// 接受一个连接，读完请求后回 `respond`，然后关掉。
async fn serve_once(server : @socket.TcpServer, respond : Bytes) -> Unit {
  let conn = server.accept() catch { _ => return }
  ignore(read_request_text(conn))
  conn.write(respond) catch {
    _ => ()
  }
  conn.close()
}

///|
/// 接受一个连接，把读到的请求拼成响应体回显（状态行 / header 由调用方给定）。
async fn serve_echo(server : @socket.TcpServer) -> Unit {
  let conn = server.accept() catch { _ => return }
  let req = read_request_text(conn)
  let body = @utf8.encode(req)
  let head = @utf8.encode(
    "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: " +
    body.length().to_string() +
    "\r\n\r\n",
  )
  conn.write(head) catch {
    _ => ()
  }
  conn.write(body) catch {
    _ => ()
  }
  conn.close()
}

///|
async fn start_server() -> (@socket.TcpServer, Int32) {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  (server, server.local_addr().port.to_int())
}

///|
async test "client: GET 到环回服务，拿到状态码/header/body" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_echo(server) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/get?x=1",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    req.set_header("X-Trace-Id", "abc-123")
    let resp = @http_client.send(req)
    assert_eq(resp.status, 200)
    assert_eq(resp.reason, "OK")
    assert_eq(resp.content_type(), "text/plain")
    assert_true(resp.is_success())
    assert_false(resp.truncated)
    assert_true(resp.elapsed_ms >= 0L)
    // 服务端收到的请求（回显在 body 里）
    let echo = resp.text()
    assert_true(echo.has_prefix("GET /get?x=1 HTTP/1.1\r\n"))
    assert_true(echo.contains("Host: 127.0.0.1:" + port.to_string() + "\r\n"))
    assert_true(echo.contains("X-Trace-Id: abc-123\r\n"))
    assert_true(echo.contains("Accept-Encoding: gzip, deflate\r\n"))
    assert_true(
      resp.header("Content-Length") == Some(echo.length().to_string()),
    )
  }
}

///|
async test "client: POST 带 body，Content-Length 与 body 都到了服务端" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_echo(server) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/post",
    )
    let req = @http_client.HttpRequest::new("POST", url).with_body(
      @utf8.encode("{\"a\":1}"),
    )
    req.set_header("Content-Type", "application/json")
    let resp = @http_client.send(req)
    let echo = resp.text()
    assert_true(echo.has_prefix("POST /post HTTP/1.1\r\n"))
    assert_true(echo.contains("Content-Length: 7\r\n"))
    assert_true(echo.has_suffix("{\"a\":1}"))
  }
}

///|
async test "client: chunked 响应（服务端分块写）" {
  let (server, port) = start_server()
  defer server.close()
  let respond = @utf8.encode(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" +
    "5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n",
  )
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/chunked",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), "hello world")
    assert_false(resp.truncated)
  }
}

///|
async test "client: gzip 响应自动解压" {
  let (server, port) = start_server()
  defer server.close()
  let payload = "gzip over tcp 中文 payload"
  let gz = @gzip.compress(@utf8.encode(payload))
  let buf = @buffer.Buffer()
  buf.write_string_utf8(
    "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " +
    gz.length().to_string() +
    "\r\n\r\n",
  )
  buf.write_bytesview(gz)
  let respond = buf.to_bytes()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/gz",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    assert_eq(resp.text(), payload)
    assert_eq(resp.encoded_size, gz.length())
  }
}

///|
async test "client: 响应体超过 max_body_bytes 时截断" {
  let (server, port) = start_server()
  defer server.close()
  let big = @utf8.encode("0123456789abcdefghij")
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\n")
  buf.write_bytesview(big)
  let respond = buf.to_bytes()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/big",
    )
    let opts = @http_client.RequestOptions::default().with_max_body_bytes(8)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.text(), "01234567")
    assert_true(resp.truncated)
    assert_eq(resp.encoded_size, 8)
  }
}

///|
async test "client: 超时抛 Timeout" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      @async.sleep(600)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/slow",
    )
    let opts = @http_client.RequestOptions::default().with_timeout(150)
    let outcome = try {
      ignore(
        @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        ),
      )
      "no-error"
    } catch {
      @http_client.Timeout(_) => "timeout"
      _ => "other"
    }
    assert_eq(outcome, "timeout")
  }
}

///|
async test "client: 连不上的端口报 Connect" {
  let (server, port) = start_server()
  // 拿到端口就把 server 关掉，确保这个端口没人监听
  server.close()
  let url = @http_client.HttpUrl::parse(
    "http://127.0.0.1:" + port.to_string() + "/",
  )
  let outcome = try {
    ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
    "no-error"
  } catch {
    @http_client.Connect(_) => "connect"
    _ => "other"
  }
  assert_eq(outcome, "connect")
}

///|
async test "client: 服务端提前关连接报 Io/BadResponse" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| () => {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      @http_client.Io(_) | @http_client.BadResponse(_) => "closed"
      _ => "other"
    }
    assert_eq(outcome, "closed")
  }
}

///|
async test "client: 大 chunked 响应按 max_body_bytes 截断（不报错）" {
  let (server, port) = start_server()
  defer server.close()
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
  for _ in 0..<20 {
    buf.write_string_utf8("4\r\nabcd\r\n")
  }
  buf.write_string_utf8("0\r\n\r\n")
  let respond = buf.to_bytes()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/chunked-big",
    )
    let opts = @http_client.RequestOptions::default().with_max_body_bytes(8)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), "abcdabcd")
    assert_true(resp.truncated)
  }
}

///|
async test "client: Host 头排在第一行" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_echo(server) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/x",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    let lines = resp.text().split("\r\n").map(fn(x) { x.to_owned() }).to_array()
    assert_true(lines[0].has_prefix("GET /x HTTP/1.1"))
    assert_true(lines[1].has_prefix("Host: 127.0.0.1:"))
  }
}
