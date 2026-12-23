// Derived from PaiGack/moonbit_dive tui/keys.mbt
// https://github.com/PaiGack/dive/blob/main/tui/keys.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：动作表换成请求树语义（Enter = 发送），去掉 layer / diff / 删除列表等 dive 专属动作

///|
/// L3 键盘动作：把 tty 的原始按键翻译成「看请求树、发请求」这一个语义层。
///
/// 抽这一层是为了能测：`Tty::read_event` 要真终端，但「哪颗键 → 哪个动作」
/// 是纯函数，单测直接喂 `KeyEvent` 就行，不用起伪终端。
///
/// 全屏形态下动作分两类：**焦点相关**的（切面板、开关帮助）与**焦点无关**的
/// （走行、折叠、退出）。同一颗 `↑` 在请求树上是「下一行」、在详情面板上是
/// 「往下滚」，所以动作表本身与焦点无关，「动作 → 状态」这一步才看焦点。
#derive(Eq, Debug)
pub(all) enum Action {
  MoveUp
  MoveDown
  PageUp
  PageDown
  Home
  End
  /// 展开文件夹 / 进入子项（`→` / `l`）
  Expand
  /// 收起文件夹 / 回到父文件夹（`←` / `h`）
  Collapse
  /// 折叠 / 展开（`Space`）
  Toggle
  /// 全折叠 / 全展开（`Ctrl+Space`）
  ToggleCollapseAll
  /// 发送当前请求（`Enter`）
  Send
  /// 切到下一个面板（`Tab`）
  NextFocus
  /// 切到上一个面板（`Shift+Tab`）
  PrevFocus
  /// 开关帮助浮层（`?`）
  ToggleHelp
  Quit
  /// 没绑定的键
  None
}

///|
/// 把一次按键翻成动作。
///
/// 键位（与 `docs/tui-postman.md` §4.4 的键位表对齐，P2 先落这些）：
///
/// | 键 | 动作 |
/// |---|---|
/// | `↑↓ j k` | 列表 / 响应滚动 |
/// | `←→ h l` | 折叠 / 展开、下钻 |
/// | `Tab / Shift+Tab` | 切焦点 |
/// | `Enter` | 发送当前请求 |
/// | `Space` | 折叠 / 展开文件夹 |
/// | `pgup/pgdn g/G` | 翻页 / 到顶到底 |
/// | `?` | 帮助 |
/// | `q` / `Esc` / `Ctrl+C` | 退出 |
///
/// `Enter` 在请求树上不折叠：它发给当前请求，折叠交给 `Space` / `←→`。
/// `Esc` 在帮助浮层开着时只关浮层（见 `apply_action`）。
pub fn action_of_key(event : @input.KeyEvent) -> Action {
  // 只在按下 / 重复时响应：松开（Release）会重复触发
  match event.kind {
    @input.KeyEventKind::Press | @input.KeyEventKind::Repeat => ()
    @input.KeyEventKind::Release => return Action::None
  }
  if event.code == @input.KeyCode::Tab {
    if event.modifiers.shift() {
      return Action::PrevFocus
    }
    return Action::NextFocus
  }
  if event.modifiers.ctrl() {
    return match event.code {
      @input.KeyCode::Char('c') => Action::Quit
      @input.KeyCode::Char(' ') => Action::ToggleCollapseAll
      _ => Action::None
    }
  }
  match event.code {
    @input.KeyCode::Up => Action::MoveUp
    @input.KeyCode::Down => Action::MoveDown
    @input.KeyCode::PageUp => Action::PageUp
    @input.KeyCode::PageDown => Action::PageDown
    @input.KeyCode::Home => Action::Home
    @input.KeyCode::End => Action::End
    @input.KeyCode::Left => Action::Collapse
    @input.KeyCode::Right => Action::Expand
    @input.KeyCode::Enter => Action::Send
    @input.KeyCode::Escape => Action::Quit
    @input.KeyCode::Char('q') => Action::Quit
    @input.KeyCode::Char('j') => Action::MoveDown
    @input.KeyCode::Char('k') => Action::MoveUp
    @input.KeyCode::Char('h') => Action::Collapse
    @input.KeyCode::Char('l') => Action::Expand
    @input.KeyCode::Char(' ') => Action::Toggle
    @input.KeyCode::Char('g') => Action::Home
    @input.KeyCode::Char('G') => Action::End
    @input.KeyCode::Char('?') => Action::ToggleHelp
    _ => Action::None
  }
}

///|
/// 把动作施加到状态上；返回是否要退出主循环。
///
/// - **焦点相关**（切面板 / 帮助）：与焦点无关地生效
/// - **走行 / 翻页 / 展开收起**：看焦点——焦点在详情面板时 `↑↓` 滚详情
/// - **发送**：只在请求树上、且选中的是请求时起任务；任务本身在 `app.mbt` 里
///   `run_send_task` 执行，这里只把状态置成 `Sending`
///
/// 这一层是纯状态机，唯一的「副作用」是把 `state.pending_send` 置真，
/// 由 `run_app` 消费后 spawn 发送任务——因此这条状态转移可以单测。
pub fn apply_action(action : Action, state : AppState) -> Bool {
  if state.help_visible {
    match action {
      // 浮层开着时 `q` / `Esc` 只关浮层，不退出（方案 §4.4 的键位表）
      Action::Quit | Action::ToggleHelp => {
        state.help_visible = false
        return false
      }
      Action::NextFocus => state.focus = state.focus.next()
      Action::PrevFocus => state.focus = state.focus.prev()
      _ => ()
    }
    return false
  }
  match action {
    Action::Quit => return true
    Action::ToggleHelp => {
      state.help_visible = !state.help_visible
      return false
    }
    Action::NextFocus => {
      state.focus = state.focus.next()
      return false
    }
    Action::PrevFocus => {
      state.focus = state.focus.prev()
      return false
    }
    Action::Send => {
      state.request_send()
      return false
    }
    _ => ()
  }
  if state.focus == Focus::Detail {
    // 详情面板只有「滚」这一件事；展开/折叠在这里没有落点，静默忽略
    match action {
      Action::MoveUp => state.detail_scroll.scroll_by(-1)
      Action::MoveDown => state.detail_scroll.scroll_by(1)
      Action::PageUp => state.detail_scroll.scroll_page(-1)
      Action::PageDown => state.detail_scroll.scroll_page(1)
      Action::Home => state.detail_scroll.to_top()
      Action::End => state.detail_scroll.to_bottom()
      _ => ()
    }
    return false
  }
  let view = state.view
  let page = max(view.page_size(), 1)
  match action {
    Action::MoveUp => view.move_up()
    Action::MoveDown => view.move_down()
    Action::PageUp => view.page_up(page)
    Action::PageDown => view.page_down(page)
    Action::Home => view.move_to_home()
    Action::End => view.move_to_end()
    Action::Expand => view.expand()
    Action::Collapse => view.collapse()
    Action::Toggle => view.toggle()
    Action::ToggleCollapseAll => view.toggle_collapse_all()
    _ => ()
  }
  false
}

///|
pub extend Action with Eq::{equal, not_equal}

///|
pub extend Action with @debug.Debug::{to_repr}
