///|
/// `cmd/mpost run` 的端到端验收：真起一个环回 HTTP 服务、真跑可执行文件，
/// 钉住 P4 的两条：
///
/// - `moon run ... -- run collection.json` 批量跑完出报告
/// - 断言失败退出码非 0

///|
/// 嵌套 `moon build cmd/mpost`，产物落在独立 target dir。
async fn build_runner_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    [
      "build", "cmd/mpost", "--target", "native", "--target-dir", "_build/runner",
    ],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/mpost failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/runner/native/debug/build/cmd/mpost/mpost.exe"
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

///|
/// 在工作区目录里写一份 `.mpost/`：collection 级变量 `baseUrl` + 两条原生请求
/// （`login` 断言全过，`users` 断言失败，各带 `assertions`）。
async fn write_run_workspace(root : String, port : Int32) -> Unit {
  @fs.mkdir("\{root}/.mpost/requests", recursive=true, allow_exist=true)
  let ws : Json = {
    "name": Json::string("runws"),
    "variables": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string("http://127.0.0.1:" + port.to_string()),
      },
    ]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-run0000000000001"),
      },
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-run0000000000002"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws.stringify(indent=2) + "\n")
  let login : Json = {
    "id": Json::string("req-run0000000000001"),
    "name": Json::string("login"),
    "request": {
      "method": Json::string("POST"),
      "url": { "raw": Json::string("{{baseUrl}}/login") },
    },
    "assertions": Json::array([
      Json::string("status == 200"),
      Json::string("json_path $.token exists"),
    ]),
  }
  let users : Json = {
    "id": Json::string("req-run0000000000002"),
    "name": Json::string("users"),
    "request": {
      "method": Json::string("GET"),
      "url": { "raw": Json::string("{{baseUrl}}/users") },
    },
    "assertions": Json::array([Json::string("status == 200")]),
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-run0000000000001.json",
    login.stringify(indent=2) + "\n",
  )
  @fs.write_file(
    "\{root}/.mpost/requests/req-run0000000000002.json",
    users.stringify(indent=2) + "\n",
  )
}

///|
/// #41 验收一：`mpost run` 无参（工作区目录里）跑出报告，断言失败退 1。
async test "cli run: 无参跑当前工作区，断言失败退 1" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let root = @fs.tmpdir(prefix="mpostrun")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  write_run_workspace(root, server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 2))
      let (code, out) = @process.collect_stdout(app, ["run"], cwd=root, extra_env={
        "MPOST_WORKSPACE": "",
      })
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if !text.contains("runws — 1 passed, 1 failed, 0 errored (2 total)") {
        fail("report summary missing: \{text}")
      }
      if !text.contains("PASS   POST http://127.0.0.1:") {
        fail("passed case missing: \{text}")
      }
      if !text.contains("status: expected 200, got 500") {
        fail("failure reason missing: \{text}")
      }
    })
  })
}

///|
/// #41 验收二：无参 `run --json` 输出合法 JSON；变量来自 `workspace.json`
/// （`{{baseUrl}}` 插值成功）。
async test "cli run: 无参跑工作区 --json" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let root = @fs.tmpdir(prefix="mpostrun")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  write_run_workspace(root, server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 2))
      let (code, out) = @process.collect_stdout(
        app,
        ["run", "--json"],
        cwd=root,
        extra_env={ "MPOST_WORKSPACE": "" },
      )
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      guard @json.parse(text[:]) is Object(obj) else {
        fail("output is not a JSON object: \{text}")
      }
      guard obj.get("summary") is Some(Object(summary)) else {
        fail("missing summary: \{text}")
      }
      if summary.get("failed") != Some(@json.Json::number(1.0)) {
        fail("unexpected failed count: \{text}")
      }
    })
  })
}

