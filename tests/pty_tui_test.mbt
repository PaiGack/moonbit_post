///|
/// pty 单测：把 `cmd/main` 跑在一个真伪终端上，钉住 P2 的两条验收：
///
/// - 加载 collection → 选一条 → 按 Enter → 响应显示出来
/// - `q` 退出后终端干净（alt screen 退出幂等）
///
/// 伪终端由 `tests/pty_stub.c` 提供（open /dev/ptmx + fork + TIOCSCTTY），
/// 被测程序是 `moon build cmd/main` 产出的可执行文件。

///|
/// FFI：`mbt_pty_*` 在 `tests/pty_stub.c` 里。`PtyHandle` 是 C 指针，
/// 必须用 `#external` 声明成不透明类型，不能当 MoonBit struct 传。
#external
priv type PtyHandle

///|
#borrow(path, arg)
extern "C" fn mbt_pty_spawn(
  path : Bytes,
  arg : Bytes,
  rows : Int32,
  cols : Int32,
) -> PtyHandle = "mbt_pty_spawn"

///|
#borrow(handle)
extern "C" fn mbt_pty_take_input(handle : PtyHandle) -> Int32 = "mbt_pty_take_input"

///|
#borrow(handle)
extern "C" fn mbt_pty_take_output(handle : PtyHandle) -> Int32 = "mbt_pty_take_output"

///|
#borrow(handle)
extern "C" fn mbt_pty_error(handle : PtyHandle) -> Int32 = "mbt_pty_error"

///|
#owned(handle)
extern "C" fn mbt_pty_close(handle : PtyHandle) -> Unit = "mbt_pty_close"

///|
priv struct Pty {
  input : @raw_fd.RawFdStream
  output : @raw_fd.RawFdStream
  handle : PtyHandle
  mut closed : Bool
}

///|
async fn spawn_pty(path : String, arg : String) -> Pty {
  let handle = mbt_pty_spawn(@utf8.encode(path), @utf8.encode(arg), 40, 120)
  let error = mbt_pty_error(handle)
  if error != 0 {
    mbt_pty_close(handle)
    fail("pty spawn failed: errno \{error}")
  }
  let input = @raw_fd.RawFdStream(mbt_pty_take_input(handle))
  let output = @raw_fd.RawFdStream(mbt_pty_take_output(handle))
  { input, output, handle, closed: false, }
}

///|
fn Pty::close(self : Pty) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.input.close()
  self.output.close()
  mbt_pty_close(self.handle)
}

///|
async fn Pty::write(self : Pty, text : String) -> Unit {
  self.input.write(text) catch {
    _ => ()
  }
}

///|
/// 读输出直到出现 `expected`（3 秒超时）；返回读到的全部文本。
async fn Pty::read_until(self : Pty, expected : String) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(3000, () => self.output.read_some()) catch {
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
async fn Pty::drain(self : Pty) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(300, () => self.output.read_some()) catch {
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
/// 嵌套 `moon build cmd/main`，产物落在独立 target dir（不打扰主构建）。
async fn build_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    ["build", "cmd/main", "--target", "native", "--target-dir", "_build/pty"],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/main failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/pty/native/debug/build/cmd/main/main.exe"
}

///|
/// 写一份指向本地环回端口的临时 collection；返回路径。
///
/// 路径按端口隔离：每个用例的监听端口唯一，避免并发时互相覆盖
/// （覆盖会让 app 拿着别的用例的端口去连，落成 Connect / Io）。
async fn write_temp_collection(port : Int32) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/pty_collection_\{port}.json"
  let text = "{\n" +
    "  \"variable\": [{ \"key\": \"baseUrl\", \"value\": \"http://127.0.0.1:" +
    port.to_string() +
    "\" }],\n" +
    "  \"info\": { \"name\": \"pty demo\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"auth\", \"item\": [\n" +
    "      { \"name\": \"login\", \"request\": { \"method\": \"POST\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/auth/login\" } } }\n" +
    "    ] },\n" +
    "    { \"name\": \"health\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"{{baseUrl}}/health\" } } }\n" +
    "  ]\n" +
    "}\n"
  @fs.write_file(path, text)
  path
}

