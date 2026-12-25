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
  /// 焦点直达左栏（`1`，工作区请求树）
  FocusList
  /// 焦点直达右栏（`2`，请求 / 响应详情）
  FocusDetail
  /// 开关帮助浮层（`?`）
  ToggleHelp
  /// 进入请求编辑模式（`i`）：右栏 `request` 面板就地变成表单
  Edit
  /// 新建请求（`a`）
  NewRequest
  /// 删除当前请求（`d`）
  DeleteRequest
  /// 导入文件（`o`）
  ImportFile
  /// 编辑 env / 工作区变量（`v`）
  EditEnv
  /// 切换响应视图 body / headers / raw（`r`）
  SwitchView
  /// 进入过滤输入（`/`）
  StartFilter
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
/// | `←→ h l` | 折叠 / 展开（不切焦点） |
/// | `1` | 焦点直达左栏（工作区请求树） |
/// | `2` | 焦点直达右栏（请求 / 响应详情） |
/// | `Tab / Shift+Tab` | 切焦点（与 `1` / `2` 等价的轮转） |
/// | `Enter` | 发送当前请求 |
/// | `Space` | 折叠 / 展开文件夹 |
/// | `pgup/pgdn g/G` | 翻页 / 到顶到底 |
/// | `?` | 帮助 |
/// | `a` | 新建请求 |
/// | `i` | 进入编辑模式（vim 的 insert：右栏就地变表单，`Esc` 退出、`Enter` 发送） |
/// | `o` | 导入文件 |
/// | `r` | 切换响应视图 |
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
    // `a` = 新增（add）
    @input.KeyCode::Char('a') => Action::NewRequest
    @input.KeyCode::Char('d') => Action::DeleteRequest
    // `i` = 进编辑模式（insert）：与 vim 一个直觉，编辑态里 `Esc` 退出、`Enter` 发送
    @input.KeyCode::Char('i') => Action::Edit
    // `o` = 导入文件（open）：`i` 让给编辑之后，导入挪到这儿
    @input.KeyCode::Char('o') => Action::ImportFile
    @input.KeyCode::Char('v') => Action::EditEnv
    // 数字键直达面板：`1` 请求树、`2` 详情
    @input.KeyCode::Char('1') => Action::FocusList
    @input.KeyCode::Char('2') => Action::FocusDetail
    @input.KeyCode::Char('r') => Action::SwitchView
    @input.KeyCode::Char('/') => Action::StartFilter
    _ => Action::None
  }
}

