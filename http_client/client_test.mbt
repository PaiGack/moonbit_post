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
      Timeout(_) => "timeout"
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
  let message = try {
    ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
    "no-error"
  } catch {
    Connect(msg) => msg
    _ => "other"
  }
  assert_true(message.contains("127.0.0.1:"))
  assert_true(message.contains("connection refused"))
  assert_false(message.contains("OsError"))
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
      Io(_) | BadResponse(_) => "closed"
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

///|
async test "client: 跟随 302 重定向并记录完整 timeline" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let c1 = server.accept() catch { _ => return }
      ignore(read_request_text(c1))
      c1.write(
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: /final?ok=1\r\nContent-Length: 9\r\n\r\nredirect!",
        ),
      ) catch {
        _ => ()
      }
      c1.close()
      let c2 = server.accept() catch { _ => return }
      let req2 = read_request_text(c2)
      let body = @utf8.encode(req2)
      c2.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nContent-Length: " +
          body.length().to_string() +
          "\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c2.write(body) catch {
        _ => ()
      }
      c2.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/start",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    assert_eq(resp.status, 200)
    assert_true(resp.text().has_prefix("GET /final?ok=1 HTTP/1.1\r\n"))
    let lines = resp.timeline.map(fn(e) { e.to_string() }).join("\n")
    assert_true(lines.contains("* Setting validate_certificates=true"))
    assert_true(lines.contains("* Setting redirects=true"))
    assert_true(lines.contains("> GET /start"))
    assert_true(lines.contains("* Sending request to server"))
    assert_true(lines.contains("< HTTP/1.1 302 Found"))
    assert_true(lines.contains("* Ignoring the response body"))
    assert_false(lines.contains("* [9 B received]"))
    assert_true(
      lines.contains(
        "* Redirect 302 -> http://127.0.0.1:" +
        port.to_string() +
        "/final?ok=1 (preserve)",
      ),
    )
    assert_true(lines.contains("> GET /final?ok=1"))
    assert_true(lines.contains("< HTTP/1.1 200 OK"))
  }
}

///|
async test "client: POST 遇 302 转 GET 丢 body，遇 307 保留方法与 body" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      // 第一次：302
      let c1 = server.accept() catch { _ => return }
      ignore(read_request_text(c1))
      c1.write(
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: /after302\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c1.close()
      let c2 = server.accept() catch { _ => return }
      let req2 = read_request_text(c2)
      let b2 = @utf8.encode(req2)
      c2.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nContent-Length: " +
          b2.length().to_string() +
          "\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c2.write(b2) catch {
        _ => ()
      }
      c2.close()
      // 第二次：307
      let c3 = server.accept() catch { _ => return }
      ignore(read_request_text(c3))
      c3.write(
        @utf8.encode(
          "HTTP/1.1 307 Temporary Redirect\r\nLocation: /after307\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c3.close()
      let c4 = server.accept() catch { _ => return }
      let req4 = read_request_text(c4)
      let b4 = @utf8.encode(req4)
      c4.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nContent-Length: " +
          b4.length().to_string() +
          "\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      c4.write(b4) catch {
        _ => ()
      }
      c4.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/submit",
    )
    let resp302 = @http_client.send(
      @http_client.HttpRequest::new("POST", url).with_body(@utf8.encode("hi")),
    )
    assert_true(resp302.text().has_prefix("GET /after302 HTTP/1.1\r\n"))
    assert_false(resp302.text().contains("hi"))
    let resp307 = @http_client.send(
      @http_client.HttpRequest::new("POST", url).with_body(@utf8.encode("hi")),
    )
    assert_true(resp307.text().has_prefix("POST /after307 HTTP/1.1\r\n"))
    assert_true(resp307.text().has_suffix("\r\n\r\nhi"))
  }
}

///|
async test "client: follow_redirects=false 时停在 302" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 3\r\n\r\nbye",
        ),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/start",
    )
    let opts = @http_client.RequestOptions::default().with_follow_redirects(
      false,
    )
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.status, 302)
    assert_eq(resp.text(), "bye")
    let lines = resp.timeline.map(fn(e) { e.to_string() }).join("\n")
    assert_true(lines.contains("* Setting redirects=false"))
    assert_false(lines.contains("Ignoring the response body"))
  }
}

