///|
/// 系统剪贴板命令表非空（按平台给出 pbcopy / clip / wl-copy 等），
/// 全部不可用时由调用方回落到 OSC 52。
async test "clipboard command list is non-empty for every platform" {
  let commands = clipboard_commands()
  assert_true(commands.length() > 0)
  for cmd in commands {
    assert_true(cmd.0 != "")
  }
}

///|
async test "write_system_clipboard never raises" {
  // 有工具时返回 true，容器内没装任何剪贴板工具时返回 false（由 run_app 回落 OSC 52）
  let _ = write_system_clipboard("hello")
  assert_true(true)
}