///|
/// #41 验收三：没有工作区的目录里 `mpost run` 无参 → stderr 一句话，退 2，
/// 且不顺手建 `.mpost/`。
async test "cli run: 没有工作区时报错退 2，不新建 .mpost/" {
  let app = build_runner_app()
  let root = @fs.tmpdir(prefix="mpostempty")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let err_path = "\{root}/run.stderr"
  let err_out = @process.redirect_to_file(err_path)
  let (code, _out) = @process.collect_stdout(
    app,
    ["run"],
    cwd=root,
    extra_env={ "MPOST_WORKSPACE": "" },
    stderr=err_out,
  )
  let text = @fs.read_file(err_path).text()
  if code != 2 {
    fail("expected exit code 2, got \{code}: \{text}")
  }
  if !text.contains("no workspace found") {
    fail("hint missing: \{text}")
  }
  if @fs.exists("\{root}/.mpost") {
    fail("`run` created a workspace without being asked")
  }
}

///|
/// #81 验收：`--timeout` / `--connect-timeout` / `--max-body` 三个 flag 都认；
/// 后面的值不是正整数 → usage + 退 2。
async test "cli run: 限制 flag 认值；非法值退 2" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 1))
      let (code, out) = @process.collect_stdout(app, [
        "run", collection, "--timeout", "5000", "--connect-timeout", "2000", "--max-body",
        "1024",
      ])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1 (users fails), got \{code}: \{text}")
      }
    })
  })
  // 非正整数 → 退 2（usage 打到 stderr）
  let err_path = "\{@fs.tmpdir(prefix="mpostflags")}/run.stderr"
  let err_out = @process.redirect_to_file(err_path)
  let (code, _out) = @process.collect_stdout(
    app,
    ["run", collection, "--timeout", "0"],
    stderr=err_out,
  )
  if code != 2 {
    fail("expected exit code 2 for --timeout 0, got \{code}")
  }
  let (code2, _out2) = @process.collect_stdout(
    app,
    ["run", collection, "--max-body", "abc"],
    stderr=err_out,
  )
  if code2 != 2 {
    fail("expected exit code 2 for --max-body abc, got \{code2}")
  }
}

///|
/// #81 验收：环境变量 `MPOST_TIMEOUT_MS` 生效（给个 1ms —— 环回服务要 sleep，
/// 请求必然超时），且非法值给一行明确报错退 2（不静默回退）。
async test "cli run: MPOST_TIMEOUT_MS 生效，非法值退 2" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      // 每个连接都慢 200ms 再回，1ms 超时必炸
      group.spawn_bg(no_wait=true, () => {
        for _ in 0..<2 {
          let (conn, _addr) = server.accept() catch { _ => continue }
          ignore(read_req(conn))
          @async.sleep(200)
          let head = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
          conn.write(@utf8.encode(head)) catch {
            _ => ()
          }
          conn.close()
        }
      })
      let (code, out) = @process.collect_stdout(
        app,
        ["run", collection, "--json"],
        extra_env={ "MPOST_TIMEOUT_MS": "1", "MPOST_WORKSPACE": "" },
      )
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1 (timeout), got \{code}: \{text}")
      }
      if !text.contains("timed out") {
        fail("timeout reason missing: \{text}")
      }
    })
  })
  // 非法环境变量 → stderr 一句话，退 2
  let root = @fs.tmpdir(prefix="mpostenvbad")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let err_path = "\{root}/run.stderr"
  let err_out = @process.redirect_to_file(err_path)
  let (code, _out) = @process.collect_stdout(
    app,
    ["run", collection],
    extra_env={ "MPOST_TIMEOUT_MS": "abc", "MPOST_WORKSPACE": "" },
    stderr=err_out,
  )
  let err_text = @fs.read_file(err_path).text()
  if code != 2 {
    fail("expected exit code 2, got \{code}: \{err_text}")
  }
  if !err_text.contains("invalid MPOST_TIMEOUT_MS") {
    fail("env error message missing: \{err_text}")
  }
}

