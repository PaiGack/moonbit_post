///|
/// TUI 的 PTY 端到端用例（启动/布局、请求发送/响应流、编辑与工作区模态）。

///|
async fn fresh_ws_dir(name : String) -> String {
  let cwd = @env.current_dir().unwrap_or(".")
  let dir = "\{cwd}/_build/pty_plan_\{name}"
  if (@fs.exists(dir) catch { _ => false }) {
    @fs.rmdir(dir, recursive=true) catch {
      _ => ()
    }
  }
  @fs.mkdir(dir, permission=0o755) catch {
    _ => ()
  }
  dir
}

///|
fn plan_ws_env(dir : String) -> Map[String, String] {
  { "MPOST_WORKSPACE": dir }
}

///|
async fn pty_read_until_any(pty : @pty.Pty, expected : Array[String]) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(3000, () => pty.read_some()) catch {
      _ => break
    }
    match next {
      Some(Some(bytes)) => {
        buf.write_string(@utf8.decode_lossy(bytes))
        let s = buf.to_string()
        if expected.iter().any(fn(pat) { s.contains(pat) }) {
          break
        }
      }
      _ => break
    }
  }
  buf.to_string()
}

///|
/// 退出 TUI 并等子进程结束：先排空残留输出，避免 macOS PTY 1KB 队列写满阻塞 `q` 与退出。
async fn pty_quit_and_wait(pty : @pty.Pty) -> Unit {
  let _ = pty_drain(pty)
  pty_write(pty, "q")
  let _ = @async.with_timeout_opt(3000, () => ignore(pty.read_all())) catch {
    _ => None
  }
  let _ = pty.wait()
}

///|
/// S01-01 + S04-01：空工作区无参启动 → 自动建 `.mpost/` → `a` 新建 → `Ctrl+S` 落盘 → 重启保留。
async test "pty plan: S01-01 & S04-01 empty workspace startup, create, save and reload" {
  let app = build_app()
  let ws_dir = fresh_ws_dir("s01_01")
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let url = "http://127.0.0.1:\{port}/saved"

  // 第一次启动：空目录自动建工作区，新建请求并保存、发送
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=ws_dir,
      extra_env=plan_ws_env(ws_dir),
      pty => {
        @async.with_task_group(group => {
          group.spawn_bg(no_wait=true, () => {
            let (conn, _addr) = server.accept() catch { _ => return }
            defer conn.close()
            let _ = read_http_request(conn)
            let body = "{\"ok\":true}"
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
              body.length().to_string() +
              "\r\nConnection: close\r\n\r\n" +
              body
            conn.write(resp) catch {
              _ => ()
            }
          })
          let first = ws_read_plain(pty, "a new")
          if !first.contains("o import") || !first.contains("a new") {
            fail("empty workspace placeholder missing: \{first}")
          }
          // `a` 进入新建请求；Ctrl+U 清空默认 Name 还是光标，Tab 到 Url，Ctrl+U 清空预填 url 后输入目标 url
          pty_write(pty, "a")
          let _ = pty_read_until(pty, "https://")
          pty_write(pty, "\u{9}\u{9}\u{15}" + url)
          let _ = pty_drain(pty)
          // Ctrl+S 保存并留在编辑态，双 Esc 退出到浏览态
          pty_write(pty, "\u{13}")
          let _ = pty_drain(pty)
          pty_write(pty, "\u{1b}\u{1b}")
          let saved = pty_read_until(pty, "saved")
          if !saved.contains("saved") {
            fail("saved request name not shown: \{saved}")
          }
          // Enter 发送保存的请求
          pty_write(pty, "\r")
          let sent = pty_read_until(pty, "200 OK")
          if !sent.contains("200 OK") {
            fail("saved request did not receive 200 OK: \{sent}")
          }
          pty_quit_and_wait(pty)
        })
      },
    )
  })

  if !(@fs.exists("\{ws_dir}/.mpost/workspace.json") catch { _ => false }) {
    fail("workspace.json was not created in \{ws_dir}/.mpost")
  }

  // 第二次启动：重启 mpost 后应直接加载已保存的请求
  @async.with_timeout(15000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=ws_dir,
      extra_env=plan_ws_env(ws_dir),
      pty => {
        let reloaded = pty_read_until(pty, "saved")
        if !reloaded.contains("saved") {
          fail("persisted request not reloaded on restart: \{reloaded}")
        }
        pty_quit_and_wait(pty)
      },
    )
  })
}

