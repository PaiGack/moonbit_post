///|
/// `mpost` 无参启动（#39）的 pty 端到端验收：
///
/// - 没有工作区 → 在当前目录建 `.mpost/` 并进 TUI
/// - 子目录启动 → 命中上层 `.mpost/`，把里面的原生请求画出来
/// - `$MPOST_WORKSPACE` → 直接用它，不向上找
/// - `mpost <file>` → 行为不回退，且只读（不建工作区、不写缓存）
/// - 参数错误 → usage 里能看出「可以不带参数」，退 2

///|
async fn build_ws_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    ["build", "cmd/mpost", "--target", "native", "--target-dir", "_build/wscli"],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/mpost failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/wscli/native/debug/build/cmd/mpost/mpost.exe"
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
    "version": Json::number(2),
    "name": Json::string("planted"),
    "variables": Json::array([]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-planted0000000a"),
      },
    ]),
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
        let first = ws_read_plain(pty, "Idle")
        if !first.contains("mpost v0.2.0") {
          fail("tui was not drawn: \{first}")
        }
        // 全新空工作区：显示 Welcome 引导卡与轻量提示 `o import · a new`
        if !first.contains("a new") ||
          !first.contains("o import") ||
          !first.contains("Welcome to mpost") {
          fail("empty workspace hint missing: \{first}")
        }
        if !first.contains("Idle") {
          fail("Idle response anchor missing: \{first}")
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
        if !first.contains(".mpost") {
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
/// 验收三：`mpost <file>` 行为不回退（TUI 照旧画出来），且**只读**——不在当前
/// 目录建 `.mpost/`、不改工作区。要把文档存进工作区，走 TUI 里的 `i`。
async test "ws: mpost <file> 只读打开，不写工作区" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  let collection = "\{root}/demo.json"
  let text = "{\n" +
    "  \"info\": { \"name\": \"read only demo\" },\n" +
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
        if !first.contains("ping") || !first.contains("[read-only]") {
          fail("一次性入口的 TUI 画不出来: \{first}")
        }
        pty.write("q") catch {
          _ => ()
        }
        ignore(ws_drain(pty))
      },
    )
  })
  if @fs.exists("\{root}/.mpost") {
    fail("mpost <file> created a workspace without being asked")
  }
}

///|
/// `mpost <file>` 一次性入口没有工作区：写盘的键（`a` / `i` / `v`）不偷偷落盘，
/// 只在状态行说一句「本次会话没有工作区」。
async test "ws: 一次性入口下写盘键不落盘" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  let collection = "\{root}/demo.json"
  @fs.write_file(
    collection,
    "{\n" +
    "  \"info\": { \"name\": \"read only demo\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"ping\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/ping\" } } }\n" +
    "  ]\n" +
    "}\n",
  )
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
          fail("一次性入口的 TUI 画不出来: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "a")
        let refused = ws_read_plain(pty, "no workspace")
        if !refused.contains("no workspace") {
          fail("a did not report the missing workspace: \{refused}")
        }
        if refused.contains("edit request") {
          fail("a opened the editor without a workspace: \{refused}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  if @fs.exists("\{root}/.mpost") {
    fail("a write key created a workspace without being asked")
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
  if !text.contains("usage: mpost [--accessible] [file]") {
    fail("usage hint missing: \{text}")
  }
  if !text.contains("mpost run [file]") {
    fail("run usage line missing: \{text}")
  }
}

///|
/// 剥掉终端转义序列（CSI：`ESC [ ... 终结字节`）：增量重绘会把一句话拆成
/// 好几段、中间插光标定位，比对文本前先去掉它们。
fn strip_ansi(text : String) -> String {
  let out = StringBuilder()
  let chars = text.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '\u{1b}' && i + 1 < chars.length() && chars[i + 1] == '[' {
      i = i + 2
      while i < chars.length() {
        let code = chars[i].to_int()
        i = i + 1
        if code >= 0x40 && code <= 0x7E {
          break
        }
      }
      continue
    }
    out.write_char(chars[i])
    i = i + 1
  }
  out.to_string()
}

///|
/// 读输出直到**去掉转义序列后**出现 `expected`（3 秒超时）；返回剥好的文本。
async fn ws_read_plain(pty : @pty.Pty, expected : String) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(3000, () => pty.read_some()) catch {
      _ => break
    }
    match next {
      Some(Some(bytes)) => {
        buf.write_string(@utf8.decode_lossy(bytes))
        if strip_ansi(buf.to_string()).contains(expected) {
          break
        }
      }
      _ => break
    }
  }
  strip_ansi(buf.to_string())
}