///|
/// 读一条 HTTP 请求（读到 header 结束为止）。
async fn read_http_request(conn : @socket.Tcp) -> String {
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
/// 验收一：pty 里跑 —— 加载 collection → 按 Enter 发出去 → 响应显示出来。
async test "pty: enter sends the request and the response shows up" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  let pty = spawn_pty(app, collection)
  defer pty.close()
  @async.with_timeout(20000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        let (conn, _addr) = server.accept() catch { _ => return }
        defer conn.close()
        let request = read_http_request(conn)
        let body = "{\"token\":\"abc123\"}"
        let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
          body.length().to_string() +
          "\r\nConnection: close\r\n\r\n" +
          body
        conn.write(response) catch {
          _ => ()
        }
        let _ = request
      })
      // 首帧：请求树画出来
      let first = pty.read_until("health")
      if !first.contains("health") {
        fail("first frame not drawn: \{first}")
      }
      // 光标挪到 health（第 3 行，唯一能直接连到环回端口的请求）再 Enter
      pty.write("\u{1b}[B\u{1b}[B")
      pty.write("\r")
      let after = pty.read_until("abc123")
      if !after.contains("abc123") {
        fail("response body not drawn: \{after}")
      }
      if !after.contains("200 OK") {
        fail("response status not drawn: \{after}")
      }
    })
  })
}

///|
/// 验收二：`q` 退出后终端干净 —— alt screen 退出序列一定发出来，且是幂等的。
async test "pty: q quits and restores the terminal" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let collection = write_temp_collection(server.addr.port())
  let pty = spawn_pty(app, collection)
  defer pty.close()
  @async.with_timeout(20000, () => {
    let first = pty.read_until("health")
    if !first.contains("health") {
      fail("first frame not drawn: \{first}")
    }
    // 进 alt screen、开鼠标跟踪
    if !first.contains("\u{1b}[?1049h") {
      fail("did not enter the alternate screen: \{first}")
    }
    pty.write("q")
    let rest = pty.drain()
    // 退出序列：复位样式 → 显示光标 → 离开 alternate screen
    if !rest.contains("\u{1b}[?1049l") {
      fail("did not leave the alternate screen: \{rest}")
    }
    if !rest.contains("\u{1b}[?25h") {
      fail("cursor was not restored: \{rest}")
    }
    if !rest.contains("\u{1b}[0m") {
      fail("style was not reset: \{rest}")
    }
    // 关鼠标排在离开 alt screen 之前
    let off = rest.find("\u{1b}[?1002l")
    let leave = rest.find("\u{1b}[?1049l")
    if off is Some(off) && leave is Some(leave) {
      if off > leave {
        fail("mouse tracking was disabled after leaving the alt screen")
      }
    }
  })
}

///|
/// 起一个跑在 pty 上的 app（collection 指向本地环回），返回 pty。
async fn start_app(port : Int32) -> Pty {
  let app = build_app()
  let collection = write_temp_collection(port)
  let pty = spawn_pty(app, collection)
  let first = pty.read_until("health")
  if !first.contains("health") {
    pty.close()
    fail("first frame not drawn: \{first}")
  }
  pty
}

