///|
/// `mpost`（无参）：进工作区那棵请求树；
/// `mpost <collection.json>`：只读打开一份文件（Postman v2.1 / OpenAPI，JSON 或 YAML），
/// 不碰工作区（要存进工作区就在 TUI 里按 `o` 导入）。两者都落到全屏 TUI 里
/// 挑一条请求、按 Enter 发出去。
///
/// 另有批量跑子命令：`mpost run [file] [--json]`，跑完打印报告，断言失败退 1
/// （无参跑当前工作区，见 `cli.mbt`）。
///
/// 三条出口：
///
/// 1. 参数不对 / 文件读不了 / JSON 解析失败 / 工作区打不开 → stderr 一句话，退 2
/// 2. 拿不到 `/dev/tty`（CI、重定向、容器无终端）→ **不切屏**，只打一行错误提示，退 2
/// 3. 正常 → 进 alternate screen，退出后终端干净

///|
let exit_ok : Int32 = 0

///|
let exit_config_error : Int32 = 2

///|
fn usage() -> Unit {
  eprintln("usage: mpost [--accessible] [file]")
  eprintln("       mpost --version")
  eprintln(
    "       mpost run [file] [--json] [--show-body] [--timeout ms] [--connect-timeout ms] [--max-body bytes] [--no-verify-tls] [--no-redirect]",
  )
  eprintln(
    "                 [--cookie-jar file] [--cookie name=value|file]... [--no-cookies] [--workspace-cookies]",
  )
  eprintln(
    "       (pass `-` as the file to read a document / curl command from stdin)",
  )
  eprintln(
    "       mpost recover --from-backup | --salvage | --reset | --cleanup-history",
  )
}

///|
fn is_env_truthy(name : String) -> Bool {
  match @env.get_env_var(name) {
    Some(v) => {
      let s = v.trim().to_lower()
      s != "" && s != "0" && s != "false" && s != "off" && s != "no"
    }
    None => false
  }
}

///|
async fn is_fresh_empty_workspace(
  root : String,
  ws : @workspace.Workspace,
  collection : @collection.Collection,
) -> Bool {
  if !collection.request_items().is_empty() {
    return false
  }
  let envs = @workspace.list_env_names(root)
  if !envs.is_empty() {
    return false
  }
  ws.name == "" &&
  ws.active_env is None &&
  ws.variables.is_empty() &&
  ws.sources.is_empty() &&
  ws.settings.timeout_ms is None &&
  ws.settings.connect_timeout_ms is None &&
  ws.settings.max_body_bytes is None &&
  ws.settings.verify_tls is None &&
  ws.settings.follow_redirects is None &&
  ws.settings.extra.is_empty()
}

