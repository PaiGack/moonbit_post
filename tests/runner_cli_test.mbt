///|
/// `cmd/main run` 的端到端验收：真起一个环回 HTTP 服务、真跑可执行文件，
/// 钉住 P4 的两条：
///
/// - `moon run ... -- run collection.json` 批量跑完出报告
/// - 断言失败退出码非 0

///|
/// 嵌套 `moon build cmd/main`，产物落在独立 target dir。
async fn build_runner_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    ["build", "cmd/main", "--target", "native", "--target-dir", "_build/runner"],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/main failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/runner/native/debug/build/cmd/main/main.exe"
}

///|
/// 读一条请求（读到 header 结束为止）。
async fn read_req(conn : @socket.Tcp) -> String {
  let buf = StringBuilder()
  let tmp : FixedArray[Byte] = FixedArray::make(4096, b'\x00')
  for ;; {
    let n = conn.read(tmp, offset=0, max_len=4096) catch { _ => 0 }
    if n <= 0 {
      break
    }
    buf.write_string(@utf8.decode_lossy(tmp.unsafe_reinterpret_as_bytes()[:n]))
    if buf.to_string().contains("\r\n\r\n") {
      break
    }
  }
  buf.to_string()
}

///|
/// 最小路由：`/login` 200 + token，`/users` 500。
async fn serve_runner(server : @socket.TcpServer, count : Int32) -> Unit {
  for _ in 0..<count {
    let (conn, _addr) = server.accept() catch { _ => return }
    let req = read_req(conn)
    let (status, body) = if req.contains("/login") {
      ("200 OK", "{\"token\":\"abc123\"}")
    } else if req.contains("/users") {
      ("500 Internal Server Error", "{\"error\":\"boom\"}")
    } else {
      ("404 Not Found", "{}")
    }
    let head = "HTTP/1.1 " +
      status +
      "\r\nContent-Type: application/json\r\nContent-Length: " +
      body.length().to_string() +
      "\r\nConnection: close\r\n\r\n"
    conn.write(@utf8.encode(head)) catch {
      _ => ()
    }
    conn.write(@utf8.encode(body)) catch {
      _ => ()
    }
    conn.close()
  }
}

///|
/// 写一份指向环回端口的临时 collection：login 全过，users 断言失败。
async fn write_runner_collection(port : Int32) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/runner_collection.json"
  let text = "{\n" +
    "  \"variable\": [{ \"key\": \"baseUrl\", \"value\": \"http://127.0.0.1:" +
    port.to_string() +
    "\" }],\n" +
    "  \"info\": { \"name\": \"cli demo\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"login\", \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
    "        \"status == 200\",\n" +
    "        \"header Content-Type contains application/json\",\n" +
    "        \"json_path $.token exists\",\n" +
    "        \"response_time < 5000\"\n" +
    "      ] } } ],\n" +
    "      \"request\": { \"method\": \"POST\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/login\" } } },\n" +
    "    { \"name\": \"users\", \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\n" +
    "        \"status == 200\",\n" +
    "        \"json_path $.token exists\"\n" +
    "      ] } } ],\n" +
    "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/users\" } } }\n" +
    "  ]\n" +
    "}\n"
  @fs.write_file(path, text)
  path
}

///|
/// 验收一：`run collection.json` 批量跑完出报告，断言失败退出码非 0。
async test "cli run: 批量跑出报告，断言失败退非 0" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 2))
      let (code, out) = @process.collect_stdout(app, ["run", collection])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if !text.contains("cli demo — 1 passed, 1 failed, 0 errored (2 total)") {
        fail("report summary missing: \{text}")
      }
      if !text.contains("PASS   POST http://127.0.0.1:") {
        fail("passed case missing: \{text}")
      }
      if !text.contains("FAIL   GET http://127.0.0.1:") {
        fail("failed case missing: \{text}")
      }
      if !text.contains("status: expected 200, got 500") {
        fail("failure reason missing: \{text}")
      }
    })
  })
}

