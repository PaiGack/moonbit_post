///|
/// `mpost` 无参启动（#39）的 pty 端到端验收：
///
/// - 没有工作区 → 在当前目录建 `.mpost/` 并进 TUI
/// - 子目录启动 → 命中上层 `.mpost/`，把里面的原生请求画出来
/// - `$MPOST_WORKSPACE` → 直接用它，不向上找
/// - `mpost <file>` → 行为不回退，且顺手把导入源写进工作区缓存
/// - 参数错误 → usage 里能看出「可以不带参数」，退 2

///|
async fn build_ws_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    ["build", "cmd/main", "--target", "native", "--target-dir", "_build/wscli"],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/main failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/wscli/native/debug/build/cmd/main/main.exe"
}

///|
/// 读 pty 输出直到出现 `expected`（3 秒超时）；返回读到的全部文本。
async fn ws_read_until(pty : @pty.Pty, expected : String) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(3000, () => pty.read_some()) catch {
      _ => break
    }
    match next {
      Some(Some(bytes)) => {
        buf.write_string(@utf8.decode_lossy(bytes))
        if buf.to_string().contains(expected) {
          break
        }
      }
      _ => break
    }
  }
  buf.to_string()
}

///|
/// 读空输出（300ms 内没有新字节就停）。
async fn ws_drain(pty : @pty.Pty) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(300, () => pty.read_some()) catch {
      _ => break
    }
    match next {
      Some(Some(bytes)) => buf.write_string(@utf8.decode_lossy(bytes))
      _ => break
    }
  }
  buf.to_string()
}

