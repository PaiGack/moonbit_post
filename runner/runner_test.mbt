///|
/// 本地环回服务：按请求路径回不同的响应，给批量跑做离线端到端。
async fn start_loopback() -> (@socket.TcpServer, Int32) {
  let server = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:0"),
    reuse_addr=true,
  )
  (server, server.local_addr().port.to_int())
}

///|
/// 读一条请求（读到 header 结束），返回请求行。
async fn read_request_line(conn : @socket.Tcp) -> String {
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
  let text = @utf8.decode_lossy(buf.to_bytes())
  match text.find("\r\n") {
    Some(i) => text[:i].to_owned()
    None => text
  }
}

///|
async fn respond(conn : @socket.Tcp, status : String, body : String) -> Unit {
  let head = "HTTP/1.1 " +
    status +
    "\r\nContent-Type: application/json\r\nContent-Length: " +
    @utf8.encode(body).length().to_string() +
    "\r\nConnection: close\r\n\r\n"
  conn.write(@utf8.encode(head)) catch {
    _ => ()
  }
  conn.write(@utf8.encode(body)) catch {
    _ => ()
  }
}

///|
/// 一个最小的多路由服务端：`/login` 回 200 + token，`/users` 回 500，
/// `/echo` 回 200；其它路径回 404。跑够 `count` 个连接就退出。
async fn serve_routes(server : @socket.TcpServer, count : Int32) -> Unit {
  for _ in 0..<count {
    let conn = server.accept() catch { _ => return }
    let line = read_request_line(conn)
    if line.contains("/login") {
      respond(conn, "200 OK", "{\"token\":\"abc\"}")
    } else if line.contains("/users") {
      respond(conn, "500 Internal Server Error", "{\"error\":\"boom\"}")
    } else if line.contains("/slow") {
      respond(conn, "200 OK", "{\"slow\":true}")
    } else {
      respond(conn, "404 Not Found", "{}")
    }
    conn.close()
  }
}

///|
fn runner_collection(port : Int32) -> String {
  "{\n" +
  "  \"variable\": [{ \"key\": \"baseUrl\", \"value\": \"http://127.0.0.1:" +
  port.to_string() +
  "\" }],\n" +
  "  \"info\": { \"name\": \"runner demo\" },\n" +
  "  \"item\": [\n" +
  "    { \"name\": \"auth\", \"item\": [\n" +
  "      { \"name\": \"login\", \"event\": [\n" +
  "          { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
  "            \"status == 200\",\n" +
  "            \"header Content-Type contains application/json\",\n" +
  "            \"json_path $.token == \\\"abc\\\"\",\n" +
  "            \"response_time < 5000\"\n" +
  "          ] } }\n" +
  "        ],\n" +
  "        \"request\": { \"method\": \"POST\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/login\" } } }\n" +
  "    ] },\n" +
  "    { \"name\": \"users\",\n" +
  "      \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\"status == 200\", \"json_path $.token exists\"] } } ],\n" +
  "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/users\" } } },\n" +
  "    { \"name\": \"broken\",\n" +
  "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/echo\" } } },\n" +
  "    { \"name\": \"badvar\",\n" +
  "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"{{nowhere}}/x\" } } }\n" +
  "  ]\n" +
  "}\n"
}

///|
async test "runner: 批量跑出报告，断言失败/请求出错各自记账" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(runner_collection(port)[:]) catch {
    _ => abort("bad runner collection json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad runner collection")
  }
  // 4 条请求：login 通过、users 断言失败、broken 无断言（默认通过）、badvar 插值失败
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_task_group(group => {
    group.spawn_bg(() => serve_routes(server, 3))
    holder.val = Some(
      @runner.run_collection(
        collection,
        options=@runner.RunOptions::new(
          @collection.VarScope::from_collection(collection),
        ),
      ),
    )
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases.length(), 4)
  assert_eq(report.cases.map(fn(c) { c.name }), [
    "auth/login", "users", "broken", "badvar",
  ])
  assert_eq(report.cases[0].outcome, Passed)
  assert_eq(report.cases[0].status, Some(200))
  assert_eq(
    report.cases[0].url,
    "http://127.0.0.1:" + port.to_string() + "/login",
  )
  assert_eq(report.cases[1].outcome, AssertFailed(2))
  match report.cases[1].asserts.results {
    [first, second] => {
      assert_true(first.verdict is Fail(_))
      assert_true(second.verdict is Fail(_))
    }
    _ => fail("users should have 2 assertions")
  }
  // 没写断言的请求：请求成功即通过
  assert_eq(report.cases[2].outcome, Passed)
  // 变量未定义 → 请求没发出去，记 errored 且带原因
  assert_true(report.cases[3].outcome is Errored(_))
  assert_eq(report.cases[3].status, None)
  assert_true(report.cases[3].error.unwrap().contains("nowhere"))
  assert_false(report.passed())
  assert_eq(report.passed_count(), 2)
  assert_eq(report.failed_count(), 1)
  assert_eq(report.errored_count(), 1)
}

