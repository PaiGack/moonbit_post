///|
/// curl 导入的端到端验收（issue #64）：
///
/// - `mpost run demo.curl`：一个文件里的两条 curl 命令依次发出去
/// - `mpost run -`：从标准输入读 curl 命令
/// - 认不出的文本仍然报 `not a supported document`（文案里列出 curl）

///|
async fn build_curl_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    [
      "build", "cmd/mpost", "--target", "native", "--target-dir", "_build/curl_cli",
    ],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/mpost failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/curl_cli/native/debug/build/cmd/mpost/mpost.exe"
}

///|
/// 最小环回服务：`/one` 回 200，`/two` 回 200；各记一条请求。
async fn serve_curl(server : @socket.TcpServer, count : Int32) -> Unit {
  for _ in 0..<count {
    let (conn, _addr) = server.accept() catch { _ => return }
    let req = read_curl_req(conn)
    let body = if req.contains("POST /two") {
      "{\"route\":\"two\"}"
    } else {
      "{\"route\":\"one\"}"
    }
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
}

///|
async fn read_curl_req(conn : @socket.Tcp) -> String {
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
/// 一份含两条命令的 `.curl` 脚本（带注释与续行）。
fn curl_script(port : Int32) -> String {
  let base = "http://127.0.0.1:" + port.to_string()
  "# two requests in one script\n" +
  "curl -s '" +
  base +
  "/one?x=1' -H 'X-Trace: t1'\n" +
  "curl -X POST " +
  base +
  "/two \\\n  -H 'Content-Type: application/json' \\\n  -d '{\"a\":1}'\n"
}

///|
async test "cli run: curl 脚本文件里的多条命令依次发出去" {
  let app = build_curl_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/demo_curl_cli.curl"
  @fs.write_file(path, curl_script(server.addr.port()))
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_curl(server, 2))
      let (code, out) = @process.collect_stdout(app, ["run", path, "--json"])
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      guard @json.parse(text[:]) is Object(root) else {
        fail("output is not a JSON object: \{text}")
      }
      guard root.get("summary") is Some(Object(summary)) else {
        fail("missing summary: \{text}")
      }
      if summary.get("total") != Some(@json.Json::number(2.0)) {
        fail("expected 2 curl requests: \{text}")
      }
      if !text.contains("GET /one") || !text.contains("POST /two") {
        fail("request names missing: \{text}")
      }
    })
  })
}

///|
async test "cli run -: 从标准输入读 curl 命令" {
  let app = build_curl_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let script = curl_script(server.addr.port())
  @async.with_timeout(30000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => serve_curl(server, 2))
      let (stdin, writer) = @process.write_to_process() catch {
        _ => {
          fail("cannot create stdin pipe")
          return
        }
      }
      group.spawn_bg(no_wait=true, () => {
        writer.write(@utf8.encode(script)) catch {
          _ => ()
        }
        writer.close()
      })
      let (code, out) = @process.collect_stdout(
        app,
        ["run", "-", "--json"],
        stdin~,
      )
      let text = out.text() catch { _ => "" }
      if code != 0 {
        fail("expected exit code 0, got \{code}: \{text}")
      }
      if !text.contains("GET /one") || !text.contains("POST /two") {
        fail("stdin curl requests missing: \{text}")
      }
    })
  })
}

///|
async test "cli run: 认不出的文档仍报 unsupported 且文案提到 curl" {
  let app = build_curl_app()
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/not_a_doc_64.json"
  @fs.write_file(path, "{\"hello\": \"world\"}\n")
  @async.with_timeout(30000, () => {
    let (code, _out, err) = @process.collect_output(app, ["run", path])
    let text = err.text() catch { _ => "" }
    if code != 2 {
      fail("expected exit code 2, got \{code}: \{text}")
    }
    if !text.contains("not a supported document") || !text.contains("curl") {
      fail("unsupported message should mention curl: \{text}")
    }
  })
}