///|
/// 轮询一个条件（最多 5 秒，每 50ms 一次）：用在「界面只吐变了的格子」时
/// 靠文件系统状态钉住结果。
async fn wait_until(cond : async () -> Bool) -> Bool {
  for i = 0; i < 100; i = i + 1 {
    ignore(i)
    if cond() {
      return true
    }
    @async.sleep(50)
  }
  cond()
}

///|
/// 在 pty 里敲一串按键并收回一段输出（等到出现 `expected` 或超时）。
async fn ws_send(pty : @pty.Pty, keys : String) -> Unit {
  pty.write(keys) catch {
    _ => ()
  }
}

///|
/// 读 `requests/` 下的文件名（排序）。
async fn request_files(root : String) -> Array[String] {
  let dir = "\{root}/.mpost/requests"
  if !@fs.exists(dir) {
    return []
  }
  @fs.readdir(dir, sort=true) catch {
    _ => []
  }
}

///|
/// #40 验收一：空工作区 `a` 新建 → 填 name / url → `Ctrl+S` → 退出后
/// `.mpost/requests/` 下真有那个文件，且内容对得上。
async test "ws: a 新建请求 + ctrl+s 真落盘" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_plain(pty, "o import")
        if !first.contains("o import") || !first.contains("a new") {
          fail("empty workspace hint not drawn: \{first}")
        }
        // `a` 新建：编辑表单就地开在右栏，光标在 Name 字段。
        ws_send(pty, "a")
        let editor = ws_read_plain(pty, "(editing)")
        if !editor.contains("(editing)") {
          fail("a did not open the editor: \{editor}")
        }
        // 光标在 Name 字段；Tab → Method → Url，填 URL 再 Ctrl+S 保存，双 Esc 退出到浏览态
        ws_send(pty, "\u{9}\u{9}")
        ws_send(pty, "127.0.0.1:1/fresh")
        ws_send(pty, "\u{13}")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{1b}\u{1b}")
        let saved = ws_read_plain(pty, "send/fold")
        if !saved.contains("send/fold") {
          fail("new request was not saved: \{saved}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let files = request_files(root)
  if files.length() != 1 {
    fail("expected 1 request file, got \{files.join(",")}")
  }
  let text = @fs.read_file("\{root}/.mpost/requests/\{files[0]}").text()
  guard @json.parse(text[:]) is Object(m) else {
    fail("request file is not an object: \{text}")
  }
  if m.get("name") != Some(Json::string("fresh")) {
    fail("request name not written: \{text}")
  }
  guard m.get("request") is Some(Object(req)) else {
    fail("request body missing: \{text}")
  }
  guard req.get("url") is Some(Object(url)) else {
    fail("url missing: \{text}")
  }
  if url.get("raw") != Some(Json::string("https://127.0.0.1:1/fresh")) {
    fail("url not written: \{text}")
  }
}

///|
/// #40 验收二：`i` 进编辑模式改已有工作区请求 + `Esc` 提交，真写回同一个文件
/// （不新增文件）。
async test "ws: i 编辑工作区请求后 esc 提交写回原文件" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  let before = request_files(root)
  if before.length() != 1 {
    fail("planted request missing: \{before.join(",")}")
  }
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        // 光标在第一条请求上：`i` 就地进编辑模式
        ws_send(pty, "i")
        let editor = ws_read_plain(pty, "(editing)")
        if !editor.contains("(editing)") {
          fail("i did not open the editor: \{editor}")
        }
        // 光标默认在 Url 末尾，追加 `/edited`，Ctrl+S 保存并留在编辑态，双 Esc 退出
        ws_send(pty, "/edited")
        ws_send(pty, "\u{13}")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{1b}\u{1b}")
        let saved = ws_read_plain(pty, "send/fold")
        if !saved.contains("send/fold") {
          fail("editor did not exit after save: \{saved}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let after = request_files(root)
  if after.length() != 1 {
    fail("edit created an extra request file: \{after.join(",")}")
  }
  let text = @fs.read_file("\{root}/.mpost/requests/\{after[0]}").text()
  if !text.contains("/edited") {
    fail("edited url was not written back: \{text}")
  }
}

///|
/// #74：`i` 后按 `↑` 走到标题行的 name，清空改成新名字，`Esc` 提交 → 同一个
/// 请求文件的 `name` 变了、文件数没变、id 没变。
async test "ws: i 后改请求名并写回原文件" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  let before = request_files(root)
  if before.length() != 1 {
    fail("planted request missing: \{before.join(",")}")
  }
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "i")
        let editor = ws_read_plain(pty, "(editing)")
        if !editor.contains("(editing)") {
          fail("i did not open the editor: \{editor}")
        }
        // 默认焦点在 Url 行；`↑` 直接到标题行的 Name
        ws_send(pty, "\u{1b}[A")
        // Ctrl+U 清空，敲新名字，Ctrl+S 保存并留在编辑态，双 Esc 退出
        ws_send(pty, "\u{15}")
        ws_send(pty, "renamed")
        ws_send(pty, "\u{13}")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{1b}\u{1b}")
        let saved = ws_read_plain(pty, "send/fold")
        if !saved.contains("send/fold") {
          fail("editor did not exit after save: \{saved}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let after = request_files(root)
  if after.length() != 1 {
    fail("rename created an extra request file: \{after.join(",")}")
  }
  if after[0] != before[0] {
    fail("rename changed the request file name: \{before[0]} → \{after[0]}")
  }
  let text = @fs.read_file("\{root}/.mpost/requests/\{after[0]}").text()
  guard @json.parse(text[:]) is Object(m) else {
    fail("request file is not an object: \{text}")
  }
  if m.get("name") != Some(Json::string("renamed")) {
    fail("request name not written back: \{text}")
  }
  // url 没被顺手改坏
  guard m.get("request") is Some(Object(req)) else {
    fail("request body missing: \{text}")
  }
  guard req.get("url") is Some(Object(url)) else {
    fail("url missing: \{text}")
  }
  if url.get("raw") != Some(Json::string("http://127.0.0.1:1/uptop")) {
    fail("url was clobbered by the rename: \{text}")
  }
}

///|
/// #40 验收三：`d` + `y` 删掉当前请求，文件真没了。
async test "ws: d 确认后删掉工作区请求文件" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "d")
        let confirm = ws_read_plain(pty, "[ Cancel ]")
        if !confirm.contains("[ Cancel ]") {
          fail("d did not ask for confirmation: \{confirm}")
        }
        ws_send(pty, "y")
        // 增量重绘只吐变了的格子，状态行那句 `deleted …` 会被拆开：直接钉文件
        if !wait_until(async fn() { request_files(root).is_empty() }) {
          fail("request file was not deleted after y")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let files = request_files(root)
  if !files.is_empty() {
    fail("request file was not deleted: \{files.join(",")}")
  }
}

///|
/// #40 验收四：`v` 改 env（工作区变量）→ `Ctrl+S` 写回 `workspace.json`，
/// 重启后新地址生效（请求树详情里插值成新值）。
async test "ws: v 编辑环境变量并写回 workspace.json" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "v")
        let manager = ws_read_plain(pty, "Environments")
        if !manager.contains("Environments") {
          fail("v did not open the env manager: \{manager}")
        }
        ignore(ws_drain(pty))
        // tab 切到右侧 Workspace Globals，e 打开结构化变量表
        ws_send(pty, "\u{9}")
        ignore(ws_drain(pty))
        ws_send(pty, "e")
        let env = ws_read_plain(pty, "+ Add")
        if !env.contains("+ Add") {
          fail("v did not open the globals editor: \{env}")
        }
        ignore(ws_drain(pty))
        // 结构化表格：`a` 新增一行并直接进 Key 格，Tab 切到 Value 格，Enter 进格编辑后 Ctrl+S 保存
        ws_send(pty, "a")
        ignore(ws_drain(pty))
        ws_send(pty, "baseUrl")
        ws_send(pty, "\u{9}")
        ws_send(pty, "\r")
        ws_send(pty, "http://127.0.0.1:9")
        ws_send(pty, "\r")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{13}")
        ignore(ws_drain(pty))
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let path = "\{root}/.mpost/workspace.json"
            @fs.exists(path) &&
            @fs.read_file(path).text().contains("127.0.0.1:9")
          }) {
          fail("variables were not written to workspace.json")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let ws_text = @fs.read_file("\{root}/.mpost/workspace.json").text()
  if !ws_text.contains("baseUrl") || !ws_text.contains("127.0.0.1:9") {
    fail("variables were not written to workspace.json: \{ws_text}")
  }
}