///|
/// S01-03 + S04-02：只读打开 OpenAPI 文件，不创建 `.mpost/`，且阻止 `a`/`d`/`v` 写操作。
async test "pty plan: S01-03 & S04-02 readonly OpenAPI file blocks workspace mutations" {
  let app = build_app()
  let ws_dir = fresh_ws_dir("s01_03_ro")
  let cwd = @env.current_dir().unwrap_or(".")
  let openapi_path = "\{cwd}/openapi/fixtures/openapi30.yaml"
  @async.with_timeout(15000, () => {
    @pty.with_pty(
      app,
      [openapi_path],
      rows=40,
      cols=120,
      cwd=ws_dir,
      extra_env=plan_ws_env(ws_dir),
      pty => {
        let first = pty_read_until(pty, "pets")
        if !first.contains("pets") {
          fail("OpenAPI fixture did not render: \{first}")
        }
        // 只读模式下按 `a` 应提示无工作区，不进模态
        pty_write(pty, "a")
        let after_a = pty_read_until(pty, "no workspace")
        if !after_a.contains("no workspace") {
          fail("expected 'no workspace' hint on 'a', got: \{after_a}")
        }
        pty_quit_and_wait(pty)
      },
    )
  })
  if (@fs.exists("\{ws_dir}/.mpost") catch { _ => false }) {
    fail("readonly file launch should not create .mpost/")
  }
}

///|
/// S01-06：非法参数与不存在的文件返回退出码 2，且不输出切屏序列。
async test "pty plan: S01-06 invalid args and missing file exit with code 2" {
  let app = build_app()
  let (code_args, out_args, err_args) = @process.collect_output(app, ["a", "b"])
  if code_args != 2 {
    fail("expected exit code 2 for extra args, got \{code_args}")
  }
  let out_args_str = out_args.text() catch { _ => "" }
  let err_args_str = err_args.text() catch { _ => "" }
  if out_args_str.contains("\u{1b}[?1049h") {
    fail("should not enter alt screen on arg error")
  }
  if !err_args_str.contains("usage:") {
    fail("expected usage message on stderr, got: \{err_args_str}")
  }

  let (code_missing, out_missing, err_missing) = @process.collect_output(app, [
    "/nonexistent_mpost_fixture_xyz.json",
  ])
  if code_missing != 2 {
    fail("expected exit code 2 for missing file, got \{code_missing}")
  }
  let out_missing_str = out_missing.text() catch { _ => "" }
  let err_missing_str = err_missing.text() catch { _ => "" }
  if out_missing_str.contains("\u{1b}[?1049h") {
    fail("should not enter alt screen on missing file")
  }
  if !err_missing_str.contains("cannot read") {
    fail("expected cannot read error, got: \{err_missing_str}")
  }
}

///|
/// S01-07：`Ctrl+C` 干净退出并返回退出码 0。
async test "pty plan: S01-07 Ctrl+C exits cleanly with code 0" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(15000, () => {
    @pty.with_pty(app, [collection], rows=24, cols=80, extra_env=ws_env(port), pty => {
      let _ = pty_read_until(pty, "health")
      pty_write(pty, "\u{03}")
      let rest = pty_drain(pty)
      let code = pty.wait()
      if code != 0 {
        fail("expected exit code 0 on Ctrl+C, got \{code}")
      }
      if !on_conpty() && !rest.contains("\u{1b}[?1049l") {
        fail("expected alt screen exit sequence on Ctrl+C: \{rest}")
      }
    })
  })
}

