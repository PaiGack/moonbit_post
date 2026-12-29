///|
/// pty 单测：把 `cmd/mpost` 跑在一个真伪终端上，钉住 P2 的两条验收：
///
/// - 加载 collection → 选一条 → 按 Enter → 响应显示出来
/// - `q` 退出后终端干净（alt screen 退出幂等）
///
/// 伪终端由 mooncakes 上的 `moonbit-community/pty` 提供（native 走 `/dev/ptmx` +
/// fork，Windows 走 ConPTY），被测程序是 `moon build cmd/mpost` 产出的可执行文件。

///|
async fn pty_write(pty : @pty.Pty, text : String) -> Unit {
  pty.write(text) catch {
    _ => ()
  }
}

///|
/// 读输出直到出现 `expected`（3 秒超时）；返回读到的全部文本。
async fn pty_read_until(pty : @pty.Pty, expected : String) -> String {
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
async fn pty_drain(pty : @pty.Pty) -> String {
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
/// 当前是否跑在 Windows 的 ConPTY 上。
///
/// ConPTY 是「整屏重渲染」而不是字节管道（见 pty 库 docs/invariants.md）：
/// 它只回吐它认为画面变了的文本，没有视觉变化的 SGR（`\e[0m`）不会出现，
/// 增量重绘的脏段口径也和 Unix 不同。逐字节断言遇到它要退一步，
/// 改用文本或语义副作用钉住。
fn on_conpty() -> Bool {
  @async.platform is Windows
}

///|
/// 嵌套 `moon build cmd/mpost`，产物落在独立 target dir（不打扰主构建）。
async fn build_app() -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let (code, out) = @process.collect_stdout(
    "moon",
    ["build", "cmd/mpost", "--target", "native", "--target-dir", "_build/pty"],
    cwd~,
  )
  if code != 0 {
    fail("moon build cmd/mpost failed: \{out.text() catch { _ => "" }}")
  }
  "\{cwd}/_build/pty/native/debug/build/cmd/mpost/mpost.exe"
}

///|
/// `mpost <file>` 一次性入口不开工作区：pty 用例仍把 `$MPOST_WORKSPACE` 指到
/// `_build/` 下的独立目录，双保险别往仓库里写 `.mpost/`。
fn ws_env(port : Int32) -> Map[String, String] {
  let cwd = @env.current_dir().unwrap_or(".")
  { "MPOST_WORKSPACE": "\{cwd}/_build/pty_ws_\{port}" }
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
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      extra_env=ws_env(port),
      pty => {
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
          let first = pty_read_until(pty, "health")
          if !first.contains("health") {
            fail("first frame not drawn: \{first}")
          }
          // 光标挪到 health（第 3 行，唯一能直接连到环回端口的请求）再 Enter
          pty_write(pty, "\u{1b}[B\u{1b}[B")
          pty_write(pty, "\r")
          let after = pty_read_until(pty, "abc123")
          if !after.contains("abc123") {
            fail("response body not drawn: \{after}")
          }
          if !after.contains("200 OK") {
            fail("response status not drawn: \{after}")
          }
        })
      },
    )
  })
}