///|
/// #40 验收五：`i` 导入一份 collection 文件 → 请求直接出现在工作区树里
/// （不再多一层源文件名根节点），`requests/` 与 `imports/` 都写出来了。
async test "ws: i 导入文件进工作区" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  let doc = "\{root}/api.json"
  @fs.write_file(
    doc,
    "{\n" +
    "  \"info\": { \"name\": \"imported api\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"ping\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/ping\" } } }\n" +
    "  ]\n" +
    "}\n",
  )
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "o")
        let picker = ws_read_plain(pty, "path: ")
        if !picker.contains("path: ") {
          fail("o did not open the importer: \{picker}")
        }
        // 候选文件是后端异步列的：等它画出来（ConPTY 可能把两帧合并到同一块读取里）
        let listed = if picker.contains("api.json") {
          picker
        } else {
          ws_read_plain(pty, "api.json")
        }
        if !listed.contains("api.json") {
          fail("candidate files were not listed: \{listed}")
        }
        ws_send(pty, "api.json")
        ws_send(pty, "\r")
        if !wait_until(async fn() { request_files(root).length() == 2 }) {
          fail("imported request file did not land in .mpost/requests")
        }
        let drawn = ws_read_plain(pty, "ping")
        if !drawn.contains("ping") {
          fail("imported request was not drawn: \{drawn}")
        }
        if drawn.contains("- api.json") {
          fail("imported source root node should not be drawn: \{drawn}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let files = request_files(root)
  if files.length() != 2 {
    fail(
      "expected 2 request files (planted + imported), got \{files.join(",")}",
    )
  }
  let imports = @fs.readdir("\{root}/.mpost/imports", sort=true) catch {
    _ => []
  }
  if imports.length() != 1 {
    fail("expected 1 import snapshot, got \{imports.length()}")
  }
}

///|

///|
/// 读一条 HTTP 请求（读到 header 结束为止）。
async fn ws_read_http_request(conn : @socket.Tcp) -> String {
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
/// #49 验收：`a` 新建 → 默认 `https` 协议 → 填 uri → `Ctrl+S` → 光标落回新请求上
/// → 直接 `Enter` 发出去（本地环回服务端收到改过的路径）。
async test "ws: a 新建后光标落到新请求上，Enter 直接发出去" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let paths : Array[String] = []
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        @async.with_task_group(group => {
          group.spawn_bg(no_wait=true, () => {
            for ;; {
              let (conn, _addr) = server.accept() catch { _ => break }
              let head = ws_read_http_request(conn)
              paths.push(head)
              let body = "fresh-hit"
              let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: " +
                body.length().to_string() +
                "\r\nConnection: close\r\n\r\n" +
                body
              conn.write(response) catch {
                _ => ()
              }
              conn.close()
            }
          })
          let first = ws_read_plain(pty, "o import")
          if !first.contains("o import") || !first.contains("a new") {
            fail("empty workspace hint not drawn: \{first}")
          }
          ignore(ws_drain(pty))
          // `a` 新增：编辑器里协议默认 https，光标在 Name
          ws_send(pty, "a")
          let editor = ws_read_plain(pty, "(editing)")
          if !editor.contains("(editing)") {
            fail("a did not open the editor: \{editor}")
          }
          if !editor.contains("https") {
            fail("new request does not default to https: \{editor}")
          }
          // 用命令面板 `Toggle http/https` 把预填的 https:// 切成 http://
          ws_send(pty, "\u{10}")
          let palette = ws_read_plain(pty, "type search")
          ignore(palette)
          ws_send(pty, "Toggle http/https")
          ws_send(pty, "\r")
          ignore(ws_drain(pty))
          // Tab → Method → Url 填写地址，Ctrl+S 保存并留在编辑态，双 Esc 退出
          ws_send(pty, "\u{9}\u{9}")
          ws_send(pty, "127.0.0.1:\{port}/fresh")
          ws_send(pty, "\u{13}")
          ignore(ws_drain(pty))
          ws_send(pty, "\u{1b}\u{1b}")
          let saved = ws_read_plain(pty, "send/fold")
          if !saved.contains("send/fold") {
            fail("new request was not saved: \{saved}")
          }
          // 保存完直接 Enter：光标已经在新请求上，发出去的是它
          ws_send(pty, "\r")
          let sent = ws_read_until(pty, "fresh-hit")
          if !sent.contains("fresh-hit") {
            fail("enter after save did not send the new request: \{sent}")
          }
          ignore(ws_drain(pty))
          ws_send(pty, "q")
          ignore(ws_drain(pty))
        })
      },
    )
  })
  if paths.length() != 1 {
    fail("expected 1 request on the server, got \{paths.join(" | ")}")
  }
  if !paths[0].contains("GET /fresh") {
    fail("the new request was not sent: \{paths[0]}")
  }
}