///|
/// #81 验收：`workspace.json` 的 `settings` 段也能生效，且
/// 环境变量优先于 `settings`。
async test "cli run: workspace settings 生效，环境变量优先" {
  let app = build_runner_app()
  let root = @fs.tmpdir(prefix="mpostsettings")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  // 起一个慢服务：每个连接 sleep 200ms 再回，settings 的 1ms 超时必炸
  let slow = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer slow.close()
  write_run_workspace(root, slow.addr.port())
  let ws_path = "\{root}/.mpost/workspace.json"
  let ws_json = @fs.read_file(ws_path).text()
  guard @json.parse(ws_json[:]) is Object(m) else {
    fail("workspace.json is not an object")
  }
  m.set("settings", {
    "timeout_ms": Json::number(1),
    "connect_timeout_ms": Json::number(5000),
    "max_body_bytes": Json::number(1024),
  })
  @fs.write_file(ws_path, Json::object(m).stringify(indent=2) + "\n")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for _ in 0..<2 {
          let (conn, _addr) = slow.accept() catch { _ => continue }
          ignore(read_req(conn))
          @async.sleep(200)
          let head = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
          conn.write(@utf8.encode(head)) catch {
            _ => ()
          }
          conn.close()
        }
      })
      let (code, out) = @process.collect_stdout(
        app,
        ["run", "--json"],
        cwd=root,
        extra_env={ "MPOST_WORKSPACE": "" },
      )
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1 (settings timeout), got \{code}: \{text}")
      }
      if !text.contains("timed out") {
        fail("settings timeout not applied: \{text}")
      }
    })
  })
  // 环境变量给的 20s 覆盖 settings 的 1ms：换一个正常服务，不超时（只是断言失败退 1）
  let fast = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer fast.close()
  write_run_workspace(root, fast.addr.port())
  let ws_json2 = @fs.read_file(ws_path).text()
  guard @json.parse(ws_json2[:]) is Object(m2) else {
    fail("workspace.json is not an object")
  }
  m2.set("settings", {
    "timeout_ms": Json::number(1),
    "connect_timeout_ms": Json::number(5000),
    "max_body_bytes": Json::number(1024),
  })
  @fs.write_file(ws_path, Json::object(m2).stringify(indent=2) + "\n")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(fast, 2))
      let (code, out) = @process.collect_stdout(
        app,
        ["run", "--json"],
        cwd=root,
        extra_env={ "MPOST_TIMEOUT_MS": "20000", "MPOST_WORKSPACE": "" },
      )
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if text.contains("timed out") {
        fail("env timeout should win over settings: \{text}")
      }
    })
  })
}

///|
/// `active_env`（`.mpost/env/<name>.json`）优先于 `workspace.json` 的 `variables`，
/// 且 `disabled: true` 的环境变量不会覆盖下层变量。
async test "cli run: active_env 优先于 workspace.json 变量，disabled 变量不覆盖" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let root = @fs.tmpdir(prefix="mpostenv")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @fs.mkdir("\{root}/.mpost/requests", recursive=true, allow_exist=true)
  @fs.mkdir("\{root}/.mpost/env", recursive=true, allow_exist=true)
  let ws : Json = {
    "name": Json::string("envws"),
    "active_env": Json::string("dev"),
    "variables": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string("http://127.0.0.1:1"),
      },
      { "key": Json::string("keep"), "value": Json::string("from-ws") },
    ]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-env0000000000001"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws.stringify(indent=2) + "\n")
  let dev_env : Json = {
    "name": Json::string("dev"),
    "values": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string(
          "http://127.0.0.1:" + server.addr.port().to_string(),
        ),
      },
      {
        "key": Json::string("keep"),
        "value": Json::string("disabled-in-env"),
        "disabled": Json::boolean(true),
      },
    ]),
  }
  @fs.write_file(
    "\{root}/.mpost/env/dev.json",
    dev_env.stringify(indent=2) + "\n",
  )
  let req : Json = {
    "id": Json::string("req-env0000000000001"),
    "name": Json::string("check_env"),
    "request": {
      "method": Json::string("GET"),
      "url": { "raw": Json::string("{{baseUrl}}/echo?keep={{keep}}") },
    },
    "assertions": Json::array([
      Json::string("status == 200"),
      Json::string("json_path $.ok == true"),
    ]),
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-env0000000000001.json",
    req.stringify(indent=2) + "\n",
  )
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        let (conn, _addr) = server.accept() catch { _ => return }
        let raw = read_req(conn)
        let (status, body) = if raw.contains("/echo?keep=from-ws") {
          ("200 OK", "{\"ok\":true}")
        } else {
          ("400 Bad Request", "{\"ok\":false}")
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
      })
      let (code, out) = @process.collect_stdout(app, ["run"], cwd=root, extra_env={
        "MPOST_WORKSPACE": "",
      })
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("1 passed, 0 failed, 0 errored") {
        fail("unexpected report: \{text}")
      }
    })
  })
}