///|
async fn main {
  let args = @env.args()
  // 子命令：`run [file] [--json] [--timeout ms]`
  match args {
    [_, "run", .. rest] => {
      let code = run_batch(rest[:])
      exit_process(code)
      return
    }
    [_, "recover", .. rest] => {
      let code = run_recover(rest[:])
      exit_process(code)
      return
    }
    _ => ()
  }
  let mut accessible = is_env_truthy("MPOST_ACCESSIBLE")
  let no_color = match @env.get_env_var("NO_COLOR") {
    Some(v) => v != ""
    None => false
  }
  let positional : Array[String] = []
  for i = 1; i < args.length(); i = i + 1 {
    let arg = args[i]
    if arg == "--version" || arg == "-V" {
      println("mpost v" + @tui.app_version)
      exit_process(exit_ok)
      return
    } else if arg == "--accessible" {
      accessible = true
    } else if arg.has_prefix("-") && arg != "-" {
      usage()
      exit_process(exit_config_error)
      return
    } else {
      positional.push(arg)
    }
  }
  let (
    collection,
    workspace_root,
    workspace_paths,
    show_welcome,
    read_only,
    active_env,
  ) = match positional {
    // 无参：进工作区（没有 `.mpost/` 就在当前目录建一个）
    [] => {
      let root = match resolve_workspace_root() {
        Ok(root) => root
        Err(message) => {
          eprintln(message)
          exit_process(exit_config_error)
          return
        }
      }
      let cwd = @env.current_dir()
      let home = home_directory()
      try open_workspace_at(root) catch {
        err => {
          eprintln(@workspace.error_text(err))
          exit_process(exit_config_error)
          return
        }
      } noraise {
        (ws, collection) => {
          let fresh_empty = is_fresh_empty_workspace(root, ws, collection)
          (
            collection,
            Some(root),
            @tui.WorkspacePaths::new(
              config=Some(@workspace.mpost_dir(root)),
              env=match ws.active_env {
                Some(name) => Some(@workspace.env_file_path(root, name))
                None => None
              },
              cwd~,
              home~,
            ),
            fresh_empty,
            false,
            ws.active_env,
          )
        }
      }
    }
    // 一次性入口：只读打开这份文件，不写工作区。
    // `-` 表示从标准输入读（`pbpaste | mpost -`）。
    [path] => {
      let text = if path == "-" {
        match stdin_text() {
          Ok(t) => t
          Err(msg) => {
            eprintln(msg)
            exit_process(exit_config_error)
            return
          }
        }
      } else {
        match read_import_file(path) {
          Ok(t) => t
          Err(msg) => {
            eprintln(msg)
            exit_process(exit_config_error)
            return
          }
        }
      }
      let label = if path == "-" { "<stdin>" } else { path }
      let collection = import_text_async(text[:]) catch {
        err => {
          eprintln("cannot parse " + label + ": " + import_error_text(err))
          exit_process(exit_config_error)
          return
        }
      }
      (collection, None, @tui.WorkspacePaths::empty(), false, true, None)
    }
    _ => {
      usage()
      exit_process(exit_config_error)
      return
    }
  }
  try
    launch_tui(
      collection,
      workspace_root,
      workspace_paths,
      show_welcome~,
      read_only~,
      accessible~,
      no_color~,
      active_env~,
    )
  catch {
    err => {
      eprintln("cannot run the interactive browser: " + err.to_string())
      exit_process(exit_config_error)
      return
    }
  } noraise {
    code => exit_process(code)
  }
}

///|
/// 用户主目录：优先 `USERPROFILE`（Windows 原生态），再 `HOME`，最后
/// `HOMEDRIVE` + `HOMEPATH`。拿不到返回 `None`（命令带退回绝对路径）。
fn home_directory() -> String? {
  for key in ["USERPROFILE", "HOME"] {
    match @env.get_env_var(key) {
      Some(value) if value.trim() != "" => return Some(value)
      _ => ()
    }
  }
  match (@env.get_env_var("HOMEDRIVE"), @env.get_env_var("HOMEPATH")) {
    (Some(drive), Some(rest)) if drive.trim() != "" && rest.trim() != "" =>
      Some(@path.Path::normalize(Path(drive + rest)).to_string())
    _ => None
  }
}

///|
/// 读标准输入到 EOF（`mpost -` / `mpost run -` 用）：整段文本交给 `import_text`。
/// 与文件入口同口径限 32MB，防止无限 stdin 把内存吃光。
async fn stdin_text() -> Result[String, String] noraise {
  let limit = max_import_file_bytes
  let buf = @buffer.Buffer()
  let mut total : Int64 = 0L
  for ;; {
    let next : Result[Bytes?, String] = try
      @stdio.stdin.read_some(max_len=65536)
    catch {
      err => Err(err.to_string())
    } noraise {
      data => Ok(data)
    }
    match next {
      Err(message) => return Err("cannot read stdin: " + message)
      Ok(None) => break
      Ok(Some(bytes)) => {
        if bytes.is_empty() {
          break
        }
        total = total + bytes.length().to_int64()
        if total > limit {
          return Err(
            "stdin input too large (limit " + limit.to_string() + " bytes)",
          )
        }
        buf.write_bytesview(bytes)
      }
    }
  }
  Ok(@utf8.decode_lossy(buf.to_bytes()))
}