///|
/// 验收二：`q` 退出后终端干净 —— alt screen 退出序列一定发出来，且是幂等的。
async test "pty: q quits and restores the terminal" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      extra_env=ws_env(port),
      pty => {
        let first = pty_read_until(pty, "health")
        if !first.contains("health") {
          fail("first frame not drawn: \{first}")
        }
        // 进 alt screen、开鼠标跟踪
        // ConPTY 不转发「进 alternate screen」那一串：它自己切缓冲并把整屏重画
        // 吐给客户端（退出时的 `1049l` 反而会转发），所以这条字节断言只在 Unix 上钉。
        if !on_conpty() && !first.contains("\u{1b}[?1049h") {
          fail("did not enter the alternate screen: \{first}")
        }
        // 键盘协议：只推 kitty 的 disambiguate（flags=1），退出时弹出。
        if !on_conpty() && !first.contains("\u{1b}[>1u") {
          fail("did not request the kitty keyboard protocol: \{first}")
        }
        pty_write(pty, "q")
        let rest = pty_drain(pty)
        if !on_conpty() && !rest.contains("\u{1b}[<1u") {
          fail("did not pop the kitty keyboard protocol flags: \{rest}")
        }
        // 退出序列：复位样式 → 显示光标 → 离开 alternate screen
        if !rest.contains("\u{1b}[?1049l") {
          fail("did not leave the alternate screen: \{rest}")
        }
        if !rest.contains("\u{1b}[?25h") {
          fail("cursor was not restored: \{rest}")
        }
        // `\e[0m`（复位样式）只在 Unix 上断言：Windows 的 ConPTY 是整屏重渲染，
        // 只回吐「画面变了」的文本，纯 SGR 复位没有视觉变化，字节不会出现。
        if !on_conpty() && !rest.contains("\u{1b}[0m") {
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
      },
    )
  })
}

///|
/// 起一个跑在 pty 上的 app（collection 指向本地环回），等首帧画出 `health`
/// 后把 `@pty.Pty` 交给 `body`；`body` 返回后 pty 连同子进程一起收掉。
async fn with_app(port : Int32, body : async (@pty.Pty) -> Unit) -> Unit {
  let app = build_app()
  let collection = write_temp_collection(port)
  @pty.with_pty(app, [collection], rows=40, cols=120, extra_env=ws_env(port), pty => {
    let first = pty_read_until(pty, "health")
    if !first.contains("health") {
      fail("first frame not drawn: \{first}")
    }
    body(pty)
  })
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
  @async.with_timeout(20000, () => {
    with_app(server.addr.port(), pty => {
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
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\r")
        let first = pty_read_until(pty, "hit1")
        if !first.contains("hit1") {
          fail("arrow keys + enter did not send the request: \{first}")
        }
        // 右键点 auth 文件夹那一行（终端 1 起：col 2, row 3）→ 折叠
        pty_write(pty, "\u{1b}[<2;2;3M")
        // 折叠后列表是 auth / health 两行：左键点第 2 行（row 4）落光标，再 Enter
        pty_write(pty, "\u{1b}[<0;2;4M")
        pty_write(pty, "\r")
        let second = pty_read_until(pty, "hit2")
        if !second.contains("hit2") {
          fail(
            "mouse fold + click + enter did not send the second request: \{second}",
          )
        }
      })
    })
  })
}

///|
/// P3 鼠标点击：左键点详情面板的行 → 落详情光标；
/// 右键点详情行的 JSON 节点 → 折叠（`+ ` 标记 + `...`），再点一次展开。
///
/// 同样是**语义副作用**钉住（增量重绘只吐变了的格子）：
/// - 左键点第 12 行（`"alpha": {`）→ 光标落到该行；按 `Space` 折叠的正是它
///   （出现 `{ ... }`），再按一次展开（`"beta"` 回来）
/// - 右键点 JSON 根节点那行（第 11 行）→ 出现 `+ ` 与 `...`
/// - 再右键一次 → 出现 `-` 与 `"beta"`
///
/// 光标用「空格折叠谁」这条语义链钉住，不去比对 SGR 字节（`\e[1m> `）：
/// Windows 的 ConPTY 是整屏重渲染，只回吐它认为画面变了的文本，纯样式几字节
/// 根本不发，Unix 与 Windows 上同一份断言只能立在一处。
///
/// 行号来自 40x120 下的固定布局：左栏 22 列，请求区固定 13 行，
/// `── response ───` 在终端第 8 行，状态行第 9 行，标签行第 10 行，
/// 横线第 11 行，JSON 根 `{` 在第 12 行，`"alpha": {` 在第 13 行。
async test "pty: mouse clicks move the detail cursor and fold JSON" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(20000, () => {
    with_app(server.addr.port(), pty => {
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
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\r")
        let drawn = pty_read_until(pty, "\"alpha\"")
        if !drawn.contains("\"alpha\"") {
          fail("JSON response was not drawn: \{drawn}")
        }
        // 左键点响应第 13 行（`"alpha": {` 那行）→ 落光标并直接折叠 `"alpha"`，
        // 再按 `l`（Expand）展开回来，验证鼠标点击折叠与键盘展开都能正常工作。
        let _ = pty_drain(pty)
        pty_write(pty, "\u{1b}[<0;63;13M")
        let clicked = pty_read_until(pty, "...")
        if !clicked.contains("...") {
          fail("left click did not fold the JSON node: \{clicked}")
        }
        pty_write(pty, "l")
        let reopened = pty_read_until(pty, "\"beta\"")
        if !reopened.contains("\"beta\"") {
          fail("l did not unfold the JSON node: \{reopened}")
        }

        // 右键点第 12 行的 JSON 根节点 → 折叠成 `+ { ... }`
        pty_write(pty, "\u{1b}[<2;63;12M")
        let folded = pty_read_until(pty, "...")
        if !folded.contains("+") || !folded.contains("...") {
          fail("right click did not fold the JSON node: \{folded}")
        }
        // 再右键一次 → 展开回来
        pty_write(pty, "\u{1b}[<2;63;12M")
        let unfolded = pty_read_until(pty, "\"beta\"")
        if !unfolded.contains("\"beta\"") {
          fail("right click again did not unfold the JSON node: \{unfolded}")
        }
      })
    })
  })
}