///|
/// `active_env` 指向不存在的环境文件时不报错，回退到 `workspace.json` 变量。
async test "cli run: active_env 指向不存在的环境文件时回退到工作区变量" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let root = @fs.tmpdir(prefix="mpostenvmiss")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @fs.mkdir("\{root}/.mpost/requests", recursive=true, allow_exist=true)
  let ws : Json = {
    "name": Json::string("envmiss"),
    "active_env": Json::string("missing"),
    "variables": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string(
          "http://127.0.0.1:" + server.addr.port().to_string(),
        ),
      },
    ]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-envmiss000000001"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws.stringify(indent=2) + "\n")
  let login : Json = {
    "id": Json::string("req-envmiss000000001"),
    "name": Json::string("login"),
    "request": {
      "method": Json::string("POST"),
      "url": { "raw": Json::string("{{baseUrl}}/login") },
    },
    "assertions": Json::array([
      Json::string("status == 200"),
      Json::string("json_path $.token exists"),
    ]),
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-envmiss000000001.json",
    login.stringify(indent=2) + "\n",
  )
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 1))
      let (code, out) = @process.collect_stdout(app, ["run"], cwd=root, extra_env={
        "MPOST_WORKSPACE": "",
      })
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("1 passed, 0 failed, 0 errored") {
        fail("unexpected report: \{text}")
      }
    })
  })
}

///|
/// `--timeout` 覆盖环境变量 `MPOST_TIMEOUT_MS`：同一环境下 env 给 1ms 会超时，
/// 命令行再显式给 20000 时应按命令行生效（优先级 CLI > 环境变量）。
async test "cli run: --timeout 覆盖环境变量 MPOST_TIMEOUT_MS" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let cwd = @env.current_dir().unwrap_or(".")
  let collection = "\{cwd}/_build/runner_flag_timeout_collection.json"
  let doc : Json = {
    "info": { "name": Json::string("flagwins") },
    "item": [
      {
        "name": Json::string("slow"),
        "event": [
          {
            "listen": Json::string("test"),
            "script": {
              "exec": Json::array([
                Json::string("status == 200"),
                Json::string("json_path $.ok == true"),
              ]),
            },
          },
        ],
        "request": {
          "method": Json::string("GET"),
          "url": {
            "raw": Json::string(
              "http://127.0.0.1:" + server.addr.port().to_string() + "/slow",
            ),
          },
        },
      },
    ],
  }
  @fs.write_file(collection, doc.stringify(indent=2) + "\n")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for _ in 0..<2 {
          let (conn, _addr) = server.accept() catch { _ => continue }
          ignore(read_req(conn))
          @async.sleep(200)
          let body = "{\"ok\":true}"
          let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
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
      })
      // 只有环境变量 1ms：必超时，退出码 1
      let (code1, out1) = @process.collect_stdout(
        app,
        ["run", collection, "--json"],
        extra_env={ "MPOST_TIMEOUT_MS": "1", "MPOST_WORKSPACE": "" },
      )
      let text1 = out1.text() catch { _ => "" }
      if code1 != 1 {
        fail("expected exit code 1 (env timeout), got \{code1}: \{text1}")
      }
      if !text1.contains("timed out") {
        fail("env timeout reason missing: \{text1}")
      }
      // 同一环境 + CLI `--timeout 20000`：CLI 优先，请求通过，退出码 0
      let (code2, out2) = @process.collect_stdout(
        app,
        ["run", collection, "--json", "--timeout", "20000"],
        extra_env={ "MPOST_TIMEOUT_MS": "1", "MPOST_WORKSPACE": "" },
      )
      let text2 = out2.text() catch { _ => "" }
      if code2 != 0 {
        fail("expected CLI --timeout to beat env, got \{code2}: \{text2}")
      }
      if !text2.contains("\"passed\": 1") {
        fail("expected the request to pass with CLI timeout: \{text2}")
      }
    })
  })
}