///|
async test "runner: 全过时 passed 为 true" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"ok\" },\n  \"item\": [\n" +
    "    { \"name\": \"login\",\n" +
    "      \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\"status == 200\", \"json_path $.token exists\"] } } ],\n" +
    "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/login\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_task_group(group => {
    group.spawn_bg(() => serve_routes(server, 1))
    holder.val = Some(@runner.run_collection(collection))
  })
  let report = holder.val.unwrap()
  assert_true(report.passed())
  assert_eq(report.passed_count(), 1)
  assert_eq(report.failed_count(), 0)
  assert_eq(report.errored_count(), 0)
  assert_true(report.to_text().contains("1 passed, 0 failed, 0 errored"))
}

///|
async test "runner: 超时记为 errored 不中断后面的请求" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"timeout\" },\n  \"item\": [\n" +
    "    { \"name\": \"slow\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/slow\" } } },\n" +
    "    { \"name\": \"login\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/login\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  // 服务端：第一条连接只读不回（让客户端超时），第二条正常回 200
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let first = server.accept() catch { _ => return }
      ignore(read_request_line(first))
      let second = server.accept() catch { _ => return }
      ignore(read_request_line(second))
      respond(second, "200 OK", "{}")
      second.close()
      first.close()
    })
    holder.val = Some(
      @runner.run_collection(
        collection,
        options=@runner.RunOptions::new(@collection.VarScope::new()).with_timeout(
          300,
        ),
      ),
    )
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases.length(), 2)
  assert_true(report.cases[0].outcome is Errored(_))
  assert_true(report.cases[0].error.unwrap().contains("timed out"))
  assert_eq(report.cases[1].outcome, Passed)
}

///|
/// fixture 本身能被解析、断言也能被解析出来（不真发请求，只看解析）。
async test "runner fixture: 断言脚本能被解析" {
  let text = @async_fs.read_file("runner/fixtures/runner_collection.json").text()
  let collection = @collection.parse_collection_json(text[:]) catch {
    _ => abort("bad fixture")
  }
  let items = collection.request_items()
  assert_eq(items.map(fn(i) { i.name }), ["login", "list users", "get user"])
  let login_lines = @collection.test_script_lines(items[0].extra)
  let parsed = @collection.parse_script(login_lines)
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 5)
  assert_eq(parsed.assertions[0].target, Status)
  let user_lines = @collection.test_script_lines(items[2].extra)
  assert_eq(@collection.parse_script(user_lines).assertions.length(), 1)
}

///|
async test "runner: follow_redirects=false 停在 302 不跟随后续跳转" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"redirect off\" },\n  \"item\": [\n" +
    "    { \"name\": \"redir\", \"request\": { \"method\": \"GET\", \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/start\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        let conn = server.accept() catch { _ => return }
        ignore(read_request_line(conn))
        let head = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" +
          port.to_string() +
          "/next\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        conn.write(@utf8.encode(head)) catch {
          _ => ()
        }
        conn.close()
      })
      holder.val = Some(
        @runner.run_collection(
          collection,
          options=@runner.RunOptions::new(
            @collection.VarScope::from_collection(collection),
          ).with_follow_redirects(false),
        ),
      )
    })
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases.length(), 1)
  assert_eq(report.cases[0].outcome, Passed)
  assert_eq(report.cases[0].status, Some(302))
}