///|
/// 单独的 `ESC`（0x1b，不带后续字节）弹出退出确认；再按 `Esc` 取消，按 `y` 才退出并还原终端。
async test "pty: bare esc asks for confirmation before quitting" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(20000, () => {
    with_app(server.addr.port(), pty => {
      pty_write(pty, "\u{1b}")
      let prompt = pty_read_until(pty, "[cancel]")
      if !prompt.contains("[cancel]") || prompt.contains("\u{1b}[?1049l") {
        fail("esc should open quit confirm without quitting: \{prompt}")
      }
      // 再按 Esc 取消，不退出
      pty_write(pty, "\u{1b}")
      let cancelled = pty_read_until(pty, "keys")
      if !cancelled.contains("keys") || cancelled.contains("\u{1b}[?1049l") {
        fail("second esc should cancel quit confirm: \{cancelled}")
      }
      // 再按 Esc 弹确认，按方向键右键切到 [quit] 再按 Enter 退出
      pty_write(pty, "\u{1b}")
      ignore(pty_read_until(pty, "[cancel]"))
      pty_write(pty, "\u{1b}[C")
      let selected = pty_read_until(pty, "[quit]")
      if !selected.contains("[quit]") {
        fail("right arrow did not select quit: \{selected}")
      }
      pty_write(pty, "\r")
      let rest = pty_drain(pty)
      if !rest.contains("\u{1b}[?1049l") {
        fail("enter on [quit] did not quit the app: \{rest}")
      }
    })
  })
}

