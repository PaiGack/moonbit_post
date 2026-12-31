///|
async fn cookie_read_request(conn : @socket.Tcp) -> String {
  let buf = @buffer.Buffer()
  let tmp = FixedArray::make(4096, b'\x00')
  while true {
    let data = buf.to_bytes()
    if data.find(b"\r\n\r\n") is Some(_) {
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
async fn cookie_start_server() -> (@socket.TcpServer, Int32) {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  (server, server.local_addr().port.to_int())
}

///|
async fn cookie_serve_sequence(
  server : @socket.TcpServer,
  responses : Array[String],
  seen : Array[String],
) -> Unit {
  for response in responses {
    let conn = server.accept() catch { _ => return }
    let req = cookie_read_request(conn)
    seen.push(req)
    conn.write(@utf8.encode(response)) catch {
      _ => ()
    }
    conn.close()
  }
}

///|
fn cookie_response(
  status : String,
  extra : String,
  body~ : String = "",
) -> String {
  "HTTP/1.1 " +
  status +
  "\r\n" +
  extra +
  "Content-Length: " +
  body.length().to_string() +
  "\r\n\r\n" +
  body
}

///|
async test "cookie: send 重定向逐跳注入、跨 path 不残留自动 Cookie" {
  let (server, port) = cookie_start_server()
  defer server.close()
  let seen : Array[String] = []
  let responses = [
    cookie_response(
      "302 Found", "Location: /other\r\nSet-Cookie: q=2; Path=/\r\n",
    ),
    cookie_response("200 OK", "", body="ok"),
  ]
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      cookie_serve_sequence(server, responses, seen)
    }
    let jar = @cookie.CookieJar::new()
    assert_true(
      jar.store(
        @cookie.Cookie::new("p", "1", "127.0.0.1", "/start", created_at=1L),
        1L,
      ),
    )
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/start",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    let opts = @http_client.RequestOptions::default().with_cookie_jar(Some(jar))
    let resp = @http_client.send(req, options=opts)
    assert_eq(resp.status, 200)
    assert_eq(resp.cookies_stored, 1)
    assert_eq(seen.length(), 2)
    assert_true(seen[0].contains("Cookie: p=1\r\n"))
    assert_true(seen[1].contains("Cookie: q=2\r\n"))
    assert_false(seen[1].contains("p=1"))
    // 调用方原始请求不被注入修改
    assert_false(req.has_header("Cookie"))
  }
}

///|
async test "cookie: 显式 Cookie 头整链优先，响应仍更新 jar" {
  let (server, port) = cookie_start_server()
  defer server.close()
  let seen : Array[String] = []
  let responses = [
    cookie_response(
      "302 Found", "Location: /other\r\nSet-Cookie: q=2; Path=/\r\n",
    ),
    cookie_response("200 OK", "", body="ok"),
  ]
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      cookie_serve_sequence(server, responses, seen)
    }
    let jar = @cookie.CookieJar::new()
    assert_true(
      jar.store(
        @cookie.Cookie::new("jar_cookie", "1", "127.0.0.1", "/", created_at=1L),
        1L,
      ),
    )
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/start",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    req.set_header("Cookie", "manual=1")
    let opts = @http_client.RequestOptions::default().with_cookie_jar(Some(jar))
    let resp = @http_client.send(req, options=opts)
    assert_eq(resp.status, 200)
    assert_true(seen[0].contains("Cookie: manual=1\r\n"))
    assert_false(seen[0].contains("jar_cookie"))
    // 同源重定向保留显式 Cookie，仍不注入 jar；响应 Set-Cookie 仍写入
    assert_true(seen[1].contains("Cookie: manual=1\r\n"))
    assert_false(seen[1].contains("jar_cookie"))
    assert_eq(
      jar.header_value(@cookie.CookieUrl::new("http", "127.0.0.1", "/"), 1L),
      Some("jar_cookie=1; q=2"),
    )
  }
}

