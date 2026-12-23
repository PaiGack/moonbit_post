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
async fn write_temp_collection(port : Int32) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/pty_collection.json"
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
/// 每次按 Enter 服务端就收到一条请求，回一个带序号的响应体（`hit":N`）——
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
          let body = "{\"hit\":" + n.to_string() + "}"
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
      // 方向键下 ×2：光标从 auth 落到 health
      pty.write("\u{1b}[B")
      pty.write("\u{1b}[B")
      pty.write("\r")
      let first = pty.read_until("\"hit\":1")
      if !first.contains("\"hit\":1") {
        fail("arrow keys + enter did not send the request: \{first}")
      }
      // 右键点 auth 文件夹那一行（终端 1 起：col 2, row 3）→ 折叠
      pty.write("\u{1b}[<2;2;3M")
      // 折叠后列表是 auth / health 两行：左键点第 2 行（row 4）落光标，再 Enter
      pty.write("\u{1b}[<0;2;4M")
      pty.write("\r")
      let second = pty.read_until("\"hit\":2")
      if !second.contains("\"hit\":2") {
        fail(
          "mouse fold + click + enter did not send the second request: \{second}",
        )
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
