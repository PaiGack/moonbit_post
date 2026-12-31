///|
/// 批量跑的子命令：`moon run cmd/mpost -- run [file] [--json] [--timeout ms]`。
///
/// - `run`（无参）：跑当前工作区（`.mpost/`）的全部请求，定位规则与无参启动
///   共用（`$MPOST_WORKSPACE` → 逐级向上找 `.mpost/`），但必须已有工作区，
///   找不到报错退 2、不就地新建；只读打开不写盘。变量取 `workspace.json`
///   里的 collection 级变量，请求的 `assertions` 照常参与断言
/// - `run <file>`：跑一份 Postman Collection v2.1 / OpenAPI 文档（JSON 或 YAML）
///
/// 三条出口：
///
/// 1. 断言全过 / 没写断言 → 打印报告，退 0
/// 2. 有断言失败或请求出错 → 打印报告，退 1
/// 3. 参数不对 / 文件读不了 / 解析失败 / 工作区定位不了 → stderr 一句话，退 2

///|

///|
let exit_run_failed : Int32 = 1

///|
/// `run` 的参数解析结果：位置参数（可无）+ `--json` + 限制与 TLS / 重定向 flag。
priv struct RunFlags {
  path : String?
  json : Bool
  show_body : Bool
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  verify_tls : Bool?
  follow_redirects : Bool?
  cookie_jar : String?
  cookie_args : Array[String]
  no_cookies : Bool
  workspace_cookies : Bool
}

///|
/// 解析 `run` 之后的参数：flag 与位置参数可以任意顺序，位置参数最多一个。
/// 认不出的 flag、限制 flag 后面不是正整数、给了两个位置参数都返回 `Err(一句话)`。
fn parse_run_flags(args : ArrayView[String]) -> Result[RunFlags, String] {
  let mut path : String? = None
  let mut json = false
  let mut show_body = false
  let mut timeout_ms : Int32? = None
  let mut connect_timeout_ms : Int32? = None
  let mut max_body_bytes : Int32? = None
  let mut verify_tls : Bool? = None
  let mut follow_redirects : Bool? = None
  let mut cookie_jar : String? = None
  let cookie_args : Array[String] = []
  let mut no_cookies = false
  let mut workspace_cookies = false
  let mut i = 0
  while i < args.length() {
    let flag = args[i]
    let target = match flag {
      "--timeout" => Some(0)
      "--connect-timeout" => Some(1)
      "--max-body" => Some(2)
      _ => None
    }
    match target {
      Some(which) => {
        if i + 1 >= args.length() {
          return Err("missing value for " + flag)
        }
        let parsed = match parse_positive_int(args[i + 1]) {
          Some(n) => n
          None =>
            return Err(
              "invalid " +
              flag +
              ": expected a positive integer, got \"" +
              args[i + 1] +
              "\"",
            )
        }
        match which {
          0 => timeout_ms = Some(parsed)
          1 => connect_timeout_ms = Some(parsed)
          _ => max_body_bytes = Some(parsed)
        }
        i = i + 1
      }
      None =>
        if flag == "--json" {
          json = true
        } else if flag == "--show-body" {
          show_body = true
        } else if flag == "--verify-tls" {
          verify_tls = Some(true)
        } else if flag == "--no-verify-tls" || flag == "--insecure" {
          verify_tls = Some(false)
        } else if flag == "--follow-redirects" {
          follow_redirects = Some(true)
        } else if flag == "--no-redirect" || flag == "--no-follow-redirects" {
          follow_redirects = Some(false)
        } else if flag == "--cookie-jar" {
          if i + 1 >= args.length() || args[i + 1].trim() == "" {
            return Err("missing value for --cookie-jar")
          }
          cookie_jar = Some(args[i + 1])
          i = i + 1
        } else if flag == "--cookie" {
          if i + 1 >= args.length() || args[i + 1].trim() == "" {
            return Err("missing value for --cookie")
          }
          cookie_args.push(args[i + 1])
          i = i + 1
        } else if flag == "--no-cookies" {
          no_cookies = true
        } else if flag == "--workspace-cookies" {
          workspace_cookies = true
        } else if flag.has_prefix("-") && flag != "-" {
          return Err("unknown option: " + flag)
        } else if path is Some(_) {
          return Err("unexpected argument: " + flag)
        } else {
          path = Some(flag)
        }
    }
    i = i + 1
  }
  Ok({
    path,
    json,
    show_body,
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
    cookie_jar,
    cookie_args,
    no_cookies,
    workspace_cookies,
  })
}

