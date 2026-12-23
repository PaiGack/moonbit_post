///|
/// 批量跑的子命令：`moon run cmd/main -- run <collection.json> [--json] [--timeout ms]`。
///
/// 三条出口：
///
/// 1. 断言全过 / 没写断言 → 打印报告，退 0
/// 2. 有断言失败或请求出错 → 打印报告，退 1
/// 3. 参数不对 / 文件读不了 / JSON 解析失败 → stderr 一句话，退 2

///|

///|
let exit_run_failed : Int32 = 1

///|
/// `--json` / `--timeout <ms>` 解析结果。
priv struct RunFlags {
  json : Bool
  timeout_ms : Int32?
}

///|
fn parse_run_flags(args : Array[String]) -> RunFlags? {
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
        ignore(other)
        return None
      }
    }
    i = i + 1
  }
  Some({ json, timeout_ms, })
}

///|
/// 跑 `run` 子命令；返回退出码。
async fn run_batch(args : ArrayView[String]) -> Int32 {
  guard args.length() >= 1 else {
    eprintln(
      "usage: moonpostman-tui run <collection.json> [--json] [--timeout ms]",
    )
    return exit_config_error
  }
  let path = args[0]
  let rest : Array[String] = []
  for i in 1..<args.length() {
    rest.push(args[i])
  }
  let flags = match parse_run_flags(rest) {
    Some(f) => f
    None => {
      eprintln(
        "usage: moonpostman-tui run <collection.json> [--json] [--timeout ms]",
      )
      return exit_config_error
    }
  }
  let text = @async_fs.read_file(path).text() catch {
    err => {
      eprintln("cannot read " + path + ": " + err.to_string())
      return exit_config_error
    }
  }
  let collection = @collection.parse_collection_json(text[:]) catch {
    err => {
      eprintln("cannot parse " + path + ": " + parse_error_text(err))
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