///|
/// 回归：「按 i 没反应」。两种真会「没反应」的路：
///
/// 1. `?` 看过帮助之后按 `o`（导入）被浮层静默吃掉（浮层关不掉、选择器也不开）
/// 2. 终端太小（画不出模态浮层）时进去了模态态：画面一动不动，键还被吃掉
async test "ws: 帮助浮层之后、窄窗口里按 o 都有反应" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  @fs.write_file(
    "\{root}/api.json",
    "{\n" +
    "  \"info\": { \"name\": \"imported api\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"ping\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/ping\" } } }\n" +
    "  ]\n" +
    "}\n",
  )
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        ignore(ws_read_until(pty, "uptop"))
        ignore(ws_drain(pty))
        // 1. 开帮助：第 1 层屏蔽穿透，Esc 关闭后按 `o` 打开选择器
        ws_send(pty, "?")
        let help = ws_read_plain(pty, "Help")
        if !help.contains("Help") {
          fail("help overlay was not drawn: \{help}")
        }
        ws_send(pty, "o")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{1b}")
        ignore(ws_drain(pty))
        ws_send(pty, "o")
        let picker = ws_read_plain(pty, "↑↓ pick")
        if !picker.contains("↑↓ pick") {
          fail("o after help was swallowed: \{picker}")
        }
        ws_send(pty, "\u{1b}")
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=5,
      cols=80,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        ignore(ws_read_until(pty, "uptop"))
        ignore(ws_drain(pty))
        // 2. 5 行窗口画不出浮层：不进模态态，只在状态行说一句
        ws_send(pty, "o")
        let refused = ws_read_plain(pty, "terminal too small")
        if !refused.contains("terminal too small") {
          fail("o in a tiny terminal said nothing: \{refused}")
        }
        // 而且键没被吃掉：`q` 仍然能退出
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
}