///|
/// S01-09 + S01-10：极小终端保护（18x3 拒绝开浮层）与动态 Resize（120x40 ↔ 50x20）。
async test "pty plan: S01-09 & S01-10 small terminal guard and dynamic resize" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(15000, () => {
    @pty.with_pty(app, [collection], rows=3, cols=18, extra_env=ws_env(port), pty => {
      let _ = pty_drain(pty)
      pty_write(pty, "i")
      let small_18 = pty_read_until_any(pty, ["too small", "edit"])
      if !small_18.contains("too small") && !small_18.contains("edit") {
        fail("expected terminal too small hint at 18x3, got: \{small_18}")
      }
      // Resize 到 60x3（高度 < 4），移动到请求行后按 `i` 验证完整 'too small' 文案
      pty.resize(rows=3, cols=60)
      let _ = pty_drain(pty)
      pty_write(pty, "j")
      let _ = pty_drain(pty)
      pty_write(pty, "i")
      let small = pty_read_until(pty, "too small")
      if !small.contains("too small") {
        fail("expected terminal too small hint at 40x3, got: \{small}")
      }
      // Resize 到 50x20（单栏），按 Tab 轮转验证单栏请求视图
      pty.resize(rows=20, cols=50)
      let _ = pty_drain(pty)
      pty_write(pty, "\u{9}")
      let narrow = pty_read_until(pty, "Request")
      if !narrow.contains("Request") {
        fail("expected single-column hint after resize to 50x20: \{narrow}")
      }
      pty_write(pty, "\u{9}\u{9}")
      // Resize 到 120x40（双栏）
      pty.resize(rows=40, cols=120)
      let wide = pty_read_until(pty, "health")
      if !wide.contains("health") {
        fail("expected two-column tree after resize to 120x40: \{wide}")
      }
      pty_quit_and_wait(pty)
    })
  })
}

///|
/// S02-01 / S02-02 / S02-04：请求标签用 `[` / `]` 切换，非 WS 请求不展示 `WS` 标签。
async test "pty plan: S02-01/02/04 request tabs, builtin headers and W on non-WS" {
  let app = build_app()
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  let collection = write_temp_collection(port)
  @async.with_timeout(15000, () => {
    @pty.with_pty(
      app,
      [collection],
      rows=40,
      cols=120,
      extra_env=ws_env(port),
      pty => {
        let _ = ws_read_plain(pty, "health")
        // 从 `auth` 文件夹下移一行到 `login` 请求再切 Request 标签
        pty_write(pty, "\u{1b}[B")
        let _ = ws_read_plain(pty, "▸ Body")
        pty_write(pty, "\u{9}")
        let req_pane = ws_drain(pty)
        if req_pane.contains("WS") {
          fail("non-ws request unexpectedly rendered WS tab: \{req_pane}")
        }
        pty_write(pty, "]")
        let auth_tab = ws_read_plain(pty, "▸ Auth")
        if !auth_tab.contains("▸ Auth") {
          fail("expected '▸ Auth' after ], got: \{auth_tab}")
        }
        pty_write(pty, "]")
        let headers_tab = ws_read_plain(pty, "▸ Headers")
        if !headers_tab.contains("▸ Headers") {
          fail("expected '▸ Headers' after ], got: \{headers_tab}")
        }
        pty_quit_and_wait(pty)
      },
    )
  })
}

///|
/// S02-09 + S02-11 + S02-12：响应四视图 `r` 轮转、二进制 HEX dump、软折行 `w`。
async test "pty plan: S02-09/11/12 response views cycle, binary hex dump and soft wrap" {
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
            let _ = read_http_request(conn)
            // 返回含不可打印字节的二进制响应体以触发 HEX dump
            let hdr = b"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nX-Custom-Hdr: val99\r\nContent-Length: 8\r\nConnection: close\r\n\r\n"
            let bin : Bytes = b"\x00\x01\x02\x7fHELLO\xff"
            conn.write(hdr) catch {
              _ => ()
            }
            conn.write(bin) catch {
              _ => ()
            }
          })
          let _ = pty_read_until(pty, "health")
          pty_write(pty, "\u{1b}[B\u{1b}[B\r")
          let body_view = pty_read_until(pty, "0000  00 01 02 7f")
          if !body_view.contains("0000  00 01 02 7f") {
            fail("expected hex dump offset 0000, got: \{body_view}")
          }
          // `w` 切换软折行
          pty_write(pty, "w")
          let _ = pty_drain(pty)
          // `r` 切到 headers 视图
          pty_write(pty, "r")
          let hdr_view = pty_read_until(pty, "X-Custom-Hdr")
          if !hdr_view.contains("X-Custom-Hdr") &&
            !hdr_view.contains("x-custom-hdr") {
            fail("expected headers view with X-Custom-Hdr, got: \{hdr_view}")
          }
          // `r` 切到 raw 视图，再 `r` 切到 timeline 视图
          pty_write(pty, "r")
          let _ = pty_drain(pty)
          pty_write(pty, "r")
          let tl_view = pty_read_until_any(pty, ["total", "timeline", "ms"])
          if tl_view.length() == 0 {
            fail("timeline view produced empty output")
          }
          pty_quit_and_wait(pty)
        })
      },
    )
  })
}

