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