///|
async test "client: 超过 max_redirects 报 BadResponse" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      for _ in 0..<2 {
        serve_once(
          server,
          @utf8.encode(
            "HTTP/1.1 302 Found\r\nLocation: /loop\r\nContent-Length: 0\r\n\r\n",
          ),
        )
      }
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/loop",
    )
    let opts = @http_client.RequestOptions::default().with_max_redirects(1)
    let outcome = try {
      ignore(
        @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        ),
      )
      "ok"
    } catch {
      BadResponse(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("too many redirects"))
  }
}

///|
async test "client: 服务端只发头不收尾，超 max_head_bytes 报 BadResponse" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(@utf8.encode("HTTP/1.1 200 OK\r\n")) catch {
        _ => ()
      }
      // 一直发头不发空行
      for i in 0..<200 {
        conn.write(
          @utf8.encode(
            "X-Pad-" + i.to_string() + ": " + "x".repeat(64) + "\r\n",
          ),
        ) catch {
          _ => break
        }
      }
      @async.sleep(200)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/flood",
    )
    let opts = @http_client.RequestOptions::default().with_max_head_bytes(2048)
    let outcome = try {
      ignore(
        @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        ),
      )
      "no-error"
    } catch {
      BadResponse(msg) => msg
      _ => "other"
    }
    assert_eq(outcome, "response head too large")
  }
}

///|
async test "client: Content-Length 撒谎（对端提前关）报 Io 并点明差额" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc"),
      ) catch {
        _ => ()
      }
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/lie",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      Io(msg) => msg
      _ => "other"
    }
    assert_eq(outcome, "body ended early: got 3 of 100")
  }
}

///|
async test "client: 冲突的 Content-Length 报 BadResponse" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nContent-Length: 4\r\n\r\nabcd",
        ),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/dup",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      BadResponse(msg) => msg
      _ => "other"
    }
    assert_eq(outcome, "conflicting content-length: 3 vs 4")
  }
}

///|
async test "client: chunked 流中途断开报 Io" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nab",
        ),
      ) catch {
        _ => ()
      }
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/cut",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      Io(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("chunked body ended early"))
  }
}

///|
async test "client: 重定向到非 http scheme 报 UnsupportedScheme" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: file:///etc/passwd\r\nContent-Length: 0\r\n\r\n",
        ),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/jump",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      UnsupportedScheme(msg) => msg
      _ => "other"
    }
    assert_eq(outcome, "redirect to unsupported scheme: file")
  }
}

///|
async test "client: 慢 drip 响应命中总超时（Timeout 而非 ConnectTimeout）" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(@utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n")) catch {
        _ => ()
      }
      for _ in 0..<20 {
        conn.write(@utf8.encode("a")) catch {
          _ => break
        }
        @async.sleep(50)
      }
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/drip",
    )
    let opts = @http_client.RequestOptions::default()
      .with_timeout(200)
      .with_connect_timeout(5000)
    let outcome = try {
      ignore(
        @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        ),
      )
      "no-error"
    } catch {
      Timeout(_) => "timeout"
      ConnectTimeout(_) => "connect-timeout"
      Io(_) => "io"
      _ => "other"
    }
    assert_eq(outcome, "timeout")
  }
}

///|
async test "client: timeline 打出 connect_timeout 与 max_body_bytes 生效值" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_echo(server) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/t",
    )
    let opts = @http_client.RequestOptions::default()
      .with_timeout(1234)
      .with_connect_timeout(567)
      .with_max_body_bytes(4321)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    let lines = resp.timeline.map(fn(e) { e.to_string() }).join("\n")
    assert_true(lines.contains("* Setting timeout=1234ms"))
    assert_true(lines.contains("* Setting connect_timeout=567ms"))
    assert_true(lines.contains("* Setting max_body_bytes=4321"))
  }
}

///|
async test "client: 跨源重定向剥掉 Authorization 与 Cookie" {
  let (server_a, port_a) = start_server()
  let (server_b, port_b) = start_server()
  defer server_a.close()
  defer server_b.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server_a.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" +
          port_b.to_string() +
          "/landing\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      conn.close()
    }
    group.spawn_bg() <| async fn() { serve_echo(server_b) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port_a.to_string() + "/cross",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    req.set_header("Authorization", "Bearer secret")
    req.set_header("Cookie", "sid=1")
    let resp = @http_client.send(req)
    let echo = resp.text()
    assert_true(echo.has_prefix("GET /landing HTTP/1.1\r\n"))
    assert_false(echo.contains("Authorization"))
    assert_false(echo.contains("Cookie"))
  }
}