///|
/// `workspace.json` 的 `settings.follow_redirects=false` + `verify_tls=false`
/// 会经由限制解析传给批量跑；这里用本地 302 服务钉住 follow_redirects=false
/// 生效（不回 302 就说明仍在跟随）。
async test "cli run: workspace settings follow_redirects=false 生效" {
  let app = build_runner_app()
  let root = @fs.tmpdir(prefix="mpostwsredir")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let redirect_server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer redirect_server.close()
  @fs.mkdir("\{root}/.mpost/requests", recursive=true, allow_exist=true)
  let ws_json : Json = {
    "name": Json::string("redir ws"),
    "variables": Json::array([]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-redir000000000001"),
      },
    ]),
    "settings": {
      "follow_redirects": Json::boolean(false),
      "verify_tls": Json::boolean(false),
    },
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws_json.stringify(indent=2))
  let request : Json = {
    "id": Json::string("req-redir000000000001"),
    "name": Json::string("redir"),
    "request": {
      "method": Json::string("GET"),
      "url": {
        "raw": Json::string(
          "http://127.0.0.1:" +
          redirect_server.addr.port().to_string() +
          "/start",
        ),
      },
    },
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-redir000000000001.json",
    request.stringify(indent=2),
  )
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        let (conn, _addr) = redirect_server.accept() catch { _ => return }
        ignore(read_req(conn))
        let head = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" +
          redirect_server.addr.port().to_string() +
          "/next\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        conn.write(@utf8.encode(head)) catch {
          _ => ()
        }
        conn.close()
      })
      let (code, out) = @process.collect_stdout(
        app,
        ["run", "--json"],
        cwd=root,
        extra_env={ "MPOST_WORKSPACE": "" },
      )
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("\"status\":302") && !text.contains("\"status\": 302") {
        fail("expected 302 (redirects not followed), got: \{text}")
      }
    })
  })
}

///|
/// 环境变量 `MPOST_FOLLOW_REDIRECTS=false` / `MPOST_VERIFY_TLS=false` 认布尔值；
/// 非法布尔值给明确报错退 2。
async test "cli run: MPOST_FOLLOW_REDIRECTS 非法值退 2" {
  let app = build_runner_app()
  let root = @fs.tmpdir(prefix="mpostenvbool")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @fs.mkdir("\{root}/.mpost", recursive=true, allow_exist=true)
  @fs.write_file(
    "\{root}/.mpost/workspace.json",
    "{\"name\":\"boolws\",\"variables\":[],\"sources\":[],\"tree\":[]}",
  )
  let err_path = "\{root}/run.stderr"
  let err_out = @process.redirect_to_file(err_path)
  let (code, _out) = @process.collect_stdout(
    app,
    ["run"],
    cwd=root,
    extra_env={ "MPOST_FOLLOW_REDIRECTS": "maybe", "MPOST_WORKSPACE": "" },
    stderr=err_out,
  )
  let text = @fs.read_file(err_path).text()
  if code != 2 {
    fail("expected exit code 2, got \{code}: \{text}")
  }
  if !text.contains("invalid MPOST_FOLLOW_REDIRECTS") {
    fail("env bool error missing: \{text}")
  }
}

///|
/// `--show-body`：text 报告打印响应体，JSON 报告带 `body` 字段。
async test "cli run: --show-body 输出响应体" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 4))
      let (code, out) = @process.collect_stdout(app, [
        "run", collection, "--show-body",
      ])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if !text.contains("body:") ||
        !text.contains("{\"token\":\"abc123\"}") ||
        !text.contains("{\"error\":\"boom\"}") {
        fail("response body missing from report: \{text}")
      }
      let (code2, out2) = @process.collect_stdout(app, [
        "run", collection, "--json", "--show-body",
      ])
      let text2 = out2.text() catch { _ => "" }
      if code2 != 1 {
        fail("expected exit code 1, got \{code2}: \{text2}")
      }
      guard @json.parse(text2[:]) is Object(root) else {
        fail("output is not a JSON object: \{text2}")
      }
      guard root.get("cases") is Some(Array(cases)) else {
        fail("missing cases: \{text2}")
      }
      guard cases[0] is Object(first) else {
        fail("case is not an object: \{text2}")
      }
      if first.get("body") != Some(@json.Json::string("{\"token\":\"abc123\"}")) {
        fail("body field missing in json report: \{text2}")
      }
    })
  })
}

