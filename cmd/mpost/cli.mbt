///|
/// 批量跑的子命令：`moon run cmd/mpost -- run [file] [--json] [--timeout ms]`。
///
/// - `run`（无参）：跑当前工作区（`.mpost/`）的全部请求，定位规则与无参启动
///   共用（`$MPOST_WORKSPACE` → 逐级向上找 `.mpost/` → 就地建一个），
///   变量取 `workspace.json` 里的 collection 级变量，请求的 `assertions`
///   照常参与断言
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
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  verify_tls : Bool?
  follow_redirects : Bool?
}

///|
/// 解析 `run` 之后的参数：flag 与位置参数可以任意顺序，位置参数最多一个。
/// 认不出的 flag、限制 flag 后面不是正整数、给了两个位置参数都返回 `None`。
fn parse_run_flags(args : ArrayView[String]) -> RunFlags? {
  let mut path : String? = None
  let mut json = false
  let mut timeout_ms : Int32? = None
  let mut connect_timeout_ms : Int32? = None
  let mut max_body_bytes : Int32? = None
  let mut verify_tls : Bool? = None
  let mut follow_redirects : Bool? = None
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
          return None
        }
        let parsed = match parse_positive_int(args[i + 1]) {
          Some(n) => n
          None => return None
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
        } else if flag == "--verify-tls" {
          verify_tls = Some(true)
        } else if flag == "--no-verify-tls" || flag == "--insecure" {
          verify_tls = Some(false)
        } else if flag == "--follow-redirects" {
          follow_redirects = Some(true)
        } else if flag == "--no-redirect" || flag == "--no-follow-redirects" {
          follow_redirects = Some(false)
        } else if (flag.has_prefix("-") && flag != "-") || path is Some(_) {
          return None
        } else {
          path = Some(flag)
        }
    }
    i = i + 1
  }
  Some({
    path,
    json,
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
  })
}

///|
fn run_usage() -> Unit {
  eprintln(
    "usage: mpost run [file] [--json] [--timeout ms] [--connect-timeout ms] [--max-body bytes] [--no-verify-tls] [--no-redirect]",
  )
  eprintln(
    "       (pass `-` as the file to read a document / curl command from stdin)",
  )
}

///|
/// 当前工作区的 `settings` 段（`run` 无参时用）。定位不到 / 读不了给空设置 ——
/// 限制配不上不挡着跑请求。
async fn workspace_settings_of_current() -> @workspace.WorkspaceSettings {
  match existing_workspace_root() {
    Err(_) => @workspace.WorkspaceSettings::empty()
    Ok(root) => {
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
}

///|
/// 一份文档 → `Collection`；读不了 / 解析失败折成一句话错误。
async fn collection_of_document(
  path : String,
) -> Result[@collection.Collection, String] {
  let label = if path == "-" { "<stdin>" } else { path }
  let text = if path == "-" {
    stdin_text()
  } else {
    match read_import_file(path) {
      Ok(t) => t
      Err(msg) => return Err(msg)
    }
  }
  let collection : @collection.Collection = try import_text(text[:]) catch {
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
  // `open_workspace_at` 里已经跑过启动对账（`sync_imports`），这里不重复
  try open_workspace_at(root) catch {
    err => Err(@workspace.error_text(err))
  } noraise {
    (_ws, collection) => Ok(collection)
  }
}

///|
/// 跑 `run` 子命令；返回退出码。
async fn run_batch(args : ArrayView[String]) -> Int32 {
  let flags = match parse_run_flags(args) {
    Some(f) => f
    None => {
      run_usage()
      return exit_config_error
    }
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
  let mut options = @runner.RunOptions::new(
    @collection.VarScope::from_collection(collection),
  )
  // 限制优先级：CLI flag > 环境变量 > workspace.json 的 settings > 默认
  let workspace_settings = if flags.path is Some(_) {
    @workspace.WorkspaceSettings::empty()
  } else {
    workspace_settings_of_current()
  }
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
  let report = @runner.run_collection(collection, options~)
  if flags.json {
    println(report.to_json().stringify(indent=2))
  } else {
    println(report.to_text().trim_end())
  }
  if report.passed() {
    exit_ok
  } else {
    exit_run_failed
  }
}