///|
async test "client: 近 64KB 大响应头 + 极小 max_body_bytes 仍正常读 body（Fixed / Chunked / UntilEof）" {
  let (server, port) = start_server()
  defer server.close()
  let pad_head = "X-Big: " + "h".repeat(60000) + "\r\n"
  let r_fixed = @utf8.encode(
    "HTTP/1.1 200 OK\r\n" + pad_head + "Content-Length: 10\r\n\r\n0123456789",
  )
  let r_chunked = @utf8.encode(
    "HTTP/1.1 200 OK\r\n" +
    pad_head +
    "Transfer-Encoding: chunked\r\n\r\na\r\n0123456789\r\n0\r\n\r\n",
  )
  let r_eof = @utf8.encode("HTTP/1.0 200 OK\r\n" + pad_head + "\r\n0123456789")
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(server, r_fixed)
      serve_once(server, r_chunked)
      serve_once(server, r_eof)
    }
    let opts = @http_client.RequestOptions::default().with_max_body_bytes(4)
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/bighead",
    )
    let a = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(a.text(), "0123")
    assert_true(a.truncated)
    let b = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(b.text(), "0123")
    assert_true(b.truncated)
    let c = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(c.text(), "0123")
    assert_true(c.truncated)
  }
}

///|
async test "client: Content-Length 超大且发完 max_body_bytes 后暂停，立即返回截断响应" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nContent-Length: 1000000\r\n\r\nabcdefgh",
        ),
      ) catch {
        _ => ()
      }
      @async.sleep(1000)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/stall",
    )
    let opts = @http_client.RequestOptions::default()
      .with_max_body_bytes(8)
      .with_timeout(200)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.text(), "abcdefgh")
    assert_true(resp.truncated)
  }
}

///|
async test "client: chunked 数据后缺 CRLF 经网络路径报 BadChunked" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhelloXX0\r\n\r\n",
        ),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/badchunk",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      BadChunked(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("missing CRLF"))
  }
}

///|
async test "client: 请求头含 CRLF 注入被拦截报 Io" {
  let url = @http_client.HttpUrl::parse("http://127.0.0.1:1/x")
  let req = @http_client.HttpRequest::new("GET", url)
  req.set_header("X-Bad", "ok\r\nEvil: 1")
  let outcome = try {
    ignore(@http_client.send(req))
    "no-error"
  } catch {
    Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("invalid control character"))
}

///|
async test "client: TLS 握手卡住命中 connect_timeout_ms 报 ConnectTimeout" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      // 故意不发 TLS ServerHello，卡在 TLS 握手阶段
      @async.sleep(600)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "https://127.0.0.1:" + port.to_string() + "/tls-hang",
    )
    let opts = @http_client.RequestOptions::default()
      .with_connect_timeout(120)
      .with_timeout(5000)
      .with_verify_tls(false)
    let outcome = try {
      ignore(
        @http_client.send(
          @http_client.HttpRequest::new("GET", url),
          options=opts,
        ),
      )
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
async test "client: chunked 服务端注水无 CRLF 时在 1KB 级立即拦截" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" +
          "x".repeat(4096),
        ),
      ) catch {
        _ => ()
      }
      @async.sleep(200)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/chunk-flood",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      BadChunked(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("chunk size line too long"))
  }
}

///|
async test "client: 请求方法含空格被拦截报 InvalidMethod" {
  let url = @http_client.HttpUrl::parse("http://127.0.0.1:1/x")
  let req = @http_client.HttpRequest::new("GET /evil", url)
  let outcome = try {
    ignore(@http_client.send(req))
    "no-error"
  } catch {
    InvalidMethod(verb) => verb
    _ => "other"
  }
  assert_eq(outcome, "GET /EVIL")
}

///|
async test "client: 超长方法名被拦截报 InvalidMethod（32 位上限）" {
  let url = @http_client.HttpUrl::parse("http://127.0.0.1:1/x")
  let req = @http_client.HttpRequest::new(
    "A" + "BCDEFGHIJKLMNOPQRSTUVWXYZ0123456",
    url,
  )
  let outcome = try {
    ignore(@http_client.send(req))
    "no-error"
  } catch {
    InvalidMethod(_) => "invalid-method"
    _ => "other"
  }
  assert_eq(outcome, "invalid-method")
}