///|
/// 一份最小 collection 文档：一条请求，名字带版本号，好认出是哪次导入的。
fn ws_doc_text(tag : String) -> String {
  "{\n" +
  "  \"info\": { \"name\": \"doc " +
  tag +
  "\" },\n" +
  "  \"item\": [\n" +
  "    { \"name\": \"req-" +
  tag +
  "\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"http://127.0.0.1:1/" +
  tag +
  "\" } } }\n" +
  "  ]\n" +
  "}\n"
}

///|
/// 造一个「已经导入过 api.json」的工作区：源文件 + workspace.json（hash 故意写 stale，
/// 触发一次重导）。
async fn plant_import_source(root : String, tag : String) -> Unit {
  ws_mkdir("\{root}/.mpost/requests")
  ws_mkdir("\{root}/.mpost/imports")
  @fs.write_file("\{root}/api.json", ws_doc_text(tag))
  let ws_json : Json = {
    "version": Json::number(2),
    "name": Json::string("syncws"),
    "variables": Json::array([]),
    "sources": Json::array([
      {
        "source": Json::string("api.json"),
        "hash": Json::string("stale"),
        "imported_at": Json::number(1),
        "bindings": Json::array([]),
      },
    ]),
    "tree": Json::array([]),
  }
  @fs.write_file(
    "\{root}/.mpost/workspace.json",
    ws_json.stringify(indent=2) + "\n",
  )
}

///|
/// 启动一次 TUI，等 `expected` 画出来，然后退出。返回整段输出。
async fn ws_run_once(app : String, root : String, expected : String) -> String {
  let seen : Array[String] = []
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_plain(pty, expected)
        seen.push(first)
        if !first.contains(expected) {
          fail("expected `" + expected + "` not drawn: " + first)
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  match seen.get(0) {
    Some(text) => text
    None => ""
  }
}

///|
/// #38 验收：启动对账 —— 首次（hash 对不上）重导、写出快照；
/// 二次（hash 没变）不重导，请求 id 不变；源文件删了仍能把快照里的请求画出来，
/// 只报一条 warning。
async test "ws: 启动同步导入源（重导 / 跳过 / 源丢失兜底）" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_import_source(root, "v1")
  // 一：hash 对不上 → 重导，请求画出来，快照落盘
  ignore(ws_run_once(app, root, "req-v1"))
  let ws_path = "\{root}/.mpost/workspace.json"
  let ws_text = @fs.read_file(ws_path).text()
  if ws_text.contains("\"stale\"") {
    fail("stale hash was not replaced: " + ws_text)
  }
  let ids1 = request_files(root)
  if ids1.length() != 1 {
    fail("reimport did not rebuild requests: " + ids1.join(","))
  }
  let imports = @fs.readdir("\{root}/.mpost/imports", sort=true) catch {
    _ => []
  }
  if imports.length() != 1 {
    fail("no import snapshot was written: " + imports.join(","))
  }
  // 二：源没变 → 跳过解析，不动请求文件
  ignore(ws_run_once(app, root, "req-v1"))
  let ids2 = request_files(root)
  if ids2 != ids1 {
    fail("unchanged source was re-imported: " + ids2.join(","))
  }
  // 三：源删了 → 报 warning，请求照旧画出来（走缓存，工作区不瘫）
  @fs.remove("\{root}/api.json", allow_missing=true) catch {
    _ => ()
  }
  let out = ws_run_once(app, root, "req-v1")
  if !out.contains("warning: source file not found") {
    fail("missing source warning was not printed: " + out)
  }
  let ids3 = request_files(root)
  if ids3 != ids1 {
    fail("deleting the source changed the requests: " + ids3.join(","))
  }
}