///|
/// P3 验收：pty 里跑 —— `?` 帮助浮层、`r` 切响应视图、`e` 编辑请求、`/` 过滤。
///
/// 用**语义副作用**钉住（增量重绘只吐变了的格子，没法比对整屏文本）：
/// - `?` 打开帮助（画面上出现 `keys` 面板）
/// - `r` 切到 headers 视图（出现 `Content-Type` 那行）
/// - `/health` 过滤后 `Enter` → 只发 health 那条 GET
/// - `i` 进编辑模式 → 改 url → `Esc` 保存并退出 → `Enter` 发送 → 服务端收到改过的路径
async test "pty: p3 keys drive help, view switch, filter and edit" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let paths : Array[String] = []
  @async.with_timeout(25000, () => {
    with_app(server.addr.port(), pty => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          for ;; {
            let (conn, _addr) = server.accept() catch { _ => break }
            let request = read_http_request(conn)
            let path = first_line_of(request)
            paths.push(path)
            let body = if path.contains("/edited") {
              "edited-ok"
            } else {
              "hello"
            }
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
        pty_write(pty, "?")
        let help = pty_read_until(pty, "close")
        if !help.contains("close") {
          fail("help overlay was not drawn: \{help}")
        }
        pty_write(pty, "?")
        // `/` 过滤到 health，Enter 收起输入框，再 Enter 发出去
        pty_write(pty, "/")
        pty_write(pty, "health")
        pty_write(pty, "\r")
        pty_write(pty, "\r")
        let filtered = pty_read_until(pty, "hello")
        if !filtered.contains("hello") {
          fail("filter + enter did not send the health request: \{filtered}")
        }
        // `r` 切到 headers 视图：body 视图里没有 `Content-Length` 这一行
        // （增量重绘只吐变了的格子，别比对整句 `[view: headers]`）
        pty_write(pty, "r")
        let switched = pty_read_until(pty, "Content-Length")
        if !switched.contains("Content-Length") {
          fail("r did not switch the response view: \{switched}")
        }
        // `i` 进编辑模式（右栏就地变表单），把 url 改成 /edited 再 `Esc` 保存退出
        // 命令带里只有编辑态才显示 `[edit]`，用它当标记。
        pty_write(pty, "i")
        let editor = pty_read_until(pty, "[edit]")
        if !editor.contains("[edit]") {
          fail("i did not open the editor: \{editor}")
        }
        // 光标默认在 uri 字段末尾：退格删掉 `/health` 再敲 `/edited`
        for i = 0; i < 7; i = i + 1 {
          pty_write(pty, "\u{7f}")
        }
        pty_write(pty, "/edited")
        // `Esc` = 保存并退出编辑模式（#53），退出后 `Enter` 就是发送
        pty_write(pty, "\u{1b}")
        let saved = pty_read_until(pty, "draft saved")
        if !saved.contains("draft saved") {
          fail("esc did not commit the edit: \{saved}")
        }
        // `rrr` 转一圈回到 body 视图（Body → Headers → Raw → Timeline → Body，此时在 Headers 上）
        pty_write(pty, "rrr")
        let _ = pty_drain(pty)
        pty_write(pty, "\r")
        let sent = pty_read_until(pty, "edited-ok")
        if !sent.contains("edited-ok") {
          fail("enter after edit did not send: \{sent}")
        }
        let _ = pty_drain(pty)
      })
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

///|
/// #40 验收：`1` / `2` 切焦点后键位作用域跟着换。
///
/// 一次性入口（`mpost <file>`）同样走这套焦点键。用**语义副作用**钉住
/// （增量重绘只吐变了的格子，整句文本会被拆开）：
///
/// - `3` 之后 `↓` 移的是响应区光标：按 1 下落进 JSON 的 `"alpha": {` 那行，
///   `h` 折叠出 `...`（焦点还在树上时 `↓` 只会改选中的请求，`...` 不出现）
/// - `1` 之后 `k` 移的是树上光标：选中项换回 auth 文件夹 → `k` 到 login
///   （POST），`Enter` 发出去的请求行就是 `POST /auth/login`
async test "pty: 1 and 2 switch panel focus and the key scope follows" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let sent : Array[String] = []
  @async.with_timeout(25000, () => {
    with_app(server.addr.port(), pty => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          for ;; {
            let (conn, _addr) = server.accept() catch { _ => break }
            let request = read_http_request(conn)
            sent.push(first_line_of(request))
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
        // 光标落到 health（第 3 行）并 Enter 发出去：JSON 响应画出来
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\r")
        let drawn = pty_read_until(pty, "\"alpha\"")
        if !drawn.contains("\"alpha\"") {
          fail("JSON response was not drawn: \{drawn}")
        }
        let _ = pty_drain(pty)
        // `3` 焦点切到响应区：树上光标不动，响应光标从第 1 行起
        pty_write(pty, "3")
        // 响应光标从第 1 行（JSON 根 `- {`）起，按 1 下 `↓` 落到 `"alpha": {` 那行，`h` 折叠它
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "h")
        let folded = pty_read_until(pty, "...")
        if !folded.contains("...") {
          fail("3 did not focus the response pane: \{folded}")
        }
        let _ = pty_drain(pty)
        // `1` 回请求树：`k` 移的是树上光标 → 从 health 抬到 login（POST）
        pty_write(pty, "1")
        pty_write(pty, "k")
        let _ = pty_drain(pty)
        pty_write(pty, "\r")
        let mut posted = false
        for i = 0; i < 200; i = i + 1 {
          ignore(i)
          if sent.length() >= 2 && sent[1].contains("POST /auth/login") {
            posted = true
            break
          }
          @async.sleep(50)
        }
        if !posted {
          fail("1 did not bring focus back to the tree: \{sent.join(" | ")}")
        }
        let _ = pty_drain(pty)
        pty_write(pty, "q")
        let _ = pty_drain(pty)
      })
    })
  })
}