///|
/// 把动作施加到状态上；返回是否要退出主循环。
///
/// - **焦点相关**（切面板 `Tab` / `1` / `2` / 帮助）：与焦点无关地生效
/// - **走行 / 翻页 / 展开收起**：看焦点——焦点在详情面板时 `↑↓` 滚详情
/// - **发送**：只在请求树上、且选中的是请求时起任务；任务本身在 `app.mbt` 里
///   `run_send_task` 执行，这里只把状态置成 `Sending`
///
/// 这一层是纯状态机，唯一的「副作用」是把 `state.pending_send` 置真，
/// 由 `run_app` 消费后 spawn 发送任务——因此这条状态转移可以单测。
pub fn apply_action(action : Action, state : AppState) -> Bool {
  // 状态行的临时消息只活到下一次动作为止：旧消息不该一直顶着键位提示
  state.status = None
  state.status_error = false
  if state.help_visible {
    match action {
      // 浮层开着时 `q` / `Esc` 只关浮层，不退出（方案 §4.4 的键位表）
      Action::Quit | Action::ToggleHelp => {
        state.help_visible = false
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
      // 其它键：先关浮层，再把这一下照常施加下去。
      // 早先这里是 `_ => ()` 然后直接 return：`?` 开过帮助之后按 `i` / `a` / `o`
      // 全被静默吃掉，画面上浮层还开着、什么都没有发生——「按 i 没反应」。
      _ => state.help_visible = false
    }
  }
  match action {
    Action::Quit => return true
    Action::ToggleHelp => {
      state.help_visible = !state.help_visible
      return false
    }
    Action::Edit => {
      state.open_editor()
      return false
    }
    Action::NewRequest => {
      state.open_new_editor()
      return false
    }
    Action::DeleteRequest => {
      state.request_delete()
      return false
    }
    Action::ImportFile => {
      state.open_importer()
      return false
    }
    Action::EditEnv => {
      state.open_env_editor()
      return false
    }
    Action::SwitchView => {
      state.response_view = state.response_view.next()
      state.folds.clear()
      state.detail_cursor = 0
      state.detail_scroll.to_top()
      return false
    }
    Action::StartFilter => {
      state.filter_input = true
      state.focus = Focus::List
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
    Action::FocusList => {
      state.focus_list_pane()
      return false
    }
    Action::FocusDetail => {
      state.focus_detail_pane()
      return false
    }
    Action::Send => {
      state.request_send()
      return false
    }
    _ => ()
  }
  if state.focus == Focus::Detail {
    // 详情面板：↑↓ 移光标（滚视口跟着走），←→ / Space 折叠光标所在 JSON 节点
    match action {
      Action::MoveUp => state.move_detail_cursor(-1)
      Action::MoveDown => state.move_detail_cursor(1)
      Action::PageUp =>
        state.move_detail_cursor(-max(state.detail_scroll.window - 1, 1))
      Action::PageDown =>
        state.move_detail_cursor(max(state.detail_scroll.window - 1, 1))
      Action::Home => state.detail_cursor = 0
      Action::End => state.detail_cursor = state.detail_content_length()
      Action::Collapse | Action::Expand | Action::Toggle =>
        state.toggle_fold_at_cursor()
      _ => ()
    }
    state.ensure_detail_cursor_visible()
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

///|
/// 文本输入态（编辑器 / 过滤 / 导入选择器 / env 编辑器 / 删除确认）的按键处理。
///
/// 返回 `Some(是否退出主循环)` 表示这一下被文本态吃掉（不再走 `action_of_key`）；
/// `None` 表示不在任何文本态，按常规动作表走。
///
/// 编辑态里：字符插入、`Backspace` / `Delete` / `←→` / `Home` / `End` 编辑当前字段、
/// `Tab` / `↓` 下一字段、`Shift+Tab` / `↑` 上一字段、`Enter` 在 body 里换行、
/// **`Esc` 退出编辑模式并提交**（退出后 `Enter` 就是发送，见 #53）、
/// `Ctrl+Enter` 提交并立刻发送、`Ctrl+S` 与 `Esc` 等价（留着的老习惯）、`Ctrl+C` 退出程序。
///
/// 导入选择器：敲路径、`↑↓` 挑候选、`Enter` 确认、`Esc` 关掉。
/// env 编辑器：多行文本、`Ctrl+S` 写回工作区、`Esc` 取消。
/// 删除确认：`y` 确认，其它键取消。
pub fn handle_text_mode(event : @input.KeyEvent, state : AppState) -> Bool? {
  match event.kind {
    @input.KeyEventKind::Press | @input.KeyEventKind::Repeat => ()
    @input.KeyEventKind::Release => return Some(false)
  }
  if event.modifiers.ctrl() {
    match event.code {
      @input.KeyCode::Char('c') => return Some(true)
      _ => ()
    }
  }
  // 删除确认：`y` 确认，别的键取消（`q` 也先取消，不顺手退出）
  if state.confirm_delete is Some(_) {
    let confirmed = event.code == @input.KeyCode::Char('y') &&
      !event.modifiers.ctrl()
    state.resolve_delete_confirm(confirmed)
    return Some(false)
  }
  // env 编辑器
  if state.env_editor is Some(editor) {
    if event.modifiers.ctrl() && event.code == @input.KeyCode::Char('s') {
      state.confirm_env()
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.env_editor = None
      @input.KeyCode::Enter => editor.buf.insert('\n')
      @input.KeyCode::Backspace => editor.buf.backspace()
      @input.KeyCode::Delete => editor.buf.delete()
      @input.KeyCode::Left => editor.buf.move_left()
      @input.KeyCode::Right => editor.buf.move_right()
      @input.KeyCode::Home => editor.buf.move_home()
      @input.KeyCode::End => editor.buf.move_end()
      @input.KeyCode::Char(ch) => editor.buf.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // 导入选择器
  if state.importer is Some(importer) {
    if event.modifiers.ctrl() {
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.importer = None
      @input.KeyCode::Enter => state.confirm_import()
      @input.KeyCode::Up => importer.move_by(-1)
      @input.KeyCode::Down => importer.move_by(1)
      @input.KeyCode::Backspace => importer.query.backspace()
      @input.KeyCode::Left => importer.query.move_left()
      @input.KeyCode::Right => importer.query.move_right()
      @input.KeyCode::Home => importer.query.move_home()
      @input.KeyCode::End => importer.query.move_end()
      @input.KeyCode::Char(ch) => importer.query.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  if event.modifiers.ctrl() {
    match event.code {
      // `Ctrl+S` 与 `Esc` 等价：提交改动、退出编辑模式
      @input.KeyCode::Char('s') => {
        match state.editor {
          Some(editor) => state.commit_editor(editor)
          None => ()
        }
        return Some(false)
      }
      // `Ctrl+Enter`：编辑态里直接发一次（提交完就发，不用先 Esc 再 Enter）
      @input.KeyCode::Enter => {
        match state.editor {
          Some(editor) => state.commit_editor(editor, then_send=true)
          None => ()
        }
        return Some(false)
      }
      _ => return Some(false)
    }
  }
  match state.editor {
    Some(editor) => {
      match event.code {
        // `Esc` 提交并退出编辑模式（不再「取消」）：退出后 `Enter` 发出去的就是刚改过的内容
        @input.KeyCode::Escape => state.commit_editor(editor)
        @input.KeyCode::Tab =>
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        @input.KeyCode::Up => editor.prev_field()
        @input.KeyCode::Down => editor.next_field()
        @input.KeyCode::Enter =>
          if editor.active == EditField::Body {
            editor.body.insert('\n')
          } else {
            editor.next_field()
          }
        @input.KeyCode::Left =>
          if editor.active.is_select() {
            editor.cycle_prev()
          } else {
            editor.active_buffer().move_left()
          }
        @input.KeyCode::Right =>
          if editor.active.is_select() {
            editor.cycle_next()
          } else {
            editor.active_buffer().move_right()
          }
        // 下拉字段里空格 = 换下一个候选；文本字段里空格就是空格
        @input.KeyCode::Char(' ') =>
          if editor.active.is_select() {
            editor.cycle_next()
          } else {
            editor.active_buffer().insert(' ')
          }
        @input.KeyCode::Backspace => editor.active_buffer().backspace()
        @input.KeyCode::Delete => editor.active_buffer().delete()
        @input.KeyCode::Home => editor.active_buffer().move_home()
        @input.KeyCode::End => editor.active_buffer().move_end()
        @input.KeyCode::Char(ch) => editor.active_buffer().insert(ch)
        _ => ()
      }
      Some(false)
    }
    None =>
      if state.filter_input {
        match event.code {
          @input.KeyCode::Escape => {
            state.filter_input = false
            state.view.set_query("")
            state.refresh_details()
          }
          @input.KeyCode::Enter => state.filter_input = false
          @input.KeyCode::Backspace => {
            state.view.backspace_query()
            state.refresh_details()
          }
          @input.KeyCode::Char(ch) => {
            state.view.append_query(ch.to_string())
            state.refresh_details()
          }
          _ => ()
        }
        Some(false)
      } else {
        None
      }
  }
}