///|
/// 钉住 ESC 序列与鼠标事件路径（方案第五节 P2 验收第三条）。
///
/// 增量重绘只吐变了的格子，所以不比对「状态行文本」，而是用**语义副作用**钉住：
/// 每次按 Enter 服务端就收到一条请求，回一个带序号的纯文本响应体（`hitN`）——
/// 不用 JSON：P3 起 JSON 会按 token 着色，一行的字节流被拆成多段，没法整串比对；
/// 中间也不留空格：增量重绘只吐变了的格子，空格那一格没变就不会下发
/// 序号能到 N，就说明前面的按键序列真的走通了。
///
/// - `ESC [ B`（方向键下）×2 → 光标落到 health，Enter 发出第 1 条请求
/// - `ESC [ <2;2;3M`（右键点第 1 行的 auth 文件夹）→ 折叠，列表从 3 行变 2 行
/// - `ESC [ <0;2;4M`（左键点折叠后的第 2 行 health）→ 落光标，Enter 发出第 2 条
async test "pty: esc sequences and mouse events drive the list" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let hits : Ref[Int32] = Ref(0)
  let pty = start_app(server.addr.port())
  defer pty.close()
  @async.with_timeout(20000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          let (conn, _addr) = server.accept() catch { _ => break }
          ignore(read_http_request(conn))
          let n = hits.val + 1
          hits.val = n
          let body = "hit" + n.to_string()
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
      // 方向键下 ×2：光标从 auth 落到 health
      pty.write("\u{1b}[B")
      pty.write("\u{1b}[B")
      pty.write("\r")
      let first = pty.read_until("hit1")
      if !first.contains("hit1") {
        fail("arrow keys + enter did not send the request: \{first}")
      }
      // 右键点 auth 文件夹那一行（终端 1 起：col 2, row 3）→ 折叠
      pty.write("\u{1b}[<2;2;3M")
      // 折叠后列表是 auth / health 两行：左键点第 2 行（row 4）落光标，再 Enter
      pty.write("\u{1b}[<0;2;4M")
      pty.write("\r")
      let second = pty.read_until("hit2")
      if !second.contains("hit2") {
        fail(
          "mouse fold + click + enter did not send the second request: \{second}",
        )
      }
    })
  })
}

///|
/// P3 鼠标点击：左键点详情面板的行 → 落详情光标（该行出现 `>` 标记）；
/// 右键点详情行的 JSON 节点 → 折叠（`+ ` 标记 + `...`），再点一次展开。
///
/// 同样是**语义副作用**钉住（增量重绘只吐变了的格子）：
/// - 左键点第 12 行 → 该行出现 `> ` 且请求树那行的 `>` 退成 `:`
/// - 右键点 JSON 根节点那行（第 11 行）→ 出现 `+ ` 与 `...`
/// - 再右键一次 → 出现 `-` 与 `"beta"`
///
/// 行号来自 40x120 下的固定布局：详情内容区从终端第 3 行起，
/// 请求区 5 行 + `--- response ---` + 视图提示 + 状态行 + 空行后，
/// 第 11 行是 JSON 根 `{`，第 12 行是它的第一个子行。
async test "pty: mouse clicks move the detail cursor and fold JSON" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let pty = start_app(server.addr.port())
  defer pty.close()
  @async.with_timeout(20000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          let (conn, _addr) = server.accept() catch { _ => break }
          ignore(read_http_request(conn))
          let body = "{\"alpha\":{\"beta\":1}}"
          let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
            body.length().to_string() +
            "\r\nConnection: close\r\n\r\n" +
            body
          conn.write(response) catch {
            _ => ()
          }
          conn.close()
        }
      })
      // 方向键下 ×2 落到 health，Enter 发出去，JSON 响应画出来
      pty.write("\u{1b}[B")
      pty.write("\u{1b}[B")
      pty.write("\r")
      let drawn = pty.read_until("\"alpha\"")
      if !drawn.contains("\"alpha\"") {
        fail("JSON response was not drawn: \{drawn}")
      }
      // 左键点详情第 12 行（`"alpha": {` 那行）→ 详情光标落过去。
      // 详情光标行的 `> ` 带加粗样式（列表的 `>` 没有），用带样式的序列认出它，
      // 免得撞上第一帧里列表行的 `>`。
      let _ = pty.drain()
      pty.write("\u{1b}[<0;63;12M")
      let clicked = pty.read_until("\u{1b}[1m> ")
      if !clicked.contains("\u{1b}[1m> ") {
        fail("left click did not move the detail cursor: \{clicked}")
      }

      // 右键点第 11 行的 JSON 根节点 → 折叠成 `+ { ... }`
      pty.write("\u{1b}[<2;63;11M")
      let folded = pty.read_until("...")
      if !folded.contains("+") || !folded.contains("...") {
        fail("right click did not fold the JSON node: \{folded}")
      }
      // 再右键一次 → 展开回来
      pty.write("\u{1b}[<2;63;11M")
      let unfolded = pty.read_until("\"beta\"")
      if !unfolded.contains("\"beta\"") {
        fail("right click again did not unfold the JSON node: \{unfolded}")
      }
    })
  })
}