///|
/// 验收二：全部通过时退出码为 0（只跑 login 一条）。
async test "cli run: 全过退出码 0" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let cwd = @env.current_dir().unwrap_or(".")
  let collection = "\{cwd}/_build/runner_ok_collection.json"
  @fs.write_file(
    collection,
    "{\n" +
    "  \"info\": { \"name\": \"ok\" },\n" +
    "  \"item\": [ { \"name\": \"login\",\n" +
    "    \"event\": [ { \"listen\": \"test\", \"script\": { \"exec\": [\"status == 200\", \"json_path $.token == \\\"abc123\\\"\"] } } ],\n" +
    "    \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
    server.addr.port().to_string() +
    "/login\" } } } ]\n}\n",
  )
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 1))
      let (code, out) = @process.collect_stdout(app, ["run", collection])
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("ok — 1 passed, 0 failed, 0 errored (1 total)") {
        fail("report summary missing: \{text}")
      }
    })
  })
}

///|
/// `--json` 输出能被当作 JSON 读回来。
async test "cli run --json: 输出是合法 JSON" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 2))
      let (code, out) = @process.collect_stdout(app, [
        "run", collection, "--json",
      ])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}")
      }
      guard @json.parse(text[:]) is Object(root) else {
        fail("output is not a JSON object: \{text}")
      }
      guard root.get("summary") is Some(Object(summary)) else {
        fail("missing summary: \{text}")
      }
      if summary.get("failed") != Some(@json.Json::number(1.0)) {
        fail("unexpected failed count: \{text}")
      }
    })
  })
}

///|
/// 写一份指向环回端口的 YAML OpenAPI 3.0 文档（故意用 YAML，钉住「YAML 也能跑」）。
async fn write_openapi_yaml(port : Int32) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/openapi_cli.yaml"
  let text = "openapi: 3.0.3\n" +
    "info:\n" +
    "  title: openapi cli demo\n" +
    "servers:\n" +
    "  - url: http://127.0.0.1:" +
    port.to_string() +
    "\n" +
    "paths:\n" +
    "  /login:\n" +
    "    post:\n" +
    "      summary: Login\n" +
    "      tags: [auth]\n" +
    "      responses:\n" +
    "        \"200\":\n" +
    "          description: ok\n" +
    "  /users:\n" +
    "    get:\n" +
    "      summary: List users\n" +
    "      tags: [auth]\n" +
    "      responses:\n" +
    "        \"200\":\n" +
    "          description: ok\n"
  @fs.write_file(path, text)
  path
}

///|
/// OpenAPI YAML 文档也能 `run`：按 tag 分组、地址来自 `servers`。
async test "cli run: OpenAPI YAML 文档批量跑" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let doc = write_openapi_yaml(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 2))
      let (code, out) = @process.collect_stdout(app, ["run", doc])
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains(
          "openapi cli demo — 2 passed, 0 failed, 0 errored (2 total)",
        ) {
        fail("report summary missing: \{text}")
      }
      if !text.contains("POST http://127.0.0.1:") {
        fail("request line missing: \{text}")
      }
    })
  })
}

///|
/// 认不出的文档：stderr 一句话说清支持哪几种，退出码 2。
async test "cli run: 认不出的文档报错退 2" {
  let app = build_runner_app()
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/unknown_doc.json"
  @fs.write_file(path, "{\"hello\": \"world\"}")
  // 诊断信息走 stderr，得单独接出来看
  let err_out = @process.redirect_to_file("\{cwd}/_build/unknown_doc.stderr")
  let (code, _out) = @process.collect_stdout(app, ["run", path], stderr=err_out)
  let text = @fs.read_file("\{cwd}/_build/unknown_doc.stderr").text()
  if code != 2 {
    fail("expected exit code 2, got \{code}: \{text}")
  }
  if !text.contains("not a supported document") {
    fail("hint missing: \{text}")
  }
  if !text.contains("openapi 3.1") {
    fail("supported formats not listed: \{text}")
  }
}