///|
/// workspace 设置浮层（`S`）：打开 → 改 `timeout_ms` → `Ctrl+S` → 退出后
/// `workspace.json` 的 `settings` 段真写进去，未知字段不丢；再启动一次时浮层
/// 里铺出来的是刚存的值（不是默认值）。
async test "ws: 设置浮层 S 改 timeout 并落盘 workspace settings 段" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostws")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  // 先在 settings 里埋一个未知字段：保存后它得原样留着
  @fs.write_file(
    "\{root}/.mpost/workspace.json",
    Json::object({
      "version": Json::number(2),
      "name": Json::string("planted"),
      "variables": Json::array([]),
      "sources": Json::array([]),
      "tree": Json::array([
        {
          "kind": Json::string("request"),
          "request_id": Json::string("req-planted0000000a"),
        },
      ]),
      "settings": Json::object({ "note": Json::string("keep me") }),
    }).stringify(indent=2),
  )
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "s")
        let overlay = ws_read_plain(pty, "Workspace Settings")
        if !overlay.contains("Workspace Settings") ||
          !overlay.contains("timeout_ms") {
          fail("s did not open the workspace settings overlay: \{overlay}")
        }
        // 光标在第一行字段上：退格清掉默认值 30000，敲新值，Ctrl+S 保存
        for _ in 0..<5 {
          ws_send(pty, "\u{7f}")
        }
        ws_send(pty, "1500")
        ws_send(pty, "\u{13}")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let path = "\{root}/.mpost/workspace.json"
            @fs.exists(path) &&
            @fs.read_file(path).text().contains("\"timeout_ms\": 1500")
          }) {
          fail("settings were not saved")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let text = @fs.read_file("\{root}/.mpost/workspace.json").text()
  guard @json.parse(text[:]) is Object(m) else {
    fail("workspace.json is not an object: \{text}")
  }
  guard m.get("settings") is Some(Object(settings)) else {
    fail("settings section missing: \{text}")
  }
  if settings.get("timeout_ms") != Some(Json::number(1500.0)) {
    fail("timeout_ms not written: \{text}")
  }
  if settings.get("note") != Some(Json::string("keep me")) {
    fail("unknown settings field was dropped: \{text}")
  }
  // 第二次启动：浮层里铺出的是存下来的 1500，不是默认 30000
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        ignore(ws_read_until(pty, "uptop"))
        ignore(ws_drain(pty))
        ws_send(pty, "s")
        let overlay = ws_read_plain(pty, "Workspace Settings")
        if !overlay.contains("1500") {
          fail("saved timeout_ms not prefilled: \{overlay}")
        }
        ws_send(pty, "\u{1b}")
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
}

