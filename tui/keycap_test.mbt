///|
/// 键位提示大小写：功能键 / 修饰键首字母大写，单个字母键小写，符号与箭头原样。
async test "keycap_label capitalizes named keys and keeps single letters lower" {
  assert_eq(keycap_label("enter"), "Enter")
  assert_eq(keycap_label("esc"), "Esc")
  assert_eq(keycap_label("tab"), "Tab")
  assert_eq(keycap_label("space"), "Space")
  assert_eq(keycap_label("ctrl+s"), "Ctrl+s")
  assert_eq(keycap_label("ctrl+enter"), "Ctrl+Enter")
  assert_eq(keycap_label("enter/space"), "Enter/Space")
  assert_eq(keycap_label("esc/q/?"), "Esc/q/?")
  assert_eq(keycap_label("y"), "y")
  assert_eq(keycap_label("jk"), "jk")
  assert_eq(keycap_label("↑↓"), "↑↓")
  assert_eq(keycap_label("[ ]"), "[ ]")
  assert_eq(keycap_label(""), "")
}

///|
/// 状态行 `Tip:` 里的按键名统一走 keycap_label：`Enter/Space`、`Ctrl+p`、`Esc`。
async test "status bar hints show canonical key casing" {
  let state = test_state()
  state.last_layout = Some(Layout::compute(80, 24))
  let text = draw_text_of(state)
  assert_true(text.contains("Enter/Space send/fold"))
  assert_true(text.contains("Ctrl+p palette"))
  // 单个字母键保持小写
  assert_true(text.contains("i edit"))
  assert_true(text.contains("? help"))
}
