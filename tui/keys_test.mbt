// Derived from PaiGack/moonbit_dive tui/keys_test.mbt
// https://github.com/PaiGack/dive/blob/main/tui/keys_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 造一个按键事件（默认 Press）。
fn key(
  code : @input.KeyCode,
  ctrl~ : Bool = false,
  shift~ : Bool = false,
) -> @input.KeyEvent {
  @input.KeyEvent::KeyEvent(
    code,
    modifiers=@input.KeyModifiers::KeyModifiers(ctrl~, shift~),
  )
}

///|
/// 导航键：方向上走、`j/k` 等价、翻页 / 到顶到底。
async test "action_of_key maps navigation keys" {
  assert_eq(action_of_key(key(@input.KeyCode::Up)), Action::MoveUp)
  assert_eq(action_of_key(key(@input.KeyCode::Down)), Action::MoveDown)
  assert_eq(action_of_key(key(@input.KeyCode::Char('j'))), Action::MoveDown)
  assert_eq(action_of_key(key(@input.KeyCode::Char('k'))), Action::MoveUp)
  assert_eq(action_of_key(key(@input.KeyCode::PageDown)), Action::PageDown)
  assert_eq(action_of_key(key(@input.KeyCode::PageUp)), Action::PageUp)
  assert_eq(action_of_key(key(@input.KeyCode::Home)), Action::Home)
  assert_eq(action_of_key(key(@input.KeyCode::Char('g'))), Action::Home)
  assert_eq(action_of_key(key(@input.KeyCode::End)), Action::End)
  assert_eq(action_of_key(key(@input.KeyCode::Char('G'))), Action::End)
}

///|
/// 折叠 / 展开 / 发送 / 焦点 / 退出。
async test "action_of_key maps fold, send and focus keys" {
  assert_eq(action_of_key(key(@input.KeyCode::Left)), Action::Collapse)
  assert_eq(action_of_key(key(@input.KeyCode::Char('h'))), Action::Collapse)
  assert_eq(action_of_key(key(@input.KeyCode::Right)), Action::Expand)
  assert_eq(action_of_key(key(@input.KeyCode::Char('l'))), Action::Expand)
  assert_eq(action_of_key(key(@input.KeyCode::Char(' '))), Action::Toggle)
  // Enter 发请求（P2 的主线动作），折叠交给 Space / ←→
  assert_eq(action_of_key(key(@input.KeyCode::Enter)), Action::Send)
  assert_eq(action_of_key(key(@input.KeyCode::Tab)), Action::NextFocus)
  assert_eq(
    action_of_key(key(@input.KeyCode::Tab, shift=true)),
    Action::PrevFocus,
  )
  assert_eq(action_of_key(key(@input.KeyCode::Char('?'))), Action::ToggleHelp)
  assert_eq(action_of_key(key(@input.KeyCode::Char('q'))), Action::Quit)
  assert_eq(action_of_key(key(@input.KeyCode::Escape)), Action::Quit)
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('c'), ctrl=true)),
    Action::Quit,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char(' '), ctrl=true)),
    Action::ToggleCollapseAll,
  )
}

///|
/// 松开（Release）不重复触发；没绑定的键给 None。
async test "action_of_key ignores releases and unbound keys" {
  let release = @input.KeyEvent::KeyEvent(
    @input.KeyCode::Char('q'),
    kind=@input.KeyEventKind::Release,
  )
  assert_eq(action_of_key(release), Action::None)
  assert_eq(action_of_key(key(@input.KeyCode::Char('z'))), Action::None)
  assert_eq(action_of_key(key(@input.KeyCode::F5)), Action::None)
}

///|
/// 帮助浮层开着时：`?` / `Esc` 关浮层，`Esc` 只关浮层不退出。
async test "help overlay closes on escape and toggle only" {
  let state = test_state()
  assert_false(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  // `Esc`（Quit 动作）在浮层开着时只关浮层
  assert_false(apply_action(Action::Quit, state))
  assert_false(state.help_visible)
}

///|
/// 浮层开着时按别的键：先关浮层，这一下照常生效——不能静默吃掉。
///
/// 回归：`?` 看过帮助后按 `i` 没反应（浮层关不掉、也进不了导入选择器）。
async test "keys other than escape also close the help overlay" {
  let state = test_state()
  assert_false(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  // `↓` 在浮层开着时：关浮层 + 真的走一行
  let before = state.view.cursor
  assert_false(apply_action(Action::MoveDown, state))
  assert_false(state.help_visible)
  assert_eq(state.view.cursor, before + 1)
  // `i`（导入）同理：关浮层 + 打开选择器
  let ws = workspace_state()
  assert_false(apply_action(Action::ToggleHelp, ws))
  assert_true(ws.help_visible)
  assert_false(apply_action(Action::ImportFile, ws))
  assert_false(ws.help_visible)
  assert_true(ws.importer is Some(_))
}