///|
/// 进全屏 TUI，返回退出码。拿不到 `/dev/tty` 时不切屏，只打一行提示。
///
/// `workspace_root` 有值就把工作区后端挂上：TUI 里的 `a` / `d` / `i` / `v` 与
/// `e`+`Ctrl+S` 都真落盘（`a` / `d` 只有有工作区的会话才成立）；没值（一次性
/// 入口连工作区都定位不到）就退化成纯内存，行为与之前一致。
async fn launch_tui(
  collection : @collection.Collection,
  workspace_root : String?,
  workspace_paths : @tui.WorkspacePaths,
  show_welcome~ : Bool = false,
  read_only~ : Bool = false,
  accessible~ : Bool = false,
  no_color~ : Bool = false,
  active_env~ : String? = None,
) -> Int32 {
  // 进 alt screen 之前先探 /dev/tty：拿不到就退化成一行错误提示、不切屏
  match @tui.probe_terminal() {
    Some(reason) => {
      eprintln(reason)
      return exit_config_error
    }
    None => ()
  }
  let tty = @tty.Tty::open() catch {
    err => {
      eprintln("cannot open /dev/tty: " + err.to_string())
      return exit_config_error
    }
  }
  // 从打开 tty 起所有退出路径（参数/限制错误、run_app 异常、正常退出）都只关一次
  defer tty.close()
  let backend : @tui.Backend? = match workspace_root {
    Some(root) => Some(workspace_backend(root))
    None => None
  }
  // 请求限制与 `run` 同一套优先级：环境变量 > workspace.json 的 settings > 默认
  // （TUI 没有 CLI flag，所以少最前面那一层）。
  let (limits, workspace_limits, env_settings) = match
    tui_limits(workspace_root) {
    Ok(bundle) => bundle
    Err(message) => {
      eprintln(message)
      return exit_config_error
    }
  }
  // 工作区会话共享同一个 Cookie Jar：启动加载 `.mpost/cookies.json`，
  // TUI 管理器与发送器操作同一实例，退出时在 protect_from_cancel 内写回。
  let (cookie_jar, cookie_warnings) = match workspace_root {
    Some(root) => @workspace.load_cookie_jar(root)
    None => (@cookie.CookieJar::new(), [])
  }
  ignore(cookie_jar.prune_expired(@async.now()))
  // 退出（含正常退出、异常与 SIGTERM/SIGINT/SIGHUP 取消）把共享 jar 写回工作区；
  // 一次性入口 workspace_root=None 不落盘。
  // 注：moonbitlang/async 默认已将 SIGINT/SIGTERM/SIGHUP/SIGBREAK 注册为全局取消信号；
  // 放到 defer + protect_from_cancel 中才能在外部信号取消时同样落盘。
  defer @async.protect_from_cancel(() => {
    match workspace_root {
      Some(root) => {
        let saved : Result[Unit, String] = try {
          @workspace.save_cookie_jar(root, cookie_jar)
          Ok(())
        } catch {
          err => Err(@workspace.error_text(err))
        } noraise {
          value => value
        }
        match saved {
          Ok(_) => ()
          Err(message) => eprintln("cannot save cookies: " + message)
        }
      }
      None => ()
    }
  })
  // 浮层里改的字段也走同一个 `limits` 参数（每次发送现取），保存后当次会话内生效。
  let state = @tui.AppState::new(
    collection,
    start={
      ..@tui.StartConfig::new(),
      show_welcome,
      read_only,
      accessible,
      no_color,
      active_env,
    },
    backend~,
    workspace_paths~,
    cookie_jar=Some(cookie_jar),
    limits={
      timeout_ms: limits.timeout_ms,
      connect_timeout_ms: limits.connect_timeout_ms,
      max_body_bytes: limits.max_body_bytes,
      verify_tls: limits.verify_tls,
      follow_redirects: limits.follow_redirects,
    },
    workspace_limits={
      timeout_ms: workspace_limits.timeout_ms,
      connect_timeout_ms: workspace_limits.connect_timeout_ms,
      max_body_bytes: workspace_limits.max_body_bytes,
      verify_tls: workspace_limits.verify_tls,
      follow_redirects: workspace_limits.follow_redirects,
    },
    env_settings~,
  )
  // `with_raw_mode` 保证退出时把终端状态还原；alternate screen 的还原由
  // `run_app` 的 defer 管。
  match cookie_warnings {
    [first, ..] => state.set_status("cookies: " + first, error=true)
    [] => ()
  }
  let sender : @tui.Sender = async fn(request, current, on_update, outbox) {
    send_request(
      request,
      limits={
        timeout_ms: current.timeout_ms,
        connect_timeout_ms: current.connect_timeout_ms,
        max_body_bytes: current.max_body_bytes,
        verify_tls: current.verify_tls,
        follow_redirects: current.follow_redirects,
      },
      cookie_jar~,
      on_update,
      outbox,
    )
  }
  let code : Int32 = try {
    tty.with_raw_mode(() => @tui.run_app(tty, state, sender))
    exit_ok
  } catch {
    err => {
      eprintln("cannot run the interactive browser: " + err.to_string())
      exit_config_error
    }
  }
  code
}