///|
/// `active_env` 生效：TUI 启动后请求详情里的 `{{baseUrl}}` 按 `.mpost/env/<name>.json`
/// 插值，优先于 `workspace.json` 的 `variables`。
async test "ws: active_env 在 TUI 里覆盖工作区变量并插值" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostwsenv")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  ws_mkdir("\{root}/.mpost/requests")
  ws_mkdir("\{root}/.mpost/env")
  let ws : Json = {
    "version": Json::number(2),
    "name": Json::string("envtui"),
    "active_env": Json::string("dev"),
    "variables": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string("http://127.0.0.1:1111"),
      },
    ]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-envtui0000000001"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws.stringify(indent=2))
  let dev_env : Json = {
    "name": Json::string("dev"),
    "values": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string("http://127.0.0.1:2222"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/env/dev.json", dev_env.stringify(indent=2))
  let req : Json = {
    "id": Json::string("req-envtui0000000001"),
    "name": Json::string("ping"),
    "request": {
      "method": Json::string("GET"),
      "url": { "raw": Json::string("{{baseUrl}}/ping") },
    },
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-envtui0000000001.json",
    req.stringify(indent=2),
  )
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let out = ws_read_plain(pty, "2222/ping")
        if !out.contains("http://127.0.0.1:2222/ping") {
          fail("expected active_env interpolated URL in TUI: \{out}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
}

///|
/// `V` 环境管理器端到端：新建 dev → 激活 → 插值生效 → 切回 (none) → 再激活 →
/// 新建并删除 prod → 删除 active 的 dev 清空 `active_env`。
async test "ws: V 环境管理器 新建/激活/切换/删除 端到端" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostwsenvmgr")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  ws_mkdir("\{root}/.mpost/requests")
  let ws : Json = {
    "version": Json::number(2),
    "name": Json::string("envmgr"),
    "variables": Json::array([
      {
        "key": Json::string("baseUrl"),
        "value": Json::string("http://127.0.0.1:1111"),
      },
    ]),
    "sources": Json::array([]),
    "tree": Json::array([
      {
        "kind": Json::string("request"),
        "request_id": Json::string("req-envmgr000000001"),
      },
    ]),
  }
  @fs.write_file("\{root}/.mpost/workspace.json", ws.stringify(indent=2))
  let req : Json = {
    "id": Json::string("req-envmgr000000001"),
    "name": Json::string("ping"),
    "request": {
      "method": Json::string("GET"),
      "url": { "raw": Json::string("{{baseUrl}}/ping") },
    },
  }
  @fs.write_file(
    "\{root}/.mpost/requests/req-envmgr000000001.json",
    req.stringify(indent=2),
  )
  @async.with_timeout(40000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_plain(pty, "1111/ping")
        if !first.contains("1111/ping") {
          fail("initial workspace var interpolation missing: \{first}")
        }
        ignore(ws_drain(pty))
        // 1. V 打开管理器（首次加载显示列表后才有 (none)），a 新建 dev
        ws_send(pty, "v")
        let manager = ws_read_plain(pty, "(none)")
        if !manager.contains("(none)") {
          fail("env manager did not open: \{manager}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "a")
        let prompt = ws_read_plain(pty, "name: ")
        if !prompt.contains("name: ") {
          fail("new env prompt missing: \{prompt}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "dev\r")
        let title = ws_read_plain(pty, "+ Add")
        if !title.contains("+ Add") {
          fail("env editor did not open: \{title}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "a")
        ignore(ws_drain(pty))
        ws_send(pty, "baseUrl")
        ws_send(pty, "\u{9}")
        ws_send(pty, "\r")
        ws_send(pty, "http://127.0.0.1:4321")
        ws_send(pty, "\r")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{13}")
        // macOS 的 pty 输出缓冲很小：不持续读走重绘输出，主循环会卡在写字上，
        // 排在后面的 Ctrl+S 就永远处理不到。边轮询边把输出抽干。
        ignore(ws_drain(pty))
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let path = "\{root}/.mpost/env/dev.json"
            @fs.exists(path) &&
            @fs.read_file(path).text().contains("http://127.0.0.1:4321")
          }) {
          fail("dev.json was not written")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        // 2. 激活 dev：workspace.json 写 active_env，详情立即按 4321 插值
        ws_send(pty, "v")
        let list = ws_read_plain(pty, "Environments")
        if !list.contains("Environments") {
          fail("env manager list not ready: \{list}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "j")
        ignore(ws_drain(pty))
        ws_send(pty, "\r")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let text = @fs.read_file("\{root}/.mpost/workspace.json").text()
            text.contains("\"active_env\"") && text.contains("\"dev\"")
          }) {
          fail("workspace.json active_env not written")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        // 3. 切回 (none)：清除 active_env
        ws_send(pty, "v")
        ignore(ws_read_plain(pty, "Environments"))
        ignore(ws_drain(pty))
        ws_send(pty, "k")
        ignore(ws_drain(pty))
        ws_send(pty, "\r")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let text = @fs.read_file("\{root}/.mpost/workspace.json").text()
            !text.contains("\"active_env\"")
          }) {
          fail("active_env was not cleared")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        // 4. 再激活 dev，新建 prod，删掉非 active 的 prod
        ws_send(pty, "v")
        ignore(ws_read_plain(pty, "Environments"))
        ignore(ws_drain(pty))
        ws_send(pty, "j")
        ignore(ws_drain(pty))
        ws_send(pty, "\r")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let text = @fs.read_file("\{root}/.mpost/workspace.json").text()
            text.contains("\"active_env\"") && text.contains("\"dev\"")
          }) {
          fail("active_env not restored")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        ws_send(pty, "v")
        ignore(ws_read_plain(pty, "Environments"))
        ignore(ws_drain(pty))
        ws_send(pty, "a")
        ignore(ws_read_plain(pty, "name: "))
        ignore(ws_drain(pty))
        ws_send(pty, "prod\r")
        ignore(ws_read_plain(pty, "+ Add"))
        ignore(ws_drain(pty))
        ws_send(pty, "a")
        ignore(ws_drain(pty))
        ws_send(pty, "x")
        ws_send(pty, "\u{9}")
        ws_send(pty, "\r")
        ws_send(pty, "1")
        ws_send(pty, "\r")
        ignore(ws_drain(pty))
        ws_send(pty, "\u{13}")
        ignore(ws_drain(pty))
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            @fs.exists("\{root}/.mpost/env/prod.json")
          }) {
          fail("prod.json was not written")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        ws_send(pty, "v")
        ignore(ws_read_plain(pty, "Environments"))
        ignore(ws_drain(pty))
        // 缓存里 active dev 在第 1 行，光标默认在 active 行；下移到 prod
        ws_send(pty, "j")
        ignore(ws_drain(pty))
        ws_send(pty, "d")
        let confirm = ws_read_plain(pty, "y delete")
        if !confirm.contains("y delete") {
          fail("delete confirm for prod missing: \{confirm}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "y")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            !@fs.exists("\{root}/.mpost/env/prod.json")
          }) {
          fail("prod.json was not deleted")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        // 5. 删除 active 的 dev：文件消失且 active_env 被清空
        ws_send(pty, "v")
        ignore(ws_read_plain(pty, "Environments"))
        ignore(ws_drain(pty))
        ws_send(pty, "d")
        let confirm_dev = ws_read_plain(pty, "y delete")
        if !confirm_dev.contains("y delete") {
          fail("delete confirm for dev missing: \{confirm_dev}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "y")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            !@fs.exists("\{root}/.mpost/env/dev.json") &&
            !@fs.read_file("\{root}/.mpost/workspace.json")
            .text()
            .contains("\"active_env\"")
          }) {
          fail("dev.json or active_env was not cleared")
        }
        @async.sleep(150)
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
}

///|
/// 单请求设置内联编辑（`s` 进入 req 页 settings 标签）：`j` 移到 `verify_tls` /
/// `follow_redirects`，`Space` 切换成 false，`Ctrl+S` 写回该请求文件的
/// `x-mpost-settings`，workspace.json 的 settings 不被改动。
async test "ws: settings 标签 s 内联切换当前请求 verify_tls / follow_redirects 并落盘" {
  let app = build_ws_app()
  let root = @fs.tmpdir(prefix="mpostwsbool")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  @async.with_timeout(30000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        // Tab 焦点切 Request，]]] 切 Settings 标签，i 进入就地 Settings 编辑
        ws_send(pty, "\u{9}]]]i")
        let screen = ws_read_plain(pty, "(editing)")
        if !screen.contains("(editing)") || !screen.contains("Settings") {
          fail("inline request settings tab missing: \{screen}")
        }
        // Settings 标签已聚焦 SettingTimeout；三次向下到 verify_tls，空格切 false；
        // 再下一次到 follow_redirects，空格切 false，Ctrl+S 保存
        ws_send(pty, "\u{1b}[B\u{1b}[B\u{1b}[B")
        ws_send(pty, " ")
        ws_send(pty, "\u{1b}[B")
        ws_send(pty, " ")
        ws_send(pty, "\u{13}")
        if !wait_until(async fn() {
            ignore(ws_drain(pty))
            let path = "\{root}/.mpost/requests/req-planted0000000a.json"
            @fs.exists(path) &&
            @fs.read_file(path).text().contains("\"verify_tls\": false") &&
            @fs.read_file(path).text().contains("\"follow_redirects\": false")
          }) {
          fail("inline request settings were not saved to request file")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
  let text = @fs.read_file("\{root}/.mpost/requests/req-planted0000000a.json").text()
  guard @json.parse(text[:]) is Object(m) else {
    fail("request json is not an object: \{text}")
  }
  guard m.get("request") is Some(Object(request)) else {
    fail("request object missing: \{text}")
  }
  guard request.get("x-mpost-settings") is Some(Object(settings)) else {
    fail("x-mpost-settings section missing: \{text}")
  }
  if settings.get("verify_tls") != Some(Json::boolean(false)) {
    fail("verify_tls=false not written: \{text}")
  }
  if settings.get("follow_redirects") != Some(Json::boolean(false)) {
    fail("follow_redirects=false not written: \{text}")
  }
  // 没动过的 timeout 不应被固化进请求（继续继承 workspace 默认）
  if settings.contains("timeout_ms") {
    fail("untouched timeout_ms was unexpectedly pinned: \{text}")
  }
  // workspace.json 的全局 settings 不该被单请求设置改动
  let ws_text = @fs.read_file("\{root}/.mpost/workspace.json").text()
  guard @json.parse(ws_text[:]) is Object(ws) else {
    fail("workspace.json is not an object: \{ws_text}")
  }
  if ws.get("settings") is Some(Object(ws_settings)) &&
    ws_settings.contains("verify_tls") {
    fail("workspace settings were unexpectedly modified: \{ws_text}")
  }
}
