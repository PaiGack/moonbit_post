///|
/// 系统剪贴板写入：按平台依次尝试可用的外部命令（macOS `pbcopy`、Windows
/// `powershell Set-Clipboard` / `clip`、Linux `wl-copy` / `xclip` / `xsel`），
/// 文本写进子进程 stdin。全部失败返回 `false`，由调用方回落到 OSC 52。
pub async fn write_system_clipboard(text : String) -> Bool {
  for candidate in clipboard_commands() {
    if run_clipboard_command(candidate.0, candidate.1, text) {
      return true
    }
  }
  false
}

///|
/// 平台对应的剪贴板命令（命令名 + 参数），按优先级排列。
fn clipboard_commands() -> Array[(String, Array[String])] {
  match @async.platform {
    MacOS => [("pbcopy", [])]
    Windows =>
      [
        ("powershell.exe", ["-NoProfile", "-Command", "$input | Set-Clipboard"]),
        ("clip", []),
      ]
    Linux =>
      [
        ("wl-copy", []),
        ("xclip", ["-selection", "clipboard"]),
        ("xsel", ["--clipboard", "--input"]),
      ]
  }
}

///|
/// 跑一条剪贴板命令：文本写进 stdin，退出码 0 视为成功。
async fn run_clipboard_command(
  cmd : String,
  args : Array[String],
  text : String,
) -> Bool {
  @async.with_task_group(group => {
    let (in_read, in_write) = @process.write_to_process() catch {
      _ => return false
    }
    // 子进程的输出我们不关心：丢到无底洞，避免管道塞满卡住
    let sink = @process.redirect_to_file(null_device()) catch {
      _ => return false
    }
    group.spawn_bg(no_wait=true, () => {
      in_write.write(@utf8.encode(text)) catch {
        _ => ()
      }
      in_write.close()
    })
    let code = @process.run(cmd, args, stdin=in_read, stdout=sink, stderr=sink) catch {
      _ => -1
    }
    code == 0
  })
}

///|
/// 丢弃输出用的空设备路径。
fn null_device() -> String {
  match @async.platform {
    Windows => "NUL"
    _ => "/dev/null"
  }
}