///|
/// 发送器注入：把 `tui` 的 `SendRequest` 翻成一次 `@http_client.open_stream`。
///
/// URL 解析、请求拼装、chunked / gzip、超时都归 `http_client`。响应是
/// `text/event-stream` 时逐条事件回传（`Opened` → 若干 `Event`），否则把读干的
/// 响应整条回传（`Completed`）。
async fn send_request(
  request : @tui.SendRequest,
  limits~ : RequestLimits,
  cookie_jar~ : @cookie.CookieJar,
  on_update : (@tui.StreamUpdate) -> Unit,
  outbox : @tui.WsOutbox,
) -> @tui.StreamEnd {
  // 单请求设置（req 页配置）盖在 workspace / 环境限制之上，只影响这一次发送。
  let limits = limits.with_request_settings(request.request_settings)
  async fn build() -> @http_client.HttpRequest raise @http_client.HttpError {
    let url = @http_client.HttpUrl::parse(request.url[:])
    let http_request = @http_client.HttpRequest::new(request.http_method, url)
    for (key, value) in request.headers {
      http_request.set_header(key, value)
    }
    for name in request.disabled_builtins {
      http_request.suppress_header(name)
    }
    match request.body_config.to_collection_body() {
      Some(body) => http_request.with_collection_body_async(body)
      None =>
        match request.body {
          Some(body) => http_request.with_body(@utf8.encode(body))
          None => http_request
        }
    }
  }
  let options = @http_client.RequestOptions::default()
    .with_timeout(limits.timeout_ms)
    .with_connect_timeout(limits.connect_timeout_ms)
    .with_max_body_bytes(limits.max_body_bytes)
    .with_verify_tls(limits.verify_tls)
    .with_follow_redirects(limits.follow_redirects)
    .with_cookie_jar(Some(cookie_jar))
  // `ws://` / `wss://` 走 WebSocket 通道（握手成功后收发消息）
  let is_ws = {
    let lower = request.url.trim().to_lower()
    lower.has_prefix("ws://") || lower.has_prefix("wss://")
  }
  if is_ws {
    return send_ws_request(request, limits~, on_update, outbox)
  }
  let opened : Result[@http_client.StreamOpen, @http_client.HttpError] = Ok(
    @http_client.open_stream(build(), options~),
  ) catch {
    err => Err(err)
  }
  let open = match opened {
    Ok(open) => open
    // 连不上 / 头解析失败：交给 `StreamEnd::Failed`，TUI 那边把响应区标成 failed
    Err(err) => return Failed(@http_client.error_text(err))
  }
  match open {
    Full(response) => {
      let stored = response.cookies_stored
      on_update(Completed(outcome_of_response(response)))
      if stored > 0 {
        on_update(CookiesStored(stored))
      }
      Closed
    }
    Sse(stream) => {
      defer stream.close()
      let headers : Array[(String, String)] = []
      for header in stream.headers() {
        headers.push((header.name, header.value))
      }
      let timeline = timeline_of(stream.timeline())
      on_update(Opened(stream.status(), stream.reason(), headers, timeline))
      let stored = stream.cookies_stored()
      if stored > 0 {
        on_update(CookiesStored(stored))
      }
      let started = @async.now()
      for ;; {
        let next : Result[@http_client.SseEvent?, @http_client.HttpError] = Ok(
          stream.next_event(),
        ) catch {
          err => Err(err)
        }
        match next {
          Ok(Some(event)) =>
            on_update(
              Event({
                event: event.event_name(),
                data: event.data,
                id: event.id,
                retry: event.retry,
                at_ms: (@async.now() - started).to_int(),
              }),
            )
          Ok(None) => return Closed
          Err(err) => return Failed(@http_client.error_text(err))
        }
      }
      Closed
    }
  }
}

