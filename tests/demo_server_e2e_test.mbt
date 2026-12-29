///|
/// `examples/demo_server.py` 与 `mpost run` 端到端验收：
/// 覆盖全部 HTTP 方法、全部 body 数据类型、重定向（含过多重定向报错）、压缩与分块响应。

///|
fn parse_demo_server_port(line : String) -> Int32? {
  // 格式：`demo server on http://127.0.0.1:<port>`
  let marker = "http://127.0.0.1:"
  match line.find(marker) {
    None => None
    Some(idx) => {
      let rest = line[idx + marker.length():].trim()
      let mut port = 0
      let mut digits = 0
      for c in rest {
        if c >= '0' && c <= '9' {
          port = port * 10 + (c.to_int() - '0'.to_int())
          digits += 1
        } else {
          break
        }
      }
      if digits > 0 {
        Some(port)
      } else {
        None
      }
    }
  }
}

///|
async fn read_server_port(reader : @process.ReadFromProcess) -> Int32 {
  let buf : FixedArray[Byte] = FixedArray::make(512, b'\x00')
  let acc = StringBuilder()
  for ;; {
    let n = reader.read(buf, offset=0, max_len=512)
    if n <= 0 {
      break
    }
    acc.write_string(@utf8.decode_lossy(buf.unsafe_reinterpret_as_bytes()[:n]))
    let s = acc.to_string()
    if s.contains("\n") {
      match parse_demo_server_port(s) {
        Some(p) => return p
        None => fail("unexpected demo_server stdout: \{s}")
      }
    }
  }
  fail("demo_server exited before printing port")
}

///|
async test "e2e demo_server: 全 HTTP 方法、全数据类型与边界路由全过" {
  let app = build_runner_app()
  let cwd = @env.current_dir().unwrap_or(".")
  let fixture = @fs.read_file("\{cwd}/runner/fixtures/echo_all_collection.json").text()
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      let (reader, writer) = @process.read_from_process()
      let proc = @process.spawn(
        group,
        "python3",
        ["examples/demo_server.py", "0"],
        stdout=writer,
        cwd~,
        no_wait=true,
      )
      defer {
        reader.close()
        proc.cancel()
      }
      let port = read_server_port(reader)
      let col_path = "\{cwd}/_build/echo_all_e2e.json"
      let updated = fixture.replace_all(
        old="http://127.0.0.1:8080",
        new="http://127.0.0.1:" + port.to_string(),
      )
      @fs.write_file(col_path, updated)
      let (code, out) = @process.collect_stdout(app, ["run", col_path], cwd~)
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}:\n\{text}")
      }
      if !text.contains("0 failed, 0 errored") {
        fail("expected all cases to pass:\n\{text}")
      }
    })
  })
}

///|
async test "e2e demo_server: 重定向过多报错" {
  let app = build_runner_app()
  let cwd = @env.current_dir().unwrap_or(".")
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      let (reader, writer) = @process.read_from_process()
      let proc = @process.spawn(
        group,
        "python3",
        ["examples/demo_server.py", "0"],
        stdout=writer,
        cwd~,
        no_wait=true,
      )
      defer {
        reader.close()
        proc.cancel()
      }
      let port = read_server_port(reader)
      let col_path = "\{cwd}/_build/redirect_loop_e2e.json"
      @fs.write_file(
        col_path,
        "{\n" +
        "  \"info\": { \"name\": \"redirect loop\" },\n" +
        "  \"item\": [\n" +
        "    { \"name\": \"loop\",\n" +
        "      \"event\": [{ \"listen\": \"test\", \"script\": { \"exec\": [\"status == 200\"] } }],\n" +
        "      \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:" +
        port.to_string() +
        "/redirect-loop\" } } }\n" +
        "  ]\n" +
        "}\n",
      )
      let (code, out) = @process.collect_stdout(app, ["run", col_path], cwd~)
      let text = out.text() catch { _ => "" }
      if code == 0 {
        fail("expected non-zero exit code for redirect loop:\n\{text}")
      }
      if !text.contains("too many redirects") {
        fail("expected 'too many redirects' error, got:\n\{text}")
      }
    })
  })
}

