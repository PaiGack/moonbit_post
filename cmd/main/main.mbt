///|
/// `moonpostman-tui <collection.json>`：读一份 Postman Collection v2.1，
/// 在全屏 TUI 里挑一条请求、按 Enter 发出去、看响应。
///
/// 另有批量跑子命令：`moonpostman-tui run <collection.json> [--json]`，
/// 跑完打印报告，断言失败退 1（见 `cli.mbt`）。
///
/// 三条出口：
///
/// 1. 参数不对 / 文件读不了 / JSON 解析失败 → stderr 一句话，退 2
/// 2. 拿不到 `/dev/tty`（CI、重定向、容器无终端）→ **不切屏**，只打一行错误提示，退 2
/// 3. 正常 → 进 alternate screen，退出后终端干净

///|
let exit_ok : Int32 = 0

///|
let exit_config_error : Int32 = 2

///|
async fn main {
  let args = @env.args()
  // 子命令：`run <collection.json> [--json] [--timeout ms]`
  match args {
    [_, "run", .. rest] => {
      let code = run_batch(rest[:])
      exit_process(code)
      return
    }
    _ => ()
  }
  let path = match args {
    [_, path] => path
    _ => {
      eprintln("usage: moonpostman-tui <collection.json>")
      eprintln(
        "       moonpostman-tui run <collection.json> [--json] [--timeout ms]",
      )
      exit_process(exit_config_error)
      return
    }
  }
  let text = @async_fs.read_file(path).text() catch {
    err => {
      eprintln("cannot read " + path + ": " + err.to_string())
      exit_process(exit_config_error)
      return
    }
  }
  let collection = @collection.parse_collection_json(text[:]) catch {
    err => {
      eprintln("cannot parse " + path + ": " + parse_error_text(err))
      exit_process(exit_config_error)
      return
    }
  }
  // 进 alt screen 之前先探 /dev/tty：拿不到就退化成一行错误提示、不切屏
  match @tui.probe_terminal() {
    Some(reason) => {
      eprintln(reason)
      exit_process(exit_config_error)
      return
    }
    None => ()
  }
  let tty = @tty.Tty::open() catch {
    err => {
      eprintln("cannot open /dev/tty: " + err.to_string())
      exit_process(exit_config_error)
      return
    }
  }
  let state = @tui.AppState::new(collection, start=@tui.StartConfig::new())
  // `with_raw_mode` 保证退出时把终端状态还原；alternate screen 的还原由
  // `run_app` 的 defer 管。
  tty.with_raw_mode(() => @tui.run_app(tty, state, send_request)) catch {
    err => {
      tty.close()
      eprintln("cannot run the interactive browser: " + err.to_string())
      exit_process(exit_config_error)
      return
    }
  }
  tty.close()
  exit_process(exit_ok)
}

///|
/// 发送器注入：把 `tui` 的 `SendRequest` 翻成一次真实 HTTP/1.1 请求。
///
/// 这是**临时桥接**：`http_client` 包（P1）合入后，这里换成 `@http_client.send`。
/// 只做最小可用的一档——明文 / TLS、`Content-Length` 请求体、读到 EOF 为止；
/// chunked / gzip 解压是 P1 的活，等它进来替掉这段。
async fn send_request(request : @tui.SendRequest) -> @tui.SendOutcome {
  let started = @async.now()
  match parse_url(request.url) {
    None =>
      {
        status: 0,
        reason: "invalid url",
        headers: [],
        body: "",
        elapsed_ms: 0,
      }
    Some(url) =>
      fetch(url, request, started) catch {
        err =>
          {
            status: 0,
            reason: err.to_string(),
            headers: [],
            body: "",
            elapsed_ms: elapsed_since(started),
          }
      }
  }
}

///|
/// 最小 HTTP 客户端：连上去、发请求、读完响应。
async fn fetch(
  url : ParsedUrl,
  request : @tui.SendRequest,
  started : Int64,
) -> @tui.SendOutcome {
  let tcp = @socket.Tcp::connect_to_host(url.host, port=url.port) catch {
    err => raise Failure::Failure("connect failed: " + err.to_string())
  }
  defer tcp.close()
  let head = request_head(url, request)
  let data = if url.tls {
    let tls = @tls.Tls::client(
      tcp,
      host=url.host,
      trust=@tls.TrustedRoot::SystemRoot,
    ) catch {
      err => raise Failure::Failure("tls handshake failed: " + err.to_string())
    }
    defer tls.close()
    tls.write(head) catch {
      err => raise Failure::Failure("write failed: " + err.to_string())
    }
    read_tls_all(tls)
  } else {
    tcp.write(head) catch {
      err => raise Failure::Failure("write failed: " + err.to_string())
    }
    read_tcp_all(tcp)
  }
  let outcome = parse_response(data)
  { ..outcome, elapsed_ms: elapsed_since(started), }
}