///|
async fn ws_cleanup(path : String) -> Unit {
  @fs.rmdir(path, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
async fn ws_mkdir(path : String) -> Unit {
  @fs.mkdir(path, recursive=true, allow_exist=true) catch {
    err => fail("mkdir " + path + ": " + err.to_string())
  }
}

///|
/// 往 `<root>/.mpost/requests/` 里放一条原生请求，返回它的名字。
async fn plant_native_request(root : String, name : String) -> Unit {
  ws_mkdir("\{root}/.mpost/requests")
  let json : Json = {
    "version": Json::number(1),
    "name": Json::string("planted"),
    "variables": Json::array([]),
    "sources": Json::array([]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", json.stringify(indent=2))
  let request : Json = {
    "id": Json::string("req-planted0000000a"),
    "name": Json::string(name),
    "request": {
      "method": Json::string("GET"),
      "url": { "raw": Json::string("http://127.0.0.1:1/\{name}") },
    },
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-planted0000000a.json",
    request.stringify(indent=2),
  )
}

///|
/// 验收一：无工作区目录里 `mpost` 无参 → 建出 `.mpost/` 并进 TUI。
async test "ws: 无参启动在空目录建 .mpost/ 并进 TUI" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  if @fs.exists("\{root}/.mpost") {
    fail("temp dir unexpectedly already has .mpost/")
  }
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "postman")
        if !first.contains("postman") {
          fail("tui was not drawn: \{first}")
        }
        // 空工作区：列表里一句提示（TUI 工作区化是 #40，这里只钉「能进来」）
        if !first.contains("empty") {
          fail("empty workspace hint missing: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  if !@fs.exists("\{root}/.mpost/workspace.json") {
    fail("no workspace.json was created in \{root}")
  }
  if !@fs.exists("\{root}/.mpost/requests") {
    fail("no requests/ dir was created in \{root}")
  }
}

///|
/// 验收二：子目录启动 → 命中上层 `.mpost/`，把里面的原生请求画出来。
async test "ws: 子目录启动命中上层 .mpost/" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  let nested = "\{root}/a/b/c"
  ws_mkdir(nested)
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=nested,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("parent workspace request was not drawn: \{first}")
        }
        if !first.contains("planted") {
          fail("workspace title was not drawn: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  // 不该在子目录里再建一个 `.mpost/`
  if @fs.exists("\{nested}/.mpost") {
    fail("a nested .mpost/ was created under a subdirectory")
  }
}

///|
/// `$MPOST_WORKSPACE` 给了就直接用它，不向上找、也不在当前目录建。
async test "ws: MPOST_WORKSPACE 直接指定工作区" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  let elsewhere = @fs.tmpdir(prefix="mpostcwd")
  defer @async.protect_from_cancel(() => ws_cleanup(elsewhere))
  plant_native_request(root, "fromenv")
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=elsewhere,
      extra_env={ "MPOST_WORKSPACE": root },
      pty => {
        let first = ws_read_until(pty, "fromenv")
        if !first.contains("fromenv") {
          fail("$MPOST_WORKSPACE workspace was not loaded: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  if @fs.exists("\{elsewhere}/.mpost") {
    fail("cwd workspace was created even though $MPOST_WORKSPACE was set")
  }
}

///|
/// 验收三：`mpost <file>` 行为不回退（TUI 照旧画出来），且顺手把导入源写进
/// 工作区缓存：`workspace.json` 里有 `sources` 引用、`requests/` 里一条请求一个文件、
/// `imports/<sha256>.json` 是原文快照。
async test "ws: mpost <file> 顺手写进工作区缓存" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  let collection = "\{root}/demo.json"
  let text = "{\n" +
    "  \"info\": { \"name\": \"ws cache demo\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"ping\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/ping\" } } },\n" +
    "    { \"name\": \"pong\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/pong\" } } }\n" +
    "  ]\n" +
    "}\n"
  @fs.write_file(collection, text)
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "ping")
        if !first.contains("ping") || !first.contains("ws cache demo") {
          fail("一次性入口的 TUI 画不出来: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  let ws_text = @fs.read_file("\{root}/.mpost/workspace.json").text()
  guard @json.parse(ws_text[:]) is Object(ws) else {
    fail("workspace.json is not an object: \{ws_text}")
  }
  guard ws.get("sources") is Some(Array(sources)) else {
    fail("workspace.json has no sources: \{ws_text}")
  }
  if sources.length() != 1 {
    fail("expected exactly one source, got \{sources.length()}: \{ws_text}")
  }
  guard sources[0] is Object(source) else { fail("source is not an object") }
  if source.get("source") != Some(Json::string(collection)) {
    fail("source path not recorded: \{ws_text}")
  }
  guard source.get("ids") is Some(Array(ids)) else {
    fail("source has no ids: \{ws_text}")
  }
  if ids.length() != 2 {
    fail("expected 2 cached requests, got \{ids.length()}: \{ws_text}")
  }
  let names = @fs.readdir("\{root}/.mpost/requests", sort=true) catch {
    err => fail("requests/ unreadable: \{err.to_string()}")
  }
  if names.length() != 2 {
    fail("expected 2 request files, got \{names.length()}: \{names.join(",")}")
  }
  let imports = @fs.readdir("\{root}/.mpost/imports", sort=true) catch {
    err => fail("imports/ unreadable: \{err.to_string()}")
  }
  if imports.length() != 1 {
    fail("expected 1 import snapshot, got \{imports.length()}")
  }
  // 缓存过了：第二次启动不该再多出一份 source / 请求文件（同源同 hash 跳过重导）
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "ping")
        if !first.contains("ping") {
          fail("second launch did not draw: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  let again = @fs.readdir("\{root}/.mpost/requests", sort=true) catch {
    err => fail("requests/ unreadable: \{err.to_string()}")
  }
  if again.length() != 2 {
    fail("re-launch duplicated cached requests: \{again.join(",")}")
  }
}

///|
/// 验收四：参数错误时 usage 里能看出「可以不带参数」，退出码 2。
async test "ws: 参数错误时 usage 提示可以不带参数" {
  let app = build_ws_app()
  let cwd = @env.current_dir().unwrap_or(".")
  let err_path = "\{cwd}/_build/ws_usage.stderr"
  let err_out = @process.redirect_to_file(err_path)
  let (code, _out) = @process.collect_stdout(app, ["a", "b"], stderr=err_out)
  let text = @fs.read_file(err_path).text()
  if code != 2 {
    fail("expected exit code 2, got \{code}: \{text}")
  }
  if !text.contains("usage: mpost [file]") {
    fail("usage hint missing: \{text}")
  }
  if !text.contains("mpost run [file]") {
    fail("run usage line missing: \{text}")
  }
}
