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
/// `run` 的参数解析结果：位置参数（可无）与 `--json` / `--timeout <ms>`。
priv struct RunFlags {
  path : String?
  json : Bool
  timeout_ms : Int32?
}

///|
/// 解析 `run` 之后的参数：flag 与位置参数可以任意顺序，位置参数最多一个。
/// 认不出的 flag、`--timeout` 后面不是正整数、给了两个位置参数都返回 `None`。
fn parse_run_flags(args : ArrayView[String]) -> RunFlags? {
  let mut path : String? = None
  let mut json = false
  let mut timeout_ms : Int32? = None
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--json" => json = true
      "--timeout" => {
        if i + 1 >= args.length() {
          return None
        }
        let parsed = @string.parse_int(args[i + 1], radix=10) catch {
          _ => return None
        }
        if parsed <= 0 {
          return None
        }
        timeout_ms = Some(parsed)
        i = i + 1
      }
      other => {
        if (other.has_prefix("-") && other != "-") || path is Some(_) {
          return None
        }
        path = Some(other)
      }
    }
    i = i + 1
  }
  Some({ path, json, timeout_ms, })
}

///|
fn run_usage() -> Unit {
  eprintln("usage: mpost run [file] [--json] [--timeout ms]")
  eprintln(
    "       (pass `-` as the file to read a document / curl command from stdin)",
  )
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
    @async_fs.read_file(path).text() catch {
      err => return Err("cannot read " + path + ": " + err.to_string())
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
  match flags.timeout_ms {
    Some(ms) => options = options.with_timeout(ms)
    None => ()
  }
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