///|
async test "cookie: open_stream 重定向与 SSE 建连响应吸收、多 Set-Cookie 与坏头 warning" {
  let (server, port) = cookie_start_server()
  defer server.close()
  let seen : Array[String] = []
  let responses = [
    cookie_response(
      "302 Found", "Location: /events\r\nSet-Cookie: a=1; Path=/\r\nSet-Cookie: b=2; Path=/\r\nSet-Cookie: bad name=1\r\n",
    ),
    cookie_response(
      "200 OK",
      "Content-Type: text/event-stream\r\n",
      body="data: x\n\n",
    ),
  ]
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      cookie_serve_sequence(server, responses, seen)
    }
    let jar = @cookie.CookieJar::new()
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/login",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    let opts = @http_client.RequestOptions::default().with_cookie_jar(Some(jar))
    match @http_client.open_stream(req, options=opts) {
      Full(_) => fail("expected SSE stream")
      Sse(stream) => {
        defer stream.close()
        assert_eq(stream.status(), 200)
        assert_eq(stream.cookies_stored(), 2)
        assert_true(
          stream
          .timeline()
          .any(fn(entry) { entry.text.contains("Set-Cookie ignored") }),
        )
        assert_eq(stream.next_event().unwrap().data, "x")
      }
    }
    assert_true(seen[1].contains("Cookie: a=1; b=2\r\n"))
  }
}

///|
async test "cookie: open_stream 普通响应返回 Full 时也吸收并累计" {
  let (server, port) = cookie_start_server()
  defer server.close()
  let seen : Array[String] = []
  let responses = [
    cookie_response("200 OK", "Set-Cookie: f=1; Path=/\r\n", body="ok"),
  ]
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      cookie_serve_sequence(server, responses, seen)
    }
    let jar = @cookie.CookieJar::new()
    let url = @http_client.HttpUrl::parse(
      "http://127.0.0.1:" + port.to_string() + "/full",
    )
    let req = @http_client.HttpRequest::new("GET", url)
    let opts = @http_client.RequestOptions::default().with_cookie_jar(Some(jar))
    match @http_client.open_stream(req, options=opts) {
      Full(resp) => {
        assert_eq(resp.status, 200)
        assert_eq(resp.cookies_stored, 1)
        assert_eq(resp.text(), "ok")
      }
      Sse(_) => fail("expected full response")
    }
    assert_eq(
      jar.header_value(@cookie.CookieUrl::new("http", "127.0.0.1", "/full"), 2L),
      Some("f=1"),
    )
  }
}

///|
async test "cookie: 多值 Set-Cookie（含 Expires 逗号）与单值 Set-Cookie、多值 Cookie 头" {
  let (server, port) = cookie_start_server()
  defer server.close()
  let seen : Array[String] = []
  let responses = [
    cookie_response(
      "200 OK",
      "Set-Cookie: a=1; Path=/\r\n" +
      "Set-Cookie: b=2; Path=/api; Expires=Wed, 21 Oct 2099 07:28:00 GMT\r\n",
      body="ok",
    ),
    cookie_response("200 OK", "Set-Cookie: c=3; Path=/\r\n", body="ok"),
    cookie_response("200 OK", "", body="ok"),
  ]
  @async.with_task_group() <| group => {
    group.spawn_bg() <| async fn() {
      cookie_serve_sequence(server, responses, seen)
    }
    let jar = @cookie.CookieJar::new()
    let opts = @http_client.RequestOptions::default().with_cookie_jar(Some(jar))
    let base = "http://127.0.0.1:" + port.to_string()
    let first = @http_client.send(
      @http_client.HttpRequest::new(
        "GET",
        @http_client.HttpUrl::parse(base + "/start"),
      ),
      options=opts,
    )
    assert_eq(first.status, 200)
    assert_eq(first.cookies_stored, 2)
    assert_eq(jar.length(), 2)
    // 同一响应多条 Set-Cookie 全部生效：下一条请求带多值 Cookie 头
    let second = @http_client.send(
      @http_client.HttpRequest::new(
        "GET",
        @http_client.HttpUrl::parse(base + "/api/data"),
      ),
      options=opts,
    )
    assert_eq(second.status, 200)
    assert_eq(second.cookies_stored, 1)
    assert_true(seen[1].contains("Cookie: b=2; a=1\r\n"))
    // 单条 Set-Cookie 也写入；path 不匹配的 b 不再发送
    let third = @http_client.send(
      @http_client.HttpRequest::new(
        "GET",
        @http_client.HttpUrl::parse(base + "/other"),
      ),
      options=opts,
    )
    assert_eq(third.status, 200)
    assert_eq(third.cookies_stored, 0)
    assert_true(seen[2].contains("Cookie: a=1; c=3\r\n"))
    assert_false(seen[2].contains("b=2"))
  }
}