///|
fn run_usage() -> Unit {
  eprintln(
    "usage: mpost run [file] [--json] [--show-body] [--timeout ms] [--connect-timeout ms] [--max-body bytes] [--no-verify-tls] [--no-redirect]",
  )
  eprintln(
    "                 [--cookie-jar file] [--cookie name=value|file]... [--no-cookies] [--workspace-cookies]",
  )
  eprintln(
    "       (pass `-` as the file to read a document / curl command from stdin)",
  )
}

///|
/// 当前工作区的 `settings` 段（只读）：`mpost run [file]` 都先看当前是否能定位到
/// 已有工作区（`$MPOST_WORKSPACE` / 向上找），**不创建也不写入**任何文件；
/// 定位不到 / 文件缺失 / 读不了给空设置——限制配不上不挡着跑请求。
async fn workspace_settings_of_current() -> @workspace.WorkspaceSettings {
  match existing_workspace_root() {
    Err(_) => @workspace.WorkspaceSettings::empty()
    Ok(root) => {
      let path = @workspace.workspace_json_path(root)
      let exists = try @async_fs.exists(path) catch {
        _ => false
      } noraise {
        ok => ok
      }
      if !exists {
        return @workspace.WorkspaceSettings::empty()
      }
      let loaded : Result[@workspace.Workspace, @workspace.WorkspaceError] = Ok(
        @workspace.load_workspace(root),
      ) catch {
        err => Err(err)
      }
      match loaded {
        Ok(ws) => ws.settings
        Err(_) => @workspace.WorkspaceSettings::empty()
      }
    }
  }
}

///|
/// 一份文档 → `Collection`；读不了 / 解析失败折成一句话错误。
async fn collection_of_document(
  path : String,
) -> Result[@collection.Collection, String] {
  let label = if path == "-" { "<stdin>" } else { path }
  let text = if path == "-" {
    match stdin_text() {
      Ok(t) => t
      Err(msg) => return Err(msg)
    }
  } else {
    match read_import_file(path) {
      Ok(t) => t
      Err(msg) => return Err(msg)
    }
  }
  let collection : @collection.Collection = try
    import_text_async(text[:])
  catch {
    err => return Err("cannot parse " + label + ": " + import_error_text(err))
  } noraise {
    c => c
  }
  Ok(collection)
}

///|
/// 当前工作区 → `Collection`。定位规则与无参启动共用（`$MPOST_WORKSPACE` →
/// 逐级向上找 `.mpost/`），但没有工作区时不新建、只报错（批量跑不落盘）。
/// 启动对账随 `open_workspace_at` 跑一遍（导入源重导 / 跳缓存 / 缺源兜底），断言从原生请求的
/// `assertions` 还原成一棵 `Item`（见 `native_item`）。
async fn collection_of_current_workspace() -> Result[
  @collection.Collection,
  String,
] {
  let root = match existing_workspace_root() {
    Ok(root) => root
    Err(message) => return Err(message)
  }
  // 只读打开：不跑写盘的启动对账
  try open_workspace_readonly(root) catch {
    err => Err(@workspace.error_text(err))
  } noraise {
    (_ws, collection) => Ok(collection)
  }
}

