///|
async fn cookie_runner_read_request(conn : @socket.Tcp) -> String {
  let buf = @buffer.Buffer()
  let tmp = FixedArray::make(4096, b'\x00')
  while true {
    match buf.to_bytes().find(b"\r\n\r\n") {
      Some(_) => break
      None => ()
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
async fn cookie_runner_server(
  server : @socket.TcpServer,
  seen : Array[String],
  responses : Array[String],
) -> Unit {
  for response in responses {
    let conn = server.accept() catch { _ => return }
    seen.push(cookie_runner_read_request(conn))
    conn.write(@utf8.encode(response)) catch {
      _ => ()
    }
    conn.close()
  }
}

///|
async test "runner: 同一 Cookie Jar 跨请求共享（登录 Set-Cookie → 后续请求自动带）" {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  defer server.close()
  let port = server.local_addr().port.to_int()
  let seen : Array[String] = []
  let json : Json = {
    "info": { "name": "cookie run" },
    "variable": [{ "key": "baseUrl", "value": "http://127.0.0.1:\{port}" }],
    "item": [
      {
        "name": "login",
        "request": { "method": "POST", "url": { "raw": "{{baseUrl}}/login" } },
      },
      {
        "name": "protected",
        "request": {
          "method": "GET",
          "url": { "raw": "{{baseUrl}}/protected" },
        },
      },
    ],
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let jar = @cookie.CookieJar::new()
  let report_holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_task_group(group => {
    group.spawn_bg() <| async fn() {
      cookie_runner_server(server, seen, [
        "HTTP/1.1 200 OK\r\nSet-Cookie: sid=abc; Path=/\r\nContent-Length: 2\r\n\r\nok",
        "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok",
      ])
    }
    let options = @runner.RunOptions::new(
      @collection.VarScope::from_collection(collection),
    ).with_cookie_jar(jar)
    report_holder.val = Some(@runner.run_collection(collection, options~))
  })
  let report = report_holder.val.unwrap()
  assert_eq(report.cases.length(), 2)
  assert_true(report.passed())
  assert_eq(seen.length(), 2)
  assert_false(seen[0].contains("Cookie:"))
  assert_true(seen[1].contains("Cookie: sid=abc\r\n"))
  assert_eq(jar.length(), 1)
}

///|
async test "runner: 响应多 Set-Cookie 后后续请求带多值 Cookie 头" {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  defer server.close()
  let port = server.local_addr().port.to_int()
  let seen : Array[String] = []
  let json : Json = {
    "info": { "name": "cookie multi run" },
    "variable": [{ "key": "baseUrl", "value": "http://127.0.0.1:\{port}" }],
    "item": [
      {
        "name": "login multi",
        "request": { "method": "GET", "url": { "raw": "{{baseUrl}}/login" } },
      },
      {
        "name": "protected",
        "request": {
          "method": "GET",
          "url": { "raw": "{{baseUrl}}/protected" },
        },
      },
    ],
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let jar = @cookie.CookieJar::new()
  let report_holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_task_group(group => {
    group.spawn_bg() <| async fn() {
      cookie_runner_server(server, seen, [
        "HTTP/1.1 200 OK\r\nSet-Cookie: a=1; Path=/\r\nSet-Cookie: b=2; Path=/\r\nContent-Length: 2\r\n\r\nok",
        "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok",
      ])
    }
    let options = @runner.RunOptions::new(
      @collection.VarScope::from_collection(collection),
    ).with_cookie_jar(jar)
    report_holder.val = Some(@runner.run_collection(collection, options~))
  })
  let report = report_holder.val.unwrap()
  assert_eq(report.cases.length(), 2)
  assert_true(report.passed())
  assert_eq(seen.length(), 2)
  assert_false(seen[0].contains("Cookie:"))
  assert_true(seen[1].contains("Cookie: a=1; b=2\r\n"))
  assert_eq(jar.length(), 2)
}