///|
async test "e2e demo_server: 工作区导入 + active_env 覆盖 baseUrl 批量跑通" {
  let app = build_runner_app()
  let cwd = @env.current_dir().unwrap_or(".")
  let fixture = @fs.read_file("\{cwd}/runner/fixtures/echo_all_collection.json").text()
  let root = @fs.tmpdir(prefix="mpostwse2e")
  defer @async.protect_from_cancel(() => {
    @fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      let (reader, writer) = @process.read_from_process()
      let proc = @process.spawn(
        group,
        "python3",
        ["examples/demo_server.py", "0"],
        stdout=writer,
        cwd~,
        no_wait=true,
      )
      defer {
        reader.close()
        proc.cancel()
      }
      let port = read_server_port(reader)
      @fs.mkdir("\{root}/.mpost/requests", recursive=true, allow_exist=true)
      @fs.mkdir("\{root}/.mpost/imports", recursive=true, allow_exist=true)
      @fs.mkdir("\{root}/.mpost/env", recursive=true, allow_exist=true)
      @fs.mkdir("\{root}/runner/fixtures", recursive=true, allow_exist=true)
      let readme = @fs.read_file("\{cwd}/runner/fixtures/README.md").text()
      @fs.write_file("\{root}/runner/fixtures/README.md", readme)
      // echo_all_collection.json 自带的 baseUrl 是 8080；由 active_env 覆盖成真实端口
      @fs.write_file("\{root}/echo_all.json", fixture)
      let ws : Json = {
        "version": Json::number(1),
        "name": Json::string("demo_ws"),
        "active_env": Json::string("dev"),
        "variables": Json::array([]),
        "sources": Json::array([
          {
            "source": Json::string("echo_all.json"),
            "hash": Json::string("stale"),
            "imported_at": Json::number(1),
            "ids": Json::array([]),
          },
        ]),
      }
      @fs.write_file(
        "\{root}/.mpost/workspace.json",
        ws.stringify(indent=2) + "\n",
      )
      let dev_env : Json = {
        "name": Json::string("dev"),
        "values": Json::array([
          {
            "key": Json::string("baseUrl"),
            "value": Json::string("http://127.0.0.1:" + port.to_string()),
          },
        ]),
      }
      @fs.write_file(
        "\{root}/.mpost/env/dev.json",
        dev_env.stringify(indent=2) + "\n",
      )
      let (code, out) = @process.collect_stdout(app, ["run"], cwd=root, extra_env={
        "MPOST_WORKSPACE": "",
      })
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}:\n\{text}")
      }
      if !text.contains("0 failed, 0 errored") {
        fail("expected all workspace cases to pass:\n\{text}")
      }
    })
  })
}

///|
async test "e2e demo_server: SSE 流式接收事件" {
  let cwd = @env.current_dir().unwrap_or(".")
  @async.with_timeout(15000, () => {
    @async.with_task_group(group => {
      let (reader, writer) = @process.read_from_process()
      let proc = @process.spawn(
        group,
        "python3",
        ["examples/demo_server.py", "0"],
        stdout=writer,
        cwd~,
        no_wait=true,
      )
      defer {
        reader.close()
        proc.cancel()
      }
      let port = read_server_port(reader)
      let url = @http_client.HttpUrl::parse(
        "http://127.0.0.1:" + port.to_string() + "/sse?count=3",
      )
      let req = @http_client.HttpRequest::new("GET", url)
      match @http_client.open_stream(req) {
        @http_client.StreamOpen::Sse(stream) => {
          defer stream.close()
          assert_eq(stream.status(), 200)
          assert_eq(stream.header("Content-Type"), Some("text/event-stream"))
          for i in 1..<=3 {
            match stream.next_event() {
              Some(ev) => {
                assert_eq(ev.id, Some(i.to_string()))
                assert_eq(ev.event_name(), "message")
                assert_eq(ev.data, "event-" + i.to_string())
              }
              None => fail("expected sse event #\{i}")
            }
          }
          assert_true(stream.next_event() is None)
        }
        @http_client.StreamOpen::Full(_) => fail("expected sse stream")
      }
    })
  })
}

///|
async test "e2e demo_server: WebSocket 握手与文本/二进制收发" {
  let cwd = @env.current_dir().unwrap_or(".")
  @async.with_timeout(15000, () => {
    @async.with_task_group(group => {
      let (reader, writer) = @process.read_from_process()
      let proc = @process.spawn(
        group,
        "python3",
        ["examples/demo_server.py", "0"],
        stdout=writer,
        cwd~,
        no_wait=true,
      )
      defer {
        reader.close()
        proc.cancel()
      }
      let port = read_server_port(reader)
      let url = @http_client.HttpUrl::parse(
        "ws://127.0.0.1:" + port.to_string() + "/ws",
      )
      let req = @http_client.HttpRequest::new("GET", url)
      let conn = @http_client.ws_connect(req)
      defer conn.close()
      conn.send_text("hello")
      match conn.recv() {
        @http_client.WsMessage::Text(text) => assert_eq(text, "echo:hello")
        _ => fail("expected text echo")
      }
      let payload : Bytes = b"\x00\x01\xfe\xff"
      conn.send_binary(payload)
      match conn.recv() {
        @http_client.WsMessage::Binary(data) => assert_eq(data, payload)
        _ => fail("expected binary echo")
      }
    })
  })
}