///|
/// 跑 `run` 子命令；返回退出码。
async fn run_batch(args : ArrayView[String]) -> Int32 {
  let flags = match parse_run_flags(args) {
    Ok(f) => f
    Err(message) => {
      eprintln(message)
      run_usage()
      return exit_config_error
    }
  }
  if flags.no_cookies &&
    (
      flags.cookie_jar is Some(_) ||
      !flags.cookie_args.is_empty() ||
      flags.workspace_cookies
    ) {
    eprintln(
      "--no-cookies cannot be combined with --cookie-jar / --cookie / --workspace-cookies",
    )
    return exit_config_error
  }
  if flags.workspace_cookies && flags.cookie_jar is Some(_) {
    eprintln("--workspace-cookies cannot be combined with --cookie-jar")
    return exit_config_error
  }
  let collection = match flags.path {
    Some(path) => collection_of_document(path)
    None => collection_of_current_workspace()
  }
  let collection = match collection {
    Ok(c) => c
    Err(message) => {
      eprintln(message)
      return exit_config_error
    }
  }
  let now = @async.now()
  let mut jar = @cookie.CookieJar::new()
  let cookie_warnings : Array[String] = []
  let mut save_cookie_file : String? = None
  let mut save_workspace_root : String? = None
  if !flags.no_cookies {
    if flags.workspace_cookies {
      match existing_workspace_root() {
        Ok(root) => {
          let (loaded, warnings) = @workspace.load_cookie_jar(root)
          jar = loaded
          for warning in warnings {
            cookie_warnings.push(warning)
          }
          save_workspace_root = Some(root)
        }
        Err(message) => {
          eprintln(message)
          return exit_config_error
        }
      }
    } else {
      match flags.cookie_jar {
        Some(path) =>
          match load_cookie_jar_file(path, now) {
            Ok((loaded, warnings)) => {
              jar = loaded
              for warning in warnings {
                cookie_warnings.push(warning)
              }
              save_cookie_file = Some(path)
            }
            Err(message) => {
              eprintln(message)
              return exit_config_error
            }
          }
        None => ()
      }
    }
    for arg in flags.cookie_args {
      match apply_cookie_arg(jar, arg, now) {
        Ok(warnings) =>
          for warning in warnings {
            cookie_warnings.push(warning)
          }
        Err(message) => {
          eprintln(message)
          return exit_config_error
        }
      }
    }
    for warning in cookie_warnings {
      eprintln("cookies: " + warning)
    }
  }
  let mut options = @runner.RunOptions::new(
    @collection.VarScope::from_collection(collection),
  )
  // 限制优先级：CLI flag > 环境变量 > workspace.json 的 settings > 默认。
  // 带文件入口时若当前能定位到已有工作区，同样应用其 workspace 设置（只读、不新建）
  let workspace_settings = workspace_settings_of_current()
  let env_layer = match limits_from_env() {
    Ok(layer) => layer
    Err(message) => {
      eprintln(message)
      return exit_config_error
    }
  }
  let limits = resolve_limits([
    {
      timeout_ms: flags.timeout_ms,
      connect_timeout_ms: flags.connect_timeout_ms,
      max_body_bytes: flags.max_body_bytes,
      verify_tls: flags.verify_tls,
      follow_redirects: flags.follow_redirects,
      extra: Map([]),
    },
    env_layer,
    limits_from_workspace(workspace_settings),
  ])
  options = options.with_timeout(limits.timeout_ms)
  options = options.with_connect_timeout(limits.connect_timeout_ms)
  options = options.with_max_body_bytes(limits.max_body_bytes)
  options = options.with_verify_tls(limits.verify_tls)
  options = options.with_follow_redirects(limits.follow_redirects)
  options = options.with_capture_body(flags.show_body)
  if !flags.no_cookies {
    options = options.with_cookie_jar(jar)
  }
  let report = @runner.run_collection(collection, options~)
  if flags.json {
    println(report.to_json().stringify(indent=2))
  } else {
    println(report.to_text().trim_end())
  }
  let mut save_error : String? = None
  if !flags.no_cookies {
    match save_cookie_file {
      Some(path) =>
        // 与 workspace jar 一致：写盘放在 protect_from_cancel 里，避免退出时被掐断
        match
          @async.protect_from_cancel(() => save_cookie_jar_file(path, jar)) {
          Ok(_) => ()
          Err(message) => save_error = Some(message)
        }
      None => ()
    }
    match save_workspace_root {
      Some(root) => {
        let saved : Result[Unit, String] = try {
          ignore(
            @async.protect_from_cancel(() => {
              @workspace.save_cookie_jar(root, jar)
            }),
          )
          Ok(())
        } catch {
          err => Err(err.to_string())
        } noraise {
          value => value
        }
        match saved {
          Ok(_) => ()
          Err(message) => save_error = Some(message)
        }
      }
      None => ()
    }
  }
  match save_error {
    Some(message) => {
      eprintln(message)
      // 断言失败优先保留退出码 1（CI 看测试结果），只是写 jar 失败才退 2
      if report.passed() {
        exit_config_error
      } else {
        exit_run_failed
      }
    }
    None => if report.passed() { exit_ok } else { exit_run_failed }
  }
}