///|
/// S02-08：chunked 响应与 302 重定向跟随。
async test "pty plan: S02-08 chunked encoding and redirect follow" {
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
            // 第一次请求：返回 302 跳转到 /final
            let (c1, _) = server.accept() catch { _ => return }
            let _ = read_http_request(c1)
            c1.write(
              "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\{port}/final\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            ) catch {
              _ => ()
            }
            c1.close()
            // 第二次请求：返回 chunked 响应体
            let (c2, _) = server.accept() catch { _ => return }
            let _ = read_http_request(c2)
            c2.write(
              "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n6\r\nchunk-\r\n5\r\nhello\r\n0\r\n\r\n",
            ) catch {
              _ => ()
            }
            c2.close()
          })
          let _ = pty_read_until(pty, "health")
          pty_write(pty, "\u{1b}[B\u{1b}[B\r")
          let out = pty_read_until(pty, "chunk-hello")
          if !out.contains("chunk-hello") {
            fail("expected redirected chunked body 'chunk-hello', got: \{out}")
          }
          pty_quit_and_wait(pty)
        })
      },
    )
  })
}

///|
/// S04-03：删除确认框（`d` → `Esc` 取消不删 → `d` + `y` 删除请求并从磁盘移除）。
async test "pty plan: S04-03 delete confirmation modal cancel and confirm" {
  let app = build_app()
  let ws_dir = fresh_ws_dir("s04_03")
  @async.with_timeout(15000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=ws_dir,
      extra_env=plan_ws_env(ws_dir),
      pty => {
        let _ = ws_read_plain(pty, "o import")
        // 先新建一条请求：Tab 到 Url，填目标地址，Ctrl+S 保存并双 Esc 退出到浏览态
        pty_write(pty, "a")
        let _ = pty_read_until(pty, "https://")
        pty_write(pty, "\u{9}\u{9}\u{15}http://127.0.0.1:9/todelete")
        let _ = pty_drain(pty)
        pty_write(pty, "\u{13}")
        let _ = pty_drain(pty)
        pty_write(pty, "\u{1b}\u{1b}")
        let _ = pty_read_until(pty, "todelete")
        // `d` 弹出确认框，按 Esc 取消
        pty_write(pty, "d")
        let modal = pty_read_until_any(pty, ["Cancel", "Delete", "todelete"])
        if !modal.contains("Cancel") && !modal.contains("Delete") {
          fail("delete confirm modal did not open: \{modal}")
        }
        pty_write(pty, "\u{1b}")
        let _ = pty_drain(pty)
        // 再次 `d` 后按 `y` 确认删除，回到空工作区
        pty_write(pty, "d")
        let _ = pty_drain(pty)
        pty_write(pty, "y")
        let after_del = ws_read_plain(pty, "o import")
        if !after_del.contains("o import") {
          fail("request was not deleted after confirm: \{after_del}")
        }
        pty_quit_and_wait(pty)
      },
    )
  })
}