///|
/// WebSocket 发送器分支：`ws://` / `wss://` 走这条。
///
/// 握手成功后回传 `WsOpened`，然后两个方向并行：
/// - 主 task 循环 `recv()`，收到的每一帧回传 `WsFrame`
/// - 背景 task 循环从 `outbox` 取主循环塞进来的文本发出去，也回传 `WsFrame`
///
/// `recv()` 返回 `Closed` / 报错 / 任务被取消时整个 task group 收摊
/// （背景发送 task 一起被取消）。
async fn send_ws_request(
  request : @tui.SendRequest,
  limits~ : RequestLimits,
  on_update : (@tui.StreamUpdate) -> Unit,
  outbox : @tui.WsOutbox,
) -> @tui.StreamEnd {
  let limits = limits.with_request_settings(request.request_settings)
  let options = @http_client.RequestOptions::default()
    .with_timeout(limits.timeout_ms)
    .with_connect_timeout(limits.connect_timeout_ms)
    .with_max_body_bytes(limits.max_body_bytes)
    .with_verify_tls(limits.verify_tls)
    .with_follow_redirects(limits.follow_redirects)
  fn build_ws() -> @http_client.HttpRequest raise @http_client.HttpError {
    let url = @http_client.HttpUrl::parse(request.url[:])
    let http_request = @http_client.HttpRequest::new("GET", url)
    for (key, value) in request.headers {
      http_request.set_header(key, value)
    }
    for name in request.disabled_builtins {
      http_request.suppress_header(name)
    }
    http_request
  }
  let conn : @http_client.WsConn = try
    @http_client.ws_connect(build_ws(), options~)
  catch {
    err => return Failed(@http_client.error_text(err))
  } noraise {
    conn => conn
  }
  defer conn.close()
  on_update(
    WsOpened(101, "Switching Protocols", [], timeline_of(conn.timeline())),
  )
  let started = @async.now()
  let mut end : @tui.StreamEnd = Closed
  @async.with_task_group() <| group => {
    // 发送方向：主循环 `Enter` 塞进 outbox 的文本，在这里发出去
    group.spawn_bg(no_wait=true) <| async fn() {
      for ;; {
        let text = outbox.take()
        let size = @utf8.encode(text).length()
        let outcome : Result[Unit, @http_client.HttpError] = Ok(
          conn.send_text(text),
        ) catch {
          err => Err(err)
        }
        match outcome {
          Ok(_) =>
            on_update(
              WsFrame({
                kind: OutText,
                data: text,
                size,
                at_ms: (@async.now() - started).to_int(),
              }),
            )
          Err(err) => {
            end = Failed(@http_client.error_text(err))
            break
          }
        }
      }
    }
    // 接收方向：主 task
    for ;; {
      let next : Result[@http_client.WsMessage, @http_client.HttpError] = Ok(
        conn.recv(),
      ) catch {
        err => Err(err)
      }
      match next {
        Ok(Text(text)) =>
          on_update(
            WsFrame({
              kind: InText,
              data: text,
              size: @utf8.encode(text).length(),
              at_ms: (@async.now() - started).to_int(),
            }),
          )
        Ok(Binary(data)) =>
          on_update(
            WsFrame({
              kind: InBinary,
              data: @http_client.hex_dump(data, 512),
              size: data.length(),
              at_ms: (@async.now() - started).to_int(),
            }),
          )
        Ok(Closed(code)) => {
          let code_text = match code {
            Some(n) => n.to_string()
            None => "no status"
          }
          on_update(
            WsFrame({
              kind: Info,
              data: "peer closed the connection (\{code_text})",
              size: 0,
              at_ms: (@async.now() - started).to_int(),
            }),
          )
          break
        }
        Err(err) => {
          end = Failed(@http_client.error_text(err))
          break
        }
      }
    }
  }
  end
}

