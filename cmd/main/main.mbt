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
/// 发送器注入：把 `tui` 的 `SendRequest` 翻成一次 `@http_client.send`。
///
/// P1 的 `http_client` 合入后，这里不再自己拼 HTTP（之前那段临时的
/// socket / 解析代码已经删掉）：URL 解析、请求拼装、chunked / gzip、
/// 超时都归 `http_client`。
async fn send_request(request : @tui.SendRequest) -> @tui.SendOutcome {
  fn build() -> @http_client.HttpRequest raise @http_client.HttpError {
    let url = @http_client.HttpUrl::parse(request.url[:])
    let http_request = @http_client.HttpRequest::new(request.http_method, url)
    for (key, value) in request.headers {
      http_request.set_header(key, value)
    }
    match request.body {
      Some(body) => http_request.with_body(@utf8.encode(body))
      None => http_request
    }
  }
  async fn run() -> @tui.SendOutcome raise @http_client.HttpError {
    let http_request = build()
    let response = @http_client.send(http_request)
    let headers : Array[(String, String)] = []
    for header in response.headers {
      headers.push((header.name, header.value))
    }
    let total = match response.header("Content-Length") {
      Some(value) =>
        @string.parse_int(value.trim(), radix=10) catch {
          _ => response.body.length()
        }
      None => response.body.length()
    }
    {
      status: response.status,
      reason: response.reason,
      headers,
      body: response.body,
      body_total: Some(total),
      truncated: response.truncated,
      elapsed_ms: response.elapsed_ms.to_int(),
    }
  }
  run() catch {
    err =>
      {
        status: 0,
        reason: @http_client.error_text(err),
        headers: [],
        body: b"",
        body_total: None,
        truncated: false,
        elapsed_ms: 0,
      }
  }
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