///|
/// `Ctrl+Enter`：走真实字节链路。kitty 的 disambiguate 模式把 `Ctrl+Enter`
/// 报成 `CSI 13;5u`，编辑态收到后应提交并把改过的请求发出去。
async test "pty: ctrl+enter commits and sends via kitty keyboard protocol" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let sent : Array[String] = []
  @async.with_timeout(20000, () => {
    with_app(server.addr.port(), pty => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          for ;; {
            let (conn, _addr) = server.accept() catch { _ => break }
            let request = read_http_request(conn)
            sent.push(first_line_of(request))
            let body = if request.contains("/win") {
              "win-sent"
            } else {
              "ctrl-sent"
            }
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
        // 光标从 auth 文件夹落到 health 请求，再 `i` 进编辑态
        // （光标默认在 uri 字段末尾），把路径改成 /health/ctrl
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "i")
        let editor = pty_read_until(pty, "[edit]")
        if !editor.contains("[edit]") {
          fail("i did not open the editor: \{editor}")
        }
        pty_write(pty, "/ctrl")
        // kitty disambiguate：Ctrl+Enter = CSI 13;5u
        pty_write(pty, "\u{1b}[13;5u")
        let after = pty_read_until(pty, "ctrl-sent")
        if !after.contains("ctrl-sent") {
          fail("ctrl+enter did not commit and send: \{after}")
        }
        // win32-input-mode：Ctrl+Enter 是 VK_RETURN(13) + 左 Ctrl(0x0008)。
        // ConPTY 的输入管道不接收手工注入的 win32 记录（那是宿主键盘事件
        // 转码后的输出方向），所以这条字节断言只在 Unix PTY 上钉；
        // Windows 侧由上面的 kitty CSI-u 端到端用例覆盖应用行为。
        if !on_conpty() {
          pty_write(pty, "i")
          let editor2 = pty_read_until(pty, "[edit]")
          if !editor2.contains("[edit]") {
            fail("second i did not open the editor: \{editor2}")
          }
          pty_write(pty, "/win")
          pty_write(pty, "\u{1b}[13;28;13;1;8;1_")
          let after2 = pty_read_until(pty, "win-sent")
          if !after2.contains("win-sent") {
            fail("win32 ctrl+enter did not commit and send: \{after2}")
          }
        }
        pty_write(pty, "q")
        let _ = pty_drain(pty)
      })
    })
  })
  let expected = if on_conpty() { 1 } else { 2 }
  if sent.length() != expected || !sent[0].contains("GET /health/ctrl") {
    fail("server did not receive the edited requests: \{sent.join(" | ")}")
  }
  if !on_conpty() && !sent[1].contains("GET /health/ctrl/win") {
    fail("server did not receive the win32 edited request: \{sent[1]}")
  }
}