///|
fn request_head(url : ParsedUrl, request : @tui.SendRequest) -> String {
  let target = if url.target == "" { "/" } else { url.target }
  let buf = StringBuilder()
  buf.write_string(request.http_method + " " + target + " HTTP/1.1\r\n")
  buf.write_string("Host: " + url.host_header + "\r\n")
  buf.write_string("Connection: close\r\n")
  for header in request.headers {
    let key = header.0
    let value = header.1
    let lower = key.to_lower()
    if lower == "content-length" || lower == "host" || lower == "connection" {
      continue
    }
    buf.write_string(key + ": " + value + "\r\n")
  }
  match request.body {
    Some(body) =>
      buf.write_string("Content-Length: " + body.length().to_string() + "\r\n")
    None => ()
  }
  buf.write_string("\r\n")
  match request.body {
    Some(body) => buf.write_string(body)
    None => ()
  }
  buf.to_string()
}

///|
/// 读到对端关闭，拼成一坨字节（明文连接）。
async fn read_tcp_all(tcp : @socket.Tcp) -> Bytes {
  let data = tcp.read_all() catch {
    err => raise Failure::Failure("read failed: " + err.to_string())
  }
  data.binary()
}

///|
/// 读到对端关闭，拼成一坨字节（TLS 连接）。
async fn read_tls_all(tls : @tls.Tls) -> Bytes {
  let data = tls.read_all() catch {
    err => raise Failure::Failure("read failed: " + err.to_string())
  }
  data.binary()
}

///|
/// 解析 `HTTP/1.1 200 OK\r\n...` 那一坨字节。
fn parse_response(data : Bytes) -> @tui.SendOutcome raise {
  let text = @utf8.decode_lossy(data)
  let head_end = match text.find("\r\n\r\n") {
    Some(index) => index
    None => raise Failure::Failure("malformed response: no header terminator")
  }
  let head = text[:head_end].to_owned()
  let lines : Array[String] = head
    .split("\r\n")
    .map(fn(s) { s.to_owned() })
    .collect()
  let status_line = if lines.is_empty() { "" } else { lines[0] }
  let (status, reason) = parse_status_line(status_line)
  let headers : Array[(String, String)] = []
  for index, line in lines {
    if index == 0 {
      continue
    }
    match line.find(":") {
      Some(colon) =>
        headers.push(
          (line[:colon].to_owned(), line[colon + 1:].trim().to_owned()),
        )
      None => ()
    }
  }
  let body = text[head_end + 4:].to_owned()
  { status, reason, headers, body, elapsed_ms: 0, }
}

///|
fn parse_status_line(line : StringView) -> (Int32, String) {
  let parts = line.split(" ").collect()
  if parts.length() < 2 {
    return (0, "invalid response")
  }
  let status = @string.parse_int(parts[1], radix=10) catch { _ => 0 }
  let reason = if parts.length() >= 3 { parts[2:].join(" ") } else { "" }
  (status, reason)
}

///|
fn elapsed_since(started : Int64) -> Int32 {
  let elapsed = @async.now() - started
  elapsed.to_int()
}

///|
/// URL 的拆分结果（只拆 `cmd/main` 发送器要的几项）。
priv struct ParsedUrl {
  tls : Bool
  host : String
  port : Int32
  target : String
  host_header : String
}

///|
fn parse_url(raw : String) -> ParsedUrl? {
  let (tls, rest) = if raw.has_prefix("https://") {
    (true, raw[8:].to_owned())
  } else if raw.has_prefix("http://") {
    (false, raw[7:].to_owned())
  } else {
    return None
  }
  let (authority, target) = match rest.find("/") {
    Some(index) => (rest[:index].to_owned(), rest[index:].to_owned())
    None => (rest, "/")
  }
  if authority == "" {
    return None
  }
  let default_port = if tls { 443 } else { 80 }
  let (host, port) = match authority.find(":") {
    Some(index) =>
      (
        authority[:index].to_owned(),
        @string.parse_int(authority[index + 1:], radix=10) catch {
          _ => default_port
        },
      )
    None => (authority, default_port)
  }
  let host_header = if port == default_port {
    host
  } else {
    host + ":" + port.to_string()
  }
  Some({ tls, host, port, target, host_header, })
}

///|
fn parse_error_text(err : @collection.ParseError) -> String {
  match err {
    InvalidJson(message) => "invalid JSON: " + message
    NotCollection(message) => "not a postman collection: " + message
  }
}

///|
fn exit_process(code : Int32) -> Unit {
  @env.exit(code)
}