///|
/// `http_client` 的响应 → `tui` 的 `SendOutcome`。
fn outcome_of_response(
  response : @http_client.HttpResponse,
) -> @tui.SendOutcome {
  let headers : Array[(String, String)] = []
  for header in response.headers {
    headers.push((header.name, header.value))
  }
  let total = if !response.truncated {
    response.body.length()
  } else {
    match response.header("Content-Length") {
      Some(value) =>
        @string.parse_int(value.trim(), radix=10) catch {
          _ => response.body.length()
        }
      None => response.body.length()
    }
  }
  {
    status: response.status,
    reason: response.reason,
    headers,
    body: response.body,
    body_total: Some(total),
    truncated: response.truncated,
    elapsed_ms: response.elapsed_ms.to_int(),
    timeline: timeline_of(response.timeline),
  }
}

///|
/// `http_client` 的时间线 → `tui` 的时间线。
fn timeline_of(
  entries : Array[@http_client.TimelineEntry],
) -> Array[@tui.TimelineEntry] {
  let out : Array[@tui.TimelineEntry] = []
  for entry in entries {
    let kind : @tui.TimelineKind = match entry.kind {
      Info => Info
      Request => Request
      Response => Response
    }
    out.push({ kind, text: entry.text, })
  }
  out
}

///|
/// 一层限制配置（环境变量层）→ `RequestSettings`（都是可选字段，供 TUI 重新叠加）。
fn limits_layer_to_request_settings(
  layer : LimitsLayer,
) -> @collection.RequestSettings {
  let mut s = @collection.RequestSettings::empty()
  match layer.timeout_ms {
    Some(v) => s = s.with_timeout(v)
    None => ()
  }
  match layer.connect_timeout_ms {
    Some(v) => s = s.with_connect_timeout(v)
    None => ()
  }
  match layer.max_body_bytes {
    Some(v) => s = s.with_max_body_bytes(v)
    None => ()
  }
  match layer.verify_tls {
    Some(v) => s = s.with_verify_tls(v)
    None => ()
  }
  match layer.follow_redirects {
    Some(v) => s = s.with_follow_redirects(v)
    None => ()
  }
  s
}

///|
/// TUI 会话的请求限制：返回 `(生效限制, workspace 显式默认, 环境变量层)`。
/// 生效限制 = 环境变量 > `workspace.json` 的 `settings` 段 > 默认；
/// workspace 显式默认用于设置浮层预填（不把环境变量值写回磁盘），
/// 环境变量层用于保存 workspace 设置后重新叠加。
/// 非法环境变量给一句话错误（调用方打到 stderr 退 2）。
async fn tui_limits(
  workspace_root : String?,
) -> Result[(RequestLimits, RequestLimits, @collection.RequestSettings), String] {
  let env_layer = match limits_from_env() {
    Ok(layer) => layer
    Err(message) => return Err(message)
  }
  let settings : @workspace.WorkspaceSettings = match workspace_root {
    None => @workspace.WorkspaceSettings::empty()
    Some(root) => {
      let loaded : Result[@workspace.Workspace, @workspace.WorkspaceError] = Ok(
        @workspace.ensure_workspace(root),
      ) catch {
        err => Err(err)
      }
      match loaded {
        Ok(ws) => ws.settings
        Err(_) => @workspace.WorkspaceSettings::empty()
      }
    }
  }
  let ws_layer = limits_from_workspace(settings)
  let effective = resolve_limits([env_layer, ws_layer])
  let workspace_limits = resolve_limits([ws_layer])
  let env_settings = limits_layer_to_request_settings(env_layer)
  Ok((effective, workspace_limits, env_settings))
}

///|
fn exit_process(code : Int32) -> Unit {
  @env.exit(code)
}