///|
/// SSE 端到端：Enter 发出去，响应头里 `text/event-stream` → 事件逐条画出来，
/// 按 `x` 停流后流断掉（服务端看到的连接被关）。
///
/// 增量重绘只吐变了的格子，所以用**语义副作用**钉住：服务端一次写一条事件、
/// 中间停一下，客户端能看到两条事件的 `data` 内容，说明是真的增量读而不是读干。
async test "pty: sse streams events incrementally and x stops it" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let stopped : Ref[Bool] = Ref(false)
  @async.with_timeout(25000, () => {
    with_app(server.addr.port(), pty => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          let (conn, _addr) = server.accept() catch { _ => return }
          ignore(read_http_request(conn))
          conn.write(
            @utf8.encode(
              "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n\r\n",
            ),
          ) catch {
            _ => ()
          }
          conn.write(@utf8.encode("data: alpha\n\n")) catch {
            _ => ()
          }
          @async.sleep(120)
          conn.write(@utf8.encode("data: beta\n\n")) catch {
            _ => ()
          }
          // 之后不再发东西：等客户端按 `x` 把连接关掉（读到 0 / 出错都算关了）
          let buf = FixedArray::make(16, b'\x00')
          for ;; {
            let probe = @async.with_timeout_opt(500, () => {
              async fn read_once() -> Int32 {
                conn.read(buf, offset=0, max_len=16) catch {
                  _ => -1
                }
              }
              read_once()
            }) catch {
              _ => Some(-1)
            }
            match probe {
              Some(n) => if n <= 0 { break }
              None => ()
            }
          }
          stopped.val = true
          conn.close()
        })
        // 光标落到 health 再 Enter
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "\r")
        let drawn = pty_read_until(pty, "beta")
        if !drawn.contains("alpha") || !drawn.contains("beta") {
          fail("sse events were not drawn: \{drawn}")
        }
        if !drawn.contains("200 OK") {
          fail("sse status was not drawn: \{drawn}")
        }
        // `x` 停流
        pty_write(pty, "x")
        let after = pty_read_until(pty, "stopped")
        if !after.contains("stopped") {
          fail("x did not stop the stream: \{after}")
        }
        pty_write(pty, "q")
        let _ = pty_drain(pty)
      })
    })
  })
  if !stopped.val {
    fail("server did not see the stream connection closed after x")
  }
}

///|
/// 写一份指向本地环回 WS 端口的临时 collection（一条 ws 请求）。
async fn write_temp_ws_collection(port : Int32) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let path = "\{cwd}/_build/pty_ws_collection_\{port}.json"
  let text = "{\n" +
    "  \"info\": { \"name\": \"ws demo\" },\n" +
    "  \"item\": [\n" +
    "    { \"name\": \"socket\", \"request\": { \"method\": \"GET\", \"header\": [], \"url\": { \"raw\": \"ws://127.0.0.1:" +
    port.to_string() +
    "/ws\" }, \"x-mpost-ws\": { \"message\": \"ping\" } } }\n" +
    "  ]\n" +
    "}\n"
  @fs.write_file(path, text)
  path
}

///|
/// WS 端到端：pty 里跑 —— `Enter` 建连 → 服务端发一帧 → 消息日志画出来 →
/// `Enter` 把发送输入行的内容发出去（服务端收到）→ `x` 断开。
async test "pty: ws connects, logs messages and sends the input line" {
  let server = @core_http.Server(@core_socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.local_addr().port.to_int()
  let received : Ref[String] = Ref("")
  @async.with_timeout(25000, () => {
    let app = build_app()
    let collection = write_temp_ws_collection(port)
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      extra_env=ws_env(port),
      pty => {
        let first = pty_read_until(pty, "socket")
        if !first.contains("socket") {
          fail("first frame not drawn: \{first}")
        }
        @async.with_task_group(group => {
          group.spawn_bg(no_wait=true) <| async fn() {
            let conn = server.accept() catch { _ => return }
            defer conn.close()
            let request = conn.read_request()
            let ws = @core_websocket.from_http_server(request, conn) catch {
              _ => return
            }
            ws.send_text("hello from server")
            // 一直收，直到客户端按 `x` 把连接关掉（`recv` 报错退出）
            for ;; {
              let msg = ws.recv() catch { _ => break }
              let text = @utf8.decode_lossy(msg.read_all() catch { _ => b"" })
              if received.val == "" {
                received.val = text
              }
            }
          }
          // 回车建连
          pty_write(pty, "\r")
          // 增量重绘按格子下发，正文会被光标序列拆开：用连续的那一行标题钉
          let drawn = pty_read_until(pty, "↓ #1")
          if !drawn.contains("↓ #1  text") {
            fail("ws message log was not drawn: \{drawn}")
          }
          if !drawn.contains("◍ ws") {
            fail("ws status line was not drawn: \{drawn}")
          }
          let full = drawn + pty_drain(pty)
          if !full.contains("hello") {
            fail("ws message body was not drawn: \{full}")
          }
          // 再回车：把发送输入行（`ping`）发出去
          pty_write(pty, "\r")
          let _ = pty_read_until(pty, "sent")
          // 等服务端把收到的内容记下来
          for _ in 0..<20 {
            if received.val != "" {
              break
            }
            @async.sleep(50)
          }
          // `x` 断开
          pty_write(pty, "x")
          let stopped = pty_read_until(pty, "stopped")
          if !stopped.contains("stopped") {
            fail("x did not stop the ws connection: \{stopped}")
          }
          pty_write(pty, "q")
          let _ = pty_drain(pty)
        })
      },
    )
  })
  if received.val != "ping" {
    fail("server did not receive the ws message: \{received.val}")
  }
}