///|
/// 单独的 `ESC`（0x1b，不带后续字节）也退出，且退出后终端还原。
async test "pty: bare esc quits the app" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let pty = start_app(server.addr.port())
  defer pty.close()
  @async.with_timeout(20000, () => {
    pty.write("\u{1b}")
    let rest = pty.drain()
    if !rest.contains("\u{1b}[?1049l") {
      fail("esc did not quit the app: \{rest}")
    }
  })
}

///|
/// P3 验收：pty 里跑 —— `?` 帮助浮层、`s` 切响应视图、`e` 编辑请求、`/` 过滤。
///
/// 用**语义副作用**钉住（增量重绘只吐变了的格子，没法比对整屏文本）：
/// - `?` 打开帮助（画面上出现 `keys` 面板）
/// - `s` 切到 headers 视图（出现 `Content-Type` 那行）
/// - `/health` 过滤后 `Enter` → 只发 health 那条 GET
/// - `e` + `Ctrl+S` 改过 url 再发 → 服务端收到的是改过的路径
async test "pty: p3 keys drive help, view switch, filter and edit" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let paths : Array[String] = []
  let pty = start_app(server.addr.port())
  defer pty.close()
  @async.with_timeout(25000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          let (conn, _addr) = server.accept() catch { _ => break }
          let request = read_http_request(conn)
          paths.push(first_line_of(request))
          let body = "hello"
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
      // `?` 帮助浮层
      pty.write("?")
      let help = pty.read_until("ctrl+space")
      if !help.contains("ctrl+space") {
        fail("help overlay was not drawn: \{help}")
      }
      pty.write("?")
      // `/` 过滤到 health，Enter 收起输入框，再 Enter 发出去
      pty.write("/")
      pty.write("health")
      pty.write("\r")
      pty.write("\r")
      let filtered = pty.read_until("hello")
      if !filtered.contains("hello") {
        fail("filter + enter did not send the health request: \{filtered}")
      }
      // `s` 切到 headers 视图：body 视图里没有 `Content-Length` 这一行
      // （增量重绘只吐变了的格子，别比对整句 `[view: headers]`）
      pty.write("s")
      let switched = pty.read_until("Content-Length")
      if !switched.contains("Content-Length") {
        fail("s did not switch the response view: \{switched}")
      }
      // `e` 打开编辑器，把 url 改成 /edited 再 Ctrl+S
      pty.write("e")
      let editor = pty.read_until("edit request")
      if !editor.contains("edit request") {
        fail("e did not open the editor: \{editor}")
      }
      // 光标默认在 url 字段末尾：退格删掉 `/health` 再敲 `/edited`
      for i = 0; i < 7; i = i + 1 {
        pty.write("\u{7f}")
      }
      pty.write("/edited")
      pty.write("\u{13}")
      let saved = pty.read_until("/edited")
      if !saved.contains("/edited") {
        fail("ctrl+s did not save the draft: \{saved}")
      }
      // `ss` 转一圈回到 body 视图（此时还在 headers 视图上）
      pty.write("ss")
      pty.write("\r")
      let sent = pty.read_until("hello")
      if !sent.contains("hello") {
        fail("enter after edit did not send: \{sent}")
      }
      let _ = pty.drain()
    })
  })
  // 服务端收到两条请求：过滤后发的 GET /health，以及编辑后发的 GET /edited
  if paths.length() != 2 {
    fail("expected 2 requests on the server, got \{paths.join(" | ")}")
  }
  if !paths[0].contains("GET /health") {
    fail("filtered enter sent the wrong path: \{paths[0]}")
  }
  if !paths[1].contains("GET /edited") {
    fail("edited request was not sent: \{paths[1]}")
  }
}

///|
/// 取 HTTP 请求的第一行（`GET /health HTTP/1.1`）。
fn first_line_of(request : String) -> String {
  match request.find("\r\n") {
    Some(index) => request[:index].to_owned()
    None => request
  }
}