///|
/// `--max-body` 截断响应体时，不带 `--show-body` 的报告也给出截断诊断。
async test "cli run: --max-body 截断时无 --show-body 也提示截断" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_runner_collection(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 4))
      let (code, out) = @process.collect_stdout(app, [
        "run", collection, "--max-body", "8",
      ])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if !text.contains(
          "json_path $.token: response body is not JSON (truncated at max_body_bytes)",
        ) {
        fail("truncation assertion diagnostic missing: \{text}")
      }
      if !text.contains("body (truncated at max_body_bytes)") {
        fail("truncation report hint missing: \{text}")
      }
      if text.contains("body:") {
        fail("body should not be printed without --show-body: \{text}")
      }
      let (code2, out2) = @process.collect_stdout(app, [
        "run", collection, "--json", "--max-body", "8",
      ])
      let text2 = out2.text() catch { _ => "" }
      if code2 != 1 {
        fail("expected exit code 1, got \{code2}: \{text2}")
      }
      guard @json.parse(text2[:]) is Object(root) else {
        fail("output is not a JSON object: \{text2}")
      }
      guard root.get("cases") is Some(Array(cases)) else {
        fail("missing cases: \{text2}")
      }
      guard cases[0] is Object(first) else {
        fail("case is not an object: \{text2}")
      }
      if first.get("body_truncated") != Some(@json.Json::boolean(true)) {
        fail("body_truncated missing in json report: \{text2}")
      }
      if first.get("body") is Some(_) {
        fail("body should not be in json report without --show-body: \{text2}")
      }
    })
  })
}

///|
/// Postman 多行 `pm.test` + `pm.response.text()` 断言能执行并判结果。
async test "cli run: pm.response.text() 断言生效" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let cwd = @env.current_dir().unwrap_or(".")
  let collection = "\{cwd}/_build/runner_text_assert_collection.json"
  let doc : Json = {
    "info": { "name": Json::string("text assert") },
    "item": [
      {
        "name": Json::string("login"),
        "event": [
          {
            "listen": Json::string("test"),
            "script": {
              "exec": Json::array([
                Json::string("pm.test(\"body\", function () {"),
                Json::string(
                  "  pm.expect(pm.response.text()).to.include(\"abc123\");",
                ),
                Json::string("});"),
              ]),
            },
          },
        ],
        "request": {
          "method": Json::string("GET"),
          "url": {
            "raw": Json::string(
              "http://127.0.0.1:" + server.addr.port().to_string() + "/login",
            ),
          },
        },
      },
    ],
  }
  @fs.write_file(collection, doc.stringify(indent=2) + "\n")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 1))
      let (code, out) = @process.collect_stdout(app, ["run", collection])
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("text assert — 1 passed, 0 failed, 0 errored") {
        fail("report summary missing: \{text}")
      }
    })
  })
}

///|
/// 认不出的 test 脚本行判失败，不再静默 PASS。
async test "cli run: 认不出的 test 脚本行判失败" {
  let app = build_runner_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let cwd = @env.current_dir().unwrap_or(".")
  let collection = "\{cwd}/_build/runner_unsupported_script_collection.json"
  let doc : Json = {
    "info": { "name": Json::string("unsupported script") },
    "item": [
      {
        "name": Json::string("login"),
        "event": [
          {
            "listen": Json::string("test"),
            "script": {
              "exec": Json::array([
                Json::string("pm.sendRequest('http://x', function () {});"),
              ]),
            },
          },
        ],
        "request": {
          "method": Json::string("GET"),
          "url": {
            "raw": Json::string(
              "http://127.0.0.1:" + server.addr.port().to_string() + "/login",
            ),
          },
        },
      },
    ],
  }
  @fs.write_file(collection, doc.stringify(indent=2) + "\n")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_runner(server, 1))
      let (code, out) = @process.collect_stdout(app, ["run", collection])
      let text = out.text() catch { _ => "" }
      if code != 1 {
        fail("expected exit code 1, got \{code}: \{text}")
      }
      if !text.contains("FAIL") || !text.contains("unsupported script line") {
        fail("unsupported script line should fail the case: \{text}")
      }
    })
  })
}