///|
async test "client: normalize/is_valid 方法名口径" {
  assert_eq(@http_client.normalize_http_method("  propfind "), "PROPFIND")
  assert_true(@http_client.is_valid_http_method("PROPFIND"))
  assert_true(@http_client.is_valid_http_method("X-CUSTOM_1"))
  assert_false(@http_client.is_valid_http_method(""))
  assert_false(@http_client.is_valid_http_method("BAD VERB"))
  assert_false(@http_client.is_valid_http_method("BAD\r\nVERB"))
  let long33 = "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A" +
    "A"
  assert_eq(long33.length(), 33)
  assert_false(@http_client.is_valid_http_method(long33))
  assert_true(@http_client.is_valid_http_method(long33[:32].to_owned()))
}

///|
async test "client: 响应头含非法头行报 BadResponse 并带出具体原因" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nBadHeaderNoColon\r\nContent-Length: 2\r\n\r\nhi",
        ),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/badhdr",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "no-error"
    } catch {
      BadResponse(msg) => msg
      _ => "other"
    }
    assert_true(outcome.contains("bad response header line"))
  }
}

///|
async test "client: 跨源重定向剥掉 Proxy-Authorization，请求头名非法被拦截" {
  let (server_a, port_a) = start_server()
  let (server_b, port_b) = start_server()
  defer server_a.close()
  defer server_b.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server_a.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" +
          port_b.to_string() +
          "/landing\r\nContent-Length: 0\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      conn.close()
    }
    group.spawn_bg() <| async fn() { serve_echo(server_b) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port_a.to_string() + "/cross-proxy",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    req.set_header("Proxy-Authorization", "Basic abc")
    let resp = @http_client.send(req)
    assert_false(resp.text().contains("Proxy-Authorization"))
  }
  let bad_req = @http_client.HttpRequest::new(
    "GET",
    @http_client.HttpUrl::parse("http://127.0.0.1:1/x"),
  )
  bad_req.set_header("Bad Name", "v")
  let outcome = try {
    ignore(@http_client.send(bad_req))
    "no-error"
  } catch {
    Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("invalid request header name"))
}

///|
async test "client: 小响应头与大 body 同包到达时即使 max_head_bytes 较小也不误报超限" {
  let (server, port) = start_server()
  defer server.close()
  let body = "b".repeat(3000)
  let respond = @utf8.encode(
    "HTTP/1.1 200 OK\r\nContent-Length: " +
    body.length().to_string() +
    "\r\n\r\n" +
    body,
  )
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/small-head-big-body",
    )
    let opts = @http_client.RequestOptions::default().with_max_head_bytes(256)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), body)
  }
}

///|
async test "client: chunked 超大块发满 max_body_bytes 后暂停，立即返回截断响应" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let conn = server.accept() catch { _ => return }
      ignore(read_request_text(conn))
      conn.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n10000000\r\nabcdefgh",
        ),
      ) catch {
        _ => ()
      }
      @async.sleep(1000)
      conn.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/chunk-stall",
    )
    let opts = @http_client.RequestOptions::default()
      .with_max_body_bytes(8)
      .with_timeout(200)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.text(), "abcdefgh")
    assert_true(resp.truncated)
  }
}

///|
async test "client: chunked 大量 1 字节小块不因块头开销被 cap 误杀" {
  let (server, port) = start_server()
  defer server.close()
  let buf = @buffer.Buffer()
  buf.write_string_utf8("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
  for _ in 0..<24000 {
    buf.write_string_utf8("1\r\na\r\n")
  }
  buf.write_string_utf8("0\r\n\r\n")
  let respond = buf.to_bytes()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() { serve_once(server, respond) }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/chunk-tiny",
    )
    let opts = @http_client.RequestOptions::default()
      .with_max_body_bytes(100000)
      .with_timeout(10000)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.body.length(), 24000)
    assert_false(resp.truncated)
  }
}