///|
/// 窄屏单栏（45×24）：`1`/`2`/`3` 在树 / 请求 / 全屏响应间切换，发请求后切到 `3` 看全屏响应。
async test "pty: narrow single column switches views with 1/2/3" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(20000, () => {
    @pty.with_pty(app, [collection], rows=24, cols=45, extra_env=ws_env(port), pty => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          let (conn, _addr) = server.accept() catch { _ => return }
          defer conn.close()
          let _ = read_http_request(conn)
          let body = "{\"ok\":\"narrow\"}"
          let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
            body.length().to_string() +
            "\r\nConnection: close\r\n\r\n" +
            body
          conn.write(response) catch {
            _ => ()
          }
        })
        let first = pty_read_until(pty, "health")
        if !first.contains("health") {
          fail("narrow first frame not drawn: \{first}")
        }
        // 挪到 health 并按 2 切到请求视图
        pty_write(pty, "\u{1b}[B\u{1b}[B")
        pty_write(pty, "2")
        let req_view = pty_read_until(pty, "health")
        if !req_view.contains("GET") {
          fail("single-column request view not drawn: \{req_view}")
        }
        // Enter 发送，再按 3 切到全屏响应视图
        pty_write(pty, "\r")
        @async.sleep(200)
        pty_write(pty, "3")
        let resp_view = pty_read_until(pty, "narrow")
        if !resp_view.contains("narrow") {
          fail("single-column response view not drawn: \{resp_view}")
        }
        // 按 1 回到树视图，q 退出
        pty_write(pty, "1")
        let _ = pty_drain(pty)
        pty_write(pty, "q")
        let _ = pty_drain(pty)
      })
    })
  })
}

///|
/// `c` 展开/收起 curl 预览标签，`y` 复制 curl 命令并在状态栏提示。
async test "pty: c toggles curl tab and y copies curl command" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=30,
      cols=100,
      extra_env=ws_env(port),
      pty => {
        let first = pty_read_until(pty, "health")
        if !first.contains("health") {
          fail("first frame not drawn: \{first}")
        }
        // 选中 login（第 2 行）按 c 展开 curl 标签
        pty_write(pty, "\u{1b}[B")
        pty_write(pty, "c")
        let curl_out = pty_read_until(pty, "curl")
        if !curl_out.contains("curl") {
          fail("curl tab not drawn: \{curl_out}")
        }
        // 按 y 复制 curl 命令，状态栏显示 copied curl command
        pty_write(pty, "y")
        let copied = pty_read_until(pty, "copied curl command")
        if !copied.contains("copied curl command") {
          fail("copy status not drawn: \{copied}")
        }
        pty_write(pty, "q")
        let _ = pty_drain(pty)
      },
    )
  })
}