///|
async test "runner: 单请求 x-mpost-settings 覆盖 RunOptions 默认值" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"per request settings\" },\n  \"item\": [\n" +
    "    { \"name\": \"redir\", \"request\": { \"method\": \"GET\", \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/start\" }, \"x-mpost-settings\": { \"follow_redirects\": false, \"verify_tls\": false } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        let conn = server.accept() catch { _ => return }
        ignore(read_request_line(conn))
        let head = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" +
          port.to_string() +
          "/next\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        conn.write(@utf8.encode(head)) catch {
          _ => ()
        }
        conn.close()
      })
      holder.val = Some(
        @runner.run_collection(
          collection,
          options=@runner.RunOptions::new(
            @collection.VarScope::from_collection(collection),
          ),
        ),
      )
    })
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases.length(), 1)
  assert_eq(report.cases[0].outcome, Passed)
  assert_eq(report.cases[0].status, Some(302))
}

///|
async test "runner: capture_body 捕获响应体，默认不带" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"body\" },\n  \"item\": [\n" +
    "    { \"name\": \"login\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/login\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_routes(server, 1))
      holder.val = Some(
        @runner.run_collection(
          collection,
          options=@runner.RunOptions::new(
            @collection.VarScope::from_collection(collection),
          ).with_capture_body(true),
        ),
      )
    })
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases[0].body, Some("{\"token\":\"abc\"}"))
  assert_eq(report.cases[0].body_truncated, false)
  // 默认不捕获 body（构造器初始值）
  assert_eq(
    @runner.CaseResult::new(
      "x",
      "GET",
      "http://x",
      Passed,
      Some(200),
      1L,
      @runner.CaseAssert::new([], []),
      None,
    ).body,
    None,
  )
}

///|
async test "runner: 响应体截断时默认报告也保留截断诊断" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"truncated\" },\n  \"item\": [\n" +
    "    { \"name\": \"login\", \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
    "      \"status == 200\", \"json_path $.token exists\"\n" +
    "    ] } } ], \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/login\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_routes(server, 1))
      holder.val = Some(
        @runner.run_collection(
          collection,
          options=@runner.RunOptions::new(
            @collection.VarScope::from_collection(collection),
          ).with_max_body_bytes(8),
        ),
      )
    })
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases[0].body, None)
  assert_true(report.cases[0].body_truncated)
  assert_eq(report.cases[0].outcome, AssertFailed(1))
  let msg = match report.cases[0].asserts.results[1].verdict {
    Pass => fail("should fail")
    Fail(m) => m
  }
  assert_eq(
    msg, "json_path $.token: response body is not JSON (truncated at max_body_bytes)",
  )
  assert_true(report.to_text().contains("body (truncated at max_body_bytes)"))
  guard report.to_json() is Object(root) else { fail("root is not an object") }
  guard root.get("cases") is Some(Array(out_cases)) else {
    fail("missing cases")
  }
  guard out_cases[0] is Object(case) else { fail("case is not an object") }
  assert_eq(case.get("body_truncated"), Some(Json::boolean(true)))
  assert_true(case.get("body") is None)
}

///|
async test "runner: 多行 pm.test + pm.expect(pm.response.code) 在非 2xx 时失败" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"probe\" },\n  \"item\": [\n" +
    "    { \"name\": \"users\", \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
    "      \"pm.test(\\\"status 200\\\", function () {\",\n" +
    "      \"  pm.expect(pm.response.code).to.equal(200);\",\n" +
    "      \"});\"\n" +
    "    ] } } ],\n" +
    "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/users\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_routes(server, 1))
      holder.val = Some(@runner.run_collection(collection))
    })
  })
  let report = holder.val.unwrap()
  assert_eq(report.cases[0].outcome, AssertFailed(1))
  assert_eq(report.cases[0].status, Some(500))
  assert_true(report.to_text().contains("status: expected 200, got 500"))
}

///|
async test "runner: 认不出的脚本行判失败而不是静默 PASS" {
  let (server, port) = start_loopback()
  defer server.close()
  let json = @json.parse(
    ("{\n  \"info\": { \"name\": \"probe\" },\n  \"item\": [\n" +
    "    { \"name\": \"login\", \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
    "      \"pm.sendRequest('http://x', function () {});\"\n" +
    "    ] } } ],\n" +
    "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    port.to_string() +
    "/login\" } } }\n  ]\n}")[:],
  ) catch {
    _ => abort("bad json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let holder : Ref[@runner.RunReport?] = Ref(None)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_routes(server, 1))
      holder.val = Some(@runner.run_collection(collection))
    })
  })
  let report = holder.val.unwrap()
  assert_true(report.cases[0].outcome is AssertFailed(_))
  assert_false(report.passed())
  assert_true(report.to_text().contains("unsupported script line"))
}