///|
async test "client: 请求头值含 ESC 等控制字符被拦截报 Io" {
  let url = @http_client.HttpUrl::parse("http://127.0.0.1:1/x")
  let req = @http_client.HttpRequest::new("GET", url)
  req.set_header("X-Bad", "ok\u{1b}[31mred")
  let outcome = try {
    ignore(@http_client.send(req))
    "no-error"
  } catch {
    Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("invalid control character"))
}

///|
async test "client: 跳过 100 Continue / 103 Early Hints 后返回最终 200" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      let _ = read_request_text(conn)
      let part1 = "HTTP/1.1 100 Continue\r\n\r\n" +
        "HTTP/1.1 103 Early Hints\r\nLink: </app.js>; rel=preload\r\n\r\n"
      conn.write(@utf8.encode(part1)) catch {
        _ => return
      }
      @async.sleep(10)
      let part2 = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"
      conn.write(@utf8.encode(part2)) catch {
        _ => ()
      }
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/hints",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), "ok")
    assert_true(
      resp.timeline
      .iter()
      .any(fn(e) { e.text.contains("Skipping informational 100") }),
    )
    assert_true(
      resp.timeline
      .iter()
      .any(fn(e) { e.text.contains("Skipping informational 103") }),
    )
  }
}

///|
async test "client: 单个大 chunk 慢速分片发送仍完整解码" {
  let (server, port) = start_server()
  defer server.close()
  let payload = "A".repeat(200000)
  let hex_len = "30d40"
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let conn = server.accept() catch { _ => return }
      defer conn.close()
      let _ = read_request_text(conn)
      conn.write(
        @utf8.encode(
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" +
          hex_len +
          "\r\n",
        ),
      ) catch {
        _ => return
      }
      let data = @utf8.encode(payload)
      let mut off = 0
      while off < data.length() {
        let end = @cmp.minimum(off + 4096, data.length())
        conn.write(data[off:end]) catch {
          _ => return
        }
        off = end
      }
      conn.write(@utf8.encode("\r\n0\r\n\r\n")) catch {
        _ => ()
      }
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/big-chunk",
    )
    let resp = @http_client.send(@http_client.HttpRequest::new("GET", url))
    assert_eq(resp.status, 200)
    assert_eq(resp.body.length(), 200000)
    assert_false(resp.truncated)
  }
}

///|
async test "client: 302 声明超大 Content-Length 且不发 body 时跳过读取直接重定向" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| async fn() {
      let c1 = server.accept() catch { _ => return }
      ignore(read_request_text(c1))
      c1.write(
        @utf8.encode(
          "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 100000000\r\n\r\n",
        ),
      ) catch {
        _ => ()
      }
      // 故意不发 body、保持连接，若 send() 读 body 必触发超时
      let c2 = server.accept() catch {
        _ => {
          c1.close()
          return
        }
      }
      ignore(read_request_text(c2))
      c2.write(@utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")) catch {
        _ => ()
      }
      c2.close()
      c1.close()
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/big-redir",
    )
    let opts = @http_client.RequestOptions::default().with_timeout(1000)
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), "ok")
    let lines = resp.timeline.map(fn(e) { e.to_string() }).join("\n")
    assert_true(lines.contains("* Ignoring the response body"))
    let before_redirect = lines.split("* Redirect 302").head().unwrap_or("")
    assert_false(before_redirect.contains("received]"))
  }
}

///|
async test "client: max_head_bytes 取 Int32 最大值时不溢出" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      serve_once(
        server,
        @utf8.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
      )
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/max-head",
    )
    let opts = @http_client.RequestOptions::default().with_max_head_bytes(
      2147483647,
    )
    let resp = @http_client.send(
      @http_client.HttpRequest::new("GET", url),
      options=opts,
    )
    assert_eq(resp.status, 200)
    assert_eq(resp.text(), "ok")
  }
}

///|
async test "client: 响应头条数超上限报 BadResponse" {
  let (server, port) = start_server()
  defer server.close()
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      let buf = @buffer.Buffer()
      buf.write_string_utf8("HTTP/1.1 200 OK\r\n")
      for _ in 0..<1025 {
        buf.write_string_utf8("X: 1\r\n")
      }
      buf.write_string_utf8("\r\n")
      serve_once(server, buf.to_bytes())
    }
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/many-headers",
    )
    let outcome = try {
      ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
      "ok"
    } catch {
      e => Show::to_string(e)
    }
    assert_eq(outcome, "bad response: too many response headers")
  }
}