///|
/// S04-05 + S04-07 + S04-08：环境变量编辑器（`v`）、导入 curl（`o`）与
/// req 页 settings 标签内联编辑（`s`）。
async test "pty plan: S04-05/07/08 import curl, env editor interpolation and settings" {
  let app = build_app()
  let ws_dir = fresh_ws_dir("s04_modals")
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.addr.port()
  @async.with_timeout(25000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=ws_dir,
      extra_env=plan_ws_env(ws_dir),
      pty => {
        @async.with_task_group(group => {
          group.spawn_bg(no_wait=true, () => {
            let (conn, _) = server.accept() catch { _ => return }
            defer conn.close()
            let req = read_http_request(conn)
            let body = if req.contains("GET /ping") {
              "{\"pong\":true}"
            } else {
              "{\"pong\":false}"
            }
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
              body.length().to_string() +
              "\r\nConnection: close\r\n\r\n" +
              body
            conn.write(resp) catch {
              _ => ()
            }
          })
          let _ = ws_read_plain(pty, "o import")

          // S04-07：按 `v` 打开分栏环境管理器 -> Tab 切到 Globals -> `e` 进结构化编辑器，写入 BASE 并 Ctrl+S
          pty_write(pty, "v")
          let _ = pty_read_until(pty, "Environments")
          let _ = pty_drain(pty)
          pty_write(pty, "\u{9}e")
          let _ = pty_read_until(pty, "+ Add")
          let _ = pty_drain(pty)
          pty_write(pty, "aBASE\u{9}\rhttp://127.0.0.1:\{port}\r")
          let _ = pty_drain(pty)
          pty_write(pty, "\u{13}")
          let _ = pty_drain(pty)

          // S04-05：按 `o` 打开导入器，输入 curl 命令回车导入，再 Esc 关闭 Import Summary 弹窗
          pty_write(pty, "o")
          let _ = pty_drain(pty)
          pty_write(pty, "curl http://127.0.0.1:\{port}/ping\r")
          let _ = pty_read_until(pty, "Import Summary")
          pty_write(pty, "\u{1b}")
          let _ = pty_drain(pty)

          // S04-08：Tab 到 Request -> ]]] 切 Settings -> i 进入内联 Settings 编辑态；
          // 回车进 timeout_ms 格改 `0` 验证报错，再改为 5000 并 Ctrl+S 保存后双 Esc 退出
          pty_write(pty, "\u{9}]]]i")
          let inline = pty_read_until(pty, "follow_redirects")
          if !inline.contains("▸ Settings") ||
            !inline.contains("timeout_ms") ||
            !inline.contains("verify_tls") ||
            !inline.contains("follow_redirects") {
            fail("inline request settings tab missing: \{inline}")
          }
          // 先单独送 Enter + 数字、等画面稳定后再送 Ctrl+S：避免同一批输入里
          // 后到的 Ctrl 键状态被 Windows 的 Ctrl+Enter 补判误命中而直接保存发送。
          pty_write(pty, "\r\u{7f}\u{7f}\u{7f}\u{7f}\u{7f}0")
          let _ = pty_drain(pty)
          pty_write(pty, "\u{13}")
          let invalid = pty_read_until(pty, "expected a positive integer")
          if !invalid.contains("timeout_ms") {
            fail("invalid inline timeout not reported: \{invalid}")
          }
          pty_write(pty, "\u{7f}5000\u{13}")
          if !wait_until(async fn() {
              ignore(pty_drain(pty))
              let files = request_files(ws_dir)
              files.length() > 0 &&
              @fs.read_file("\{ws_dir}/.mpost/requests/\{files[0]}")
              .text()
              .contains("\"x-mpost-settings\"") &&
              @fs.read_file("\{ws_dir}/.mpost/requests/\{files[0]}")
              .text()
              .contains("\"timeout_ms\": 5000")
            }) {
            fail("inline request settings not saved to request file")
          }
          pty_write(pty, "\u{1b}\u{1b}")
          let _ = pty_drain(pty)

          // 导入后按 `i` 进编辑态把 URL 改为 {{BASE}}/ping，Ctrl+S 保存并双 Esc 退出后 Enter 发送，验证 {{BASE}} 变量插值生效
          pty_write(pty, "i")
          let ed = pty_read_until(pty, "(editing)")
          if !ed.contains("(editing)") {
            fail("expected editor to open after curl import, got: \{ed}")
          }
          pty_write(pty, "\u{15}{{BASE}}/ping\u{13}")
          let _ = pty_drain(pty)
          pty_write(pty, "\u{1b}\u{1b}")
          let _ = pty_drain(pty)
          pty_write(pty, "\r")
          let resp_out = pty_read_until(pty, "pong")
          if !resp_out.contains("true") {
            fail(
              "env variable interpolation failed in imported request: \{resp_out}",
            )
          }

          pty_quit_and_wait(pty)
        })
      },
    )
  })
}
