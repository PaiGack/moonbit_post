///|
/// P3 请求编辑（内存态）单测：请求行同行 + 结构化 k/v headers + 单选标签。

///|
/// 造一个编辑器：选中 login 那条请求（光标在 `visible` 第 1 行）。
fn open_login_editor() -> AppState {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  state
}

///|
/// `i` 进入编辑模式，字段预填成 collection 里的**原文**（`{{var}}` 留着）：
/// headers 拆成独立 k/v 缓冲，不是一整段字符串。
async test "i opens the editor with the raw request filled in" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.path, "auth/login")
  assert_eq(editor.verb(), "POST")
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.url_text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.headers.length(), 2)
  assert_eq(editor.headers[0].key.text(), "Content-Type")
  assert_eq(editor.headers[0].value.text(), "application/json")
  assert_true(editor.headers[0].enabled)
  assert_eq(editor.headers[1].key.text(), "X-Legacy")
  assert_false(editor.headers[1].enabled)
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
  assert_eq(editor.tab, Some(Body))
}

///|
/// 光标落在文件夹行上按 `i`：没请求可编辑，空操作。
async test "edit on a folder row is a no-op" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  assert_true(state.editor is None)
}

///|
/// 文本缓冲：插入 / 退格 / 删除 / 光标移动。
async test "text buffer editing" {
  let buffer = TextBuffer::from_string("abc")
  assert_eq(buffer.caret, 3)
  buffer.insert('d')
  assert_eq(buffer.text(), "abcd")
  buffer.backspace()
  assert_eq(buffer.text(), "abc")
  buffer.move_home()
  buffer.insert('X')
  assert_eq(buffer.text(), "Xabc")
  assert_eq(buffer.caret, 1)
  buffer.delete()
  assert_eq(buffer.text(), "Xbc")
  buffer.move_end()
  buffer.move_left()
  buffer.insert('!')
  assert_eq(buffer.text(), "Xb!c")
}

///|
/// 字符插入与编辑键：在 url 字段里改字、Tab 切字段、Backspace 删字。
async test "typing edits the active field" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Backspace), state))
  ignore(handle_text_mode(key(Char('/')), state))
  ignore(handle_text_mode(key(Char('v')), state))
  assert_eq(state.editor.unwrap().url.text(), "{{baseUrl}}/auth/logi/v")
  // Tab 从 Url 到 body 模式选择，再 Tab 进入 body 文本内容
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(state.editor.unwrap().active, BodyMode)
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(state.editor.unwrap().active, Body)
  ignore(handle_text_mode(key(Tab, shift=true), state))
  assert_eq(state.editor.unwrap().active, BodyMode)
  ignore(handle_text_mode(key(Tab, shift=true), state))
  assert_eq(state.editor.unwrap().active, Url)
}

///|
/// `Ctrl+S` 存草稿：详情面板换成草稿内容，`pending_request` 也走草稿。
async test "Ctrl+s saves the draft and overrides the request" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  for i = 0; i < 200; i = i + 1 {
    editor.url.backspace()
  }
  editor.url.insert_text("{{baseUrl}}/auth/v2_login")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  let details = state.details.unwrap()
  let request = details.request.unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/auth/v2_login")
  ignore(apply_action(Send, state))
  let send = state.pending_request().unwrap()
  assert_eq(send.url, "http://127.0.0.1:8080/auth/v2_login")
}

///|
/// 草稿里也能写未定义变量：原样保留并标红（`undefined_vars` 报出来）。
async test "draft with an undefined variable keeps it and reports it" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?t={{nope}}")
  editor.set_tab(Headers)
  editor.headers.push(HeaderRow::from_pair("X-Trace", "{{trace}}"))
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  let details = state.details.unwrap()
  let request = details.request.unwrap()
  assert_eq(request.http_method, "POST")
  assert_true(request.url.contains("{{nope}}"))
  assert_eq(details.undefined_vars, ["nope", "trace"])
  assert_eq(request.headers.length(), 2)
  assert_eq(request.headers[1], ("X-Trace", "{{trace}}"))
}

///|
/// 草稿只覆盖它自己那条请求：光标挪走就回到 collection 原文。
async test "draft only applies to its own path" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?x=1")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.details.unwrap().request.unwrap().url.contains("?x=1"))
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().name, "list users")
  assert_false(state.details.unwrap().request.unwrap().url.contains("?x=1"))
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.details.unwrap().request.unwrap().url.contains("?x=1"))
}

///|
/// 重开编辑态要带上上次提交的内存草稿：`mpost <file>` 一次性入口没有后端，
/// 改动只存在 `draft` 上。若重开时按 collection 原文建编辑器，第二次编辑看到
/// 的是旧内容，接着输入就把上一次的改动丢了。
async test "reopening the editor restores the in-memory draft" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("/ctrl")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  // 再按 `i`：应当看到刚改过的 URL，而不是 collection 原文
  ignore(apply_action(Edit, state))
  let again = state.editor.unwrap()
  assert_eq(again.url.text(), "{{baseUrl}}/auth/login/ctrl")
  // 刚套上来的草稿算「已提交」：不动就 Esc 不该再挂落盘
  assert_false(again.is_dirty())
  again.url.insert_text("/win")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_eq(
    state.details.unwrap().request.unwrap().url,
    "http://127.0.0.1:8080/auth/login/ctrl/win",
  )
}

///|
/// 编辑态脏修改按 `Esc`（退回第 3 层后再按）弹未保存确认框，`s` 保存后 `Enter` 发送改过的内容。
async test "escape prompts Unsaved Changes when dirty and s commits then sends" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?v=2")
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Char('s')), state))
  assert_true(state.editor is None)
  assert_true(state.details.unwrap().request.unwrap().url.has_suffix("?v=2"))
  ignore(apply_action(Send, state))
  let send = state.pending_request().unwrap()
  assert_true(send.url.has_suffix("/auth/login?v=2"))
}

///|
/// 没改过就按 `Esc`：只退出编辑模式，不挂落盘。
async test "escape on an unchanged editor queues nothing" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  assert_true(state.pending_effect is None)
  assert_true(state.draft is None)
}

///|
/// `Ctrl+Enter`：编辑态里提交并立刻发一次；工作区请求要等落盘回执回来才发。
async test "ctrl+enter commits and sends after the save lands" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("/v2")
  ignore(handle_text_mode(key(Enter, ctrl=true), state))
  assert_true(state.editor is None)
  guard state.pending_effect is Some(SaveRequest(_)) else {
    fail("expected SaveRequest effect")
  }
  assert_true(state.pending_request() is None)
  assert_true(state.send_after_commit)
  let next = workspace_collection_after(
    [("req-1", "one", "http://127.0.0.1:1/one/v2")],
    [("baseUrl", "http://127.0.0.1:9")],
  )
  state.apply_effect_outcome(
    EffectOutcome::done(
      collection=Some(next),
      message="saved",
      focus_id=Some("req-1"),
    ),
  )
  let send = state.pending_request().unwrap()
  assert_eq(send.url, "http://127.0.0.1:1/one/v2")
  assert_eq(state.response, Sending)
}

///|
/// `Ctrl+Enter`：落盘失败时取消自动发送，避免误发旧内容。
async test "ctrl+enter cancels send when save fails" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("/v2")
  ignore(handle_text_mode(key(Enter, ctrl=true), state))
  assert_true(state.send_after_commit)
  state.apply_effect_outcome(EffectOutcome::failed("disk full"))
  assert_false(state.send_after_commit)
  assert_true(state.pending_request() is None)
  assert_true(state.status_error)
}

///|
/// `Ctrl+Enter` 在一次性入口（没有后端）上：提交完直接发。
async test "ctrl+enter without a backend sends right away" {
  let state = plain_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?q=1")
  ignore(handle_text_mode(key(Enter, ctrl=true), state))
  assert_true(state.editor is None)
  let send = state.pending_request().unwrap()
  assert_true(send.url.has_suffix("?q=1"))
}

///|
/// 编辑器是模态的：开着时 `q` 只是输入字符，不退出。
async test "editor swallows keys that would otherwise quit" {
  let state = open_login_editor()
  let quit = handle_text_mode(key(Char('q')), state)
  assert_eq(quit, Some(false))
  assert_true(state.editor.unwrap().url.text().has_suffix("q"))
  assert_eq(handle_text_mode(key(Char('c'), ctrl=true), state), Some(true))
}

///|
/// 结构化 k/v 编辑：key 与 value 各自独立缓冲，`Tab` 在两格间移动，
/// `Ctrl+D` 删当前 header 行，`d` 与 `Backspace` 都是普通输入/退格。
async test "structured header key value editing" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Headers))
  assert_eq(editor.active, Url)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Tab)
  // 内置头在最前面：Tab ↓ 先到 BuiltinHeaders，再 ↓ 到第 1 条自定义 header
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, BuiltinHeaders)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, HeaderKey)
  ignore(handle_text_mode(key(Char('X')), state))
  assert_eq(editor.headers[0].key.text(), "Content-TypeX")
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderValue)
  ignore(handle_text_mode(key(Char('!')), state))
  assert_eq(editor.headers[0].value.text(), "application/json!")
  // `d` 是普通字符，不删行
  ignore(handle_text_mode(key(Char('d')), state))
  assert_eq(editor.headers.length(), 2)
  assert_eq(editor.headers[0].value.text(), "application/json!d")
  // `Ctrl+D` 才删整行（删掉第 1 行后剩 X-Legacy）
  ignore(handle_text_mode(key(Char('d'), ctrl=true), state))
  assert_eq(editor.headers.length(), 1)
  ignore(handle_text_mode(key(Char('d'), ctrl=true), state))
  assert_eq(editor.headers.length(), 0)
  assert_eq(editor.active, Tab)
}

///|
/// 标签切换不丢内容：`Ctrl+B` / `Ctrl+H` 在 body 与 headers 间切换，
/// 各自缓冲独立保留。
async test "content tab switching keeps both buffers" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Headers))
  assert_eq(editor.headers[0].key.text(), "Content-Type")
  editor.headers[0].value.insert_text("; charset=utf-8")
  ignore(handle_text_mode(key(Char('b'), ctrl=true), state))
  assert_eq(editor.tab, Some(Body))
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
  editor.body.insert('\n')
  editor.body.insert_text("more")
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  assert_eq(editor.headers[0].value.text(), "application/json; charset=utf-8")
  ignore(handle_text_mode(key(Char('b'), ctrl=true), state))
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }\nmore")
}

///|
/// 编辑是**就地**的（#53）：编辑态下右栏请求区变成表单，左栏请求树照旧可见。
async test "editor is painted in place in the right pane" {
  let state = open_login_editor()
  let layout = Layout::compute(80, 24)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: state.importer,
    file_picker: state.file_picker,
    env_editor: state.env_editor,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
    cookie_manager: None,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    history_view: None,
    history_entries: [],
    response_history: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    request_wrap: false,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: Dark,
    spinner_tick: 0,
  })
  let text = rows_text(screen)
  assert_true(screen.row_string(1).contains("Request · login (editing)"))
  assert_true(screen.row_string(2).contains("[Send]"))
  assert_true(text.contains("Workspace"))
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  // 内行 0 为 `[POST] + URL`，内行 1 为标签栏
  assert_true(screen.row_string(2).contains("[POST]"))
  assert_true(screen.row_string(2).contains("{{baseUrl}}/auth/login"))
  assert_true(screen.row_string(3).contains("▸ Body (raw)"))
  assert_true(screen.row_string(3).contains("Headers (6)"))
  assert_true(text.contains("Ctrl+s save"))
}

///|
/// Name 位于 Request 边框标题栏，`editor_caret_line` 返回 -1，`↑↓`/`Tab` 仍可切换。
async test "request name is editable from the editor title bar" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.name.text(), "login")
  assert_eq(edit_field_order(), [Name, Tab, Method, Url, Body])
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, Name)
  editor.active = Method
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, Name)
  assert_eq(editor_caret_line(editor), -1)
  // Name ↓ 回 Method；Method 上按 ↓ 是展开方法下拉（原有行为）
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Method)
  ignore(handle_text_mode(key(Down), state))
  assert_true(editor.method_menu_open)
  editor.close_method_menu()
  // Tab 顺序：Tab → Name → Method → Url
  editor.active = Tab
  editor.next_field()
  assert_eq(editor.active, Name)
  editor.next_field()
  assert_eq(editor.active, Method)
  editor.prev_field()
  assert_eq(editor.active, Name)
  editor.prev_field()
  assert_eq(editor.active, Tab)
  // 改名：清空后敲新名字，draft 与写回草稿都带上新名
  editor.active = Name
  clear_name(editor)
  editor.name.insert_text("sign in")
  assert_true(editor.is_dirty())
  assert_eq(editor.to_request_draft().name, "sign in")
  assert_eq(editor.to_draft().name, "sign in")
  // 名字清空时回退 URI 末段
  clear_name(editor)
  assert_eq(editor.to_request_draft().name, "login")
}

///|
/// Request 边框标题行聚焦 `Name` 时在顶边框画实时光标；空名占 `(unnamed)`。
async test "title bar renders the name caret in place" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Name
  let layout = Layout::compute(80, 24, editing=true)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.request_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: editor.tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: state.folds,
    request_cursor: 0,
    response_cursor: 0,
    detail_cursor: 0,
    response_hscroll: 0,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: Some(editor),
    filter_input: false,
    status: None,
    status_error: false,
    confirm_delete: None,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: None,
    file_picker: None,
    env_editor: None,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
    cookie_manager: None,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    history_view: None,
    history_entries: [],
    response_history: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    request_wrap: false,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: Dark,
    spinner_tick: 0,
  })
  assert_true(screen.row_string(1).contains("Request · login"))
  assert_true(screen.row_string(1).contains("(editing)"))
}

///|
/// 编辑态里 method / protocol / uri 在内行 0，headers 是结构化 k/v 表。
async test "in-place editor lays out the request row and kv table" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  let lines = editor_lines(editor)
  assert_true(lines[0].text().contains("[POST]"))
  assert_true(lines[0].text().contains("{{baseUrl}}/auth/login"))
  assert_true(lines[1].text().contains("▸ Body (raw)"))
  assert_true(lines[1].text().contains("Headers (6)"))
  assert_true(lines[2].text().contains("[raw]"))
  assert_eq(lines[3].text(), "{ \"user\": \"a\" }")
  editor.set_tab(Headers)
  editor.active = HeaderKey
  let kv = editor_lines(editor)
  assert_true(kv[1].text().contains("Body (raw)"))
  assert_true(kv[1].text().contains("▸ Headers (6)"))
  // 内置在最前面（第 2 行），`  Custom (2)` 分组标签 + 自定义行在后（第 3 行起）
  assert_eq(kv[2].text(), "▸ Builtin (6)")
  assert_eq(kv[3].text(), "  Custom (2)")
  assert_true(kv[4].text().contains("[*] Content-Type"))
  assert_true(kv[4].text().contains("application/json"))
  assert_true(kv[5].text().contains("[ ] X-Legacy"))
  assert_eq(editor_caret_line(editor), 4)
  // 聚焦 Builtin 折叠行时不叠加 `> ` 双箭头
  editor.active = BuiltinHeaders
  let focused_kv = editor_lines(editor)
  assert_eq(focused_kv[2].text(), "▸ Builtin (6)")
  assert_eq(focused_kv[2].spans[0].style, style_cursor)
}

///|
/// 请求方法下拉：`Space` / `Enter` 展开下拉框并用 `↑↓` 选择后回车确认。
/// （`←→` 在 method 上是输入框内移光标，Issue #92 之后不再轮转候选）
async test "method dropdown opens, navigates, and selects" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Method
  assert_eq(editor.verb(), "POST")
  // `←→` 移光标，不改值
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.verb_buf.caret, 3)
  assert_eq(editor.verb(), "POST")
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.verb_buf.caret, 4)
  assert_eq(editor.verb(), "POST")
  // Space 展开下拉菜单，高亮当前 POST（下标 1），↓ 移到 PUT 再到 PATCH，Enter 选中并跳到 Url
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_true(editor.method_menu_open)
  assert_eq(editor.method_menu_index, 1)
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Enter), state))
  assert_false(editor.method_menu_open)
  assert_eq(editor.verb(), "PATCH")
  assert_eq(editor.active, Url)
  // 再次打开后 Esc 只关闭下拉菜单，不退出编辑模式
  editor.active = Method
  ignore(handle_text_mode(key(Enter), state))
  assert_true(editor.method_menu_open)
  ignore(handle_text_mode(key(Escape), state))
  assert_false(editor.method_menu_open)
  assert_true(state.editor is Some(_))
}

///|
/// 请求方法下拉框渲染在 `[METHOD v]` 下方，且鼠标点击可直接选中对应方法。
async test "method dropdown renders and handles mouse click selection" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.open_method_menu()
  let layout = Layout::compute(80, 24)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.request_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.request_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: state.editor,
    filter_input: false,
    status: state.status,
    status_error: false,
    confirm_delete: None,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: None,
    file_picker: None,
    env_editor: None,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
    cookie_manager: None,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    history_view: None,
    history_entries: [],
    response_history: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    request_wrap: false,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: Dark,
    spinner_tick: 0,
  })
  let text = rows_text(screen)
  assert_true(text.contains("> POST"))
  assert_true(text.contains("DELETE"))
}

///|
/// URL 行编辑快捷键：`Ctrl+A` / `Ctrl+E` / `Ctrl+U` / `Ctrl+K` / `Ctrl+W` / `Ctrl+P`。
async test "url line editing shortcuts and ctrl+p scheme toggle" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Url
  // toggle_url_scheme 在无协议前缀时补上 https://，再切 http://，再切回 https://
  editor.url.move_end()
  editor.toggle_url_scheme()
  assert_eq(editor.url.text(), "https://{{baseUrl}}/auth/login")
  editor.toggle_url_scheme()
  assert_eq(editor.url.text(), "http://{{baseUrl}}/auth/login")
  editor.toggle_url_scheme()
  assert_eq(editor.url.text(), "https://{{baseUrl}}/auth/login")
  // Ctrl+W 向前删除一个路径段
  ignore(handle_text_mode(key(Char('w'), ctrl=true), state))
  assert_eq(editor.url.text(), "https://{{baseUrl}}/auth/")
  // Ctrl+A 跳到行首，Ctrl+K 删至行尾；恢复后再测 Ctrl+E / Ctrl+U
  ignore(handle_text_mode(key(Char('a'), ctrl=true), state))
  assert_eq(editor.url.caret, 0)
  ignore(handle_text_mode(key(Char('k'), ctrl=true), state))
  assert_eq(editor.url.text(), "")
  editor.url.insert_text("https://example.com/v1")
  ignore(handle_text_mode(key(Char('a'), ctrl=true), state))
  ignore(handle_text_mode(key(Right), state))
  ignore(handle_text_mode(key(Char('e'), ctrl=true), state))
  assert_eq(editor.url.caret, 22)
  ignore(handle_text_mode(key(Char('w'), ctrl=true), state))
  assert_eq(editor.url.text(), "https://example.com/")
  ignore(handle_text_mode(key(Char('u'), ctrl=true), state))
  assert_eq(editor.url.text(), "")
}

///|
/// 超长 URL 水平滚动时两侧显示 `‹` / `›` 溢出提示，且点击位置能反算光标。
async test "long url shows overflow indicators and maps click col to caret" {
  let editor = EditorState::from_prepared("p", {
    http_method: "GET",
    url: "https://api.example.com/v1/organizations/123/members?page=2&limit=50",
    redacted_url: "https://api.example.com/v1/organizations/123/members?page=2&limit=50",
    query_params: [],
    headers: [],
    header_items: [],
    disabled_builtins: [],
    body: None,
    body_config: BodyConfig::none(),
    auth: AuthConfig::none(),
    description: None,
    ws_message: "",
    ws_presets: [],
    request_settings: @collection.RequestSettings::empty(),
  })
  editor.active = Url
  // 光标在末尾时左侧应有 ‹
  let tail_lines = editor_lines(editor, max_width=30)
  assert_true(tail_lines[0].text().contains("‹"))
  // 光标移到开头时右侧应有 ›
  editor.url.move_home()
  let head_lines = editor_lines(editor, max_width=30)
  assert_true(head_lines[0].text().contains("›"))
  // 点击第 0 行第 11 列（`[GET] > ` 占 8 列，所以落在下标 3）
  assert_eq(url_caret_at_col(editor, 11, 30), 3)
}

///|
/// 就地编辑在 80×24 下画得下；`── response ───` 分隔行仍在固定行。
async test "in-place editor keeps the fixed response divider" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.body.move_end()
  for i = 0; i < 30; i = i + 1 {
    editor.body.insert('\n')
    editor.body.insert_text("line \{i}")
  }
  editor.active = Body
  let layout = Layout::compute(80, 24)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: state.importer,
    file_picker: state.file_picker,
    env_editor: state.env_editor,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
    cookie_manager: None,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    history_view: None,
    history_entries: [],
    response_history: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    request_wrap: false,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: Dark,
    spinner_tick: 0,
  })
  let text = rows_text(screen)
  assert_true(text.contains("Ctrl+s save"))
  assert_true(text.contains("Response"))
}

///|
/// 编辑态上下移动与标签切换：`Url` ↓ 到 `Tab`（显示 `>` 焦点标记）、`Tab` ←/→ 切标签
///（顺序 params → body → auth → headers → settings）、`Body` 首行 ↑ 回到 `Tab`、
/// `Tab` ↑ 回到 `Url`。
async test "editor up/down navigation and tab focus visibility" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.active, Url)
  assert_eq(editor_caret_line(editor), 0)
  // Url ↑ 回到标题行的 Name，Name ↓ 回 Method 行
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, Name)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Method)
  editor.close_method_menu()
  editor.active = Url
  // Url ↓ moves to Tab and shows focus marker
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Tab)
  assert_true(editor_lines(editor)[1].text().has_prefix("> "))
  // Left/Right on Tab switches in order: params -> body -> auth -> headers -> settings
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Auth))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Headers))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Params))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Body))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.tab, Some(Params))
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.tab, Some(Body))
  // Tab ↓ enters BodyMode, ↓ enters Body, Body first-line ↑ returns to BodyMode, ↑ returns to Tab, ↑ returns to Url
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, BodyMode)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Body)
  editor.body.move_home()
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, BodyMode)
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, Url)
}

///|
/// 长 URI 输入时围绕光标水平滚动，末尾光标始终可见；标签支持全部折叠。
async test "long uri scrolls horizontally and tabs can collapse to none" {
  let editor = EditorState::blank()
  editor.url.insert_text(
    "api.example.com/v1/organizations/acme/projects/12345/deployments/latest?verbose=true",
  )
  let lines = editor_lines(editor, max_width=40)
  assert_true(lines[0].text().contains("verbose=true"))
  editor.toggle_tab(Body)
  assert_eq(editor.tab, None)
  let collapsed = editor_lines(editor, max_width=80)
  assert_eq(collapsed.length(), 2)
  assert_true(collapsed[1].text().contains("Body"))
  assert_true(collapsed[1].text().contains("Headers (5)"))
  assert_true(collapsed[1].text().contains("Auth"))
  assert_true(collapsed[1].text().contains("Params"))
}

///|
/// 编辑器支持切到 auth 标签、轮转 auth 类型并输入认证信息，保存后自动带出请求头。
async test "editor supports configuring bearer, basic, and apikey auth" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  // Ctrl+T 切到 auth 标签
  ignore(handle_text_mode(key(Char('t'), ctrl=true), state))
  assert_eq(editor.tab, Some(Auth))
  // 从 Url ↓ 到 Tab，再 ↓ 到 AuthType
  editor.active = Tab
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, AuthType)
  // → 轮转到 bearer
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.auth_type, Bearer)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, AuthField1)
  editor.auth_token.insert_text("tok-xyz")
  assert_true(editor.is_dirty())
  let bearer_send = editor.to_send_request()
  assert_true(bearer_send.headers.contains(("Authorization", "Bearer tok-xyz")))
  // 切到 basic
  editor.active = AuthType
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.auth_type, Basic)
  editor.auth_username.insert_text("alice")
  editor.auth_password.insert_text("secret")
  let basic_send = editor.to_send_request()
  assert_true(
    basic_send.headers.contains(("Authorization", "Basic YWxpY2U6c2VjcmV0")),
  )
  // 切到 apikey (header -> query)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.auth_type, ApiKey)
  editor.auth_key.insert_text("X-Key")
  editor.auth_value.insert_text("k1")
  let apikey_header_send = editor.to_send_request()
  assert_true(apikey_header_send.headers.contains(("X-Key", "k1")))
  editor.active = AuthIn
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.auth_in, "query")
  let apikey_query_send = editor.to_send_request()
  assert_false(apikey_query_send.headers.contains(("X-Key", "k1")))
  assert_true(apikey_query_send.url.contains("X-Key=k1"))
  // Ctrl+S 保存并留在编辑器，Esc 退出回浏览
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  let draft_auth = state.details.unwrap().request.unwrap().auth
  assert_eq(draft_auth.auth_type, ApiKey)
  assert_eq(draft_auth.key, "X-Key")
}

///|
/// 浏览态切到 Auth 标签后再按 i，直接打开 auth 编辑区；下拉选择 auth 类型后按类型展示对应输入框与预览。
async test "auth tab preserves focus on edit, uses dropdown selector and preview" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  // 浏览态 `]` 切到 Auth 标签
  state.request_tab = Some(Auth)
  assert_eq(state.request_tab, Some(Auth))
  // 按 i 直接落到 auth 编辑区且聚焦 AuthType
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Auth))
  assert_eq(editor.active, AuthType)
  // 无 type 标签，直接是 `[none]` 下拉触发器（第 2 行）
  let lines0 = editor_lines(editor)
  assert_eq(lines0[2].text(), "> [none]")
  // 按 Enter 展开 auth 类型下拉框，↓ 移动到 bearer，Enter 选中并跳到 token 输入框
  ignore(handle_text_mode(key(Enter), state))
  assert_true(editor.auth_menu_open)
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Enter), state))
  assert_false(editor.auth_menu_open)
  assert_eq(editor.auth_type, Bearer)
  assert_eq(editor.active, AuthField1)
  editor.auth_token.insert_text("live-tok")
  let preview_lines = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(preview_lines.contains("[show secrets]"))
  assert_true(preview_lines.contains("→ Authorization: Bearer ********"))
  assert_false(preview_lines.contains("live-tok"))
  editor.toggle_auth_secrets()
  let shown_lines = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(shown_lines.contains("[hide secrets]"))
  assert_true(shown_lines.contains("→ Authorization: Bearer live-tok"))
}

///|
/// query 参数与 URL 双向同步：改 URL 更新 params；增改删 params 同步写回 URL，且可与 body 一起发送。
async test "params tab syncs bidirectionally with URL and sends alongside body" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  // 1. 在 URL 里加上 ?page=1&tag={{tag}}#top → params 自动同步
  editor.url.move_end()
  editor.url.insert_text("?page=1&tag={{tag}}#top")
  editor.sync_params_from_url()
  assert_eq(editor.params.length(), 2)
  assert_eq(editor.params[0].key.text(), "page")
  assert_eq(editor.params[0].value.text(), "1")
  assert_eq(editor.params[1].key.text(), "tag")
  assert_eq(editor.params[1].value.text(), "{{tag}}")
  // 2. Ctrl+Q 切到 params 标签，修改第 1 行 value 为 2 并新增一行 → URL 同步保留 #top
  ignore(handle_text_mode(key(Char('q'), ctrl=true), state))
  assert_eq(editor.tab, Some(Params))
  editor.active = ParamValue
  editor.param_index = 0
  ignore(handle_text_mode(key(Backspace), state))
  ignore(handle_text_mode(key(Char('2')), state))
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login?page=2&tag={{tag}}#top")
  // add_param 新增一行并输入 key/value
  editor.add_param()
  assert_eq(editor.active, ParamKey)
  for ch in "limit" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  for ch in "10" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(
    editor.url.text(),
    "{{baseUrl}}/auth/login?page=2&tag={{tag}}&limit=10#top",
  )
  // Ctrl+D 删除第 2 行 (`tag`) → URL 同步移除
  editor.param_index = 1
  ignore(handle_text_mode(key(Char('d'), ctrl=true), state))
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login?page=2&limit=10#top")
  // 与 body 一起生成发送请求和持久化草稿
  let send = editor.to_send_request()
  assert_true(send.url.contains("?page=2&limit=10#top"))
  assert_eq(send.body, Some("{ \"user\": \"a\" }"))
  let draft = editor.to_request_draft()
  assert_eq(draft.query_params, [("page", "2"), ("limit", "10")])
}

///|
/// body 模式选择：支持 none / raw / urlencoded / formdata (text/file) / file 切换与编辑。
async test "editor supports switching all body modes and editing file/formdata/urlencoded" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.body_mode, Raw)
  // 打开 body 模式下拉框，切到 urlencoded
  editor.active = BodyMode
  ignore(handle_text_mode(key(Enter), state))
  assert_true(editor.body_menu_open)
  ignore(handle_text_mode(key(Up), state))
  // 从 raw 移到 none，再按 body_mode_options 实际位置下移到 urlencoded
  let mut urlencoded_index = 0
  for i, label in body_mode_options() {
    if label == BodyMode::UrlEncoded.label() {
      urlencoded_index = i
    }
  }
  for _ in 0..<urlencoded_index {
    ignore(handle_text_mode(key(Down), state))
  }
  ignore(handle_text_mode(key(Enter), state))
  assert_false(editor.body_menu_open)
  assert_eq(editor.body_mode, UrlEncoded)
  assert_eq(editor.active, FormKey)
  for ch in "user" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, FormValue)
  for ch in "alice" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(editor.body_config().urlencoded, [("user", "alice")])
  // 切到 formdata 并切换字段类型为 file
  editor.active = BodyMode
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.body_mode, FormData)
  editor.add_form_row()
  editor.formdata[0].key.insert_text("avatar")
  editor.active = FormKind
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_eq(editor.formdata[0].kind, File)
  editor.active = FormValue
  editor.formdata[0].value.insert_text("./avatar.png")
  let fd = editor.body_config()
  assert_eq(fd.formdata, [{ key: "avatar", value: "./avatar.png", kind: File, }])
  // 切到 file 模式并填入带变量的路径
  editor.active = BodyMode
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.body_mode, File)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, BodyFile)
  editor.body_file.insert_text("{{dir}}/payload.json")
  let send = editor.to_send_request()
  assert_eq(send.body_config.mode, File)
  assert_eq(send.body_config.file_src, "{{dir}}/payload.json")
  assert_true(send.headers.contains(("Content-Type", "application/json")))
  // 切到 graphql 模式：query / variables 各一个多行文本框，Enter 换行
  editor.active = BodyMode
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.body_mode, GraphQL)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, GraphQLQuery)
  editor.graphql_query.insert_text("query { a }")
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, GraphQLVariables)
  editor.graphql_variables.insert_text("{\"id\":1}")
  let gql = editor.to_send_request()
  assert_eq(gql.body_config.mode, GraphQL)
  assert_eq(gql.body_config.graphql_query, "query { a }")
  assert_eq(gql.body_config.graphql_variables, "{\"id\":1}")
  assert_true(gql.headers.contains(("Content-Type", "application/json")))
  assert_eq(
    gql.body,
    Some("{\"query\":\"query { a }\",\"variables\":{\"id\":1}}"),
  )
  // 切到 none 模式
  editor.active = BodyMode
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.body_mode, None)
  assert_true(editor.to_send_request().body is None)
}

///|
/// 编辑态 headers 支持查看/隐藏内置请求头（mpost / auth / body 类型设置），不触发脏标记，并同步回浏览态。
async test "editor toggles builtin headers without marking dirty and reflects auth/body changes" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_false(editor.show_builtin_headers)
  // 切到 headers 标签，内置头切换行在最前面（第 2 行），按 Space 展开
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  editor.active = BuiltinHeaders
  assert_eq(editor_caret_line(editor), 2)
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_true(editor.show_builtin_headers)
  assert_false(editor.is_dirty())
  let shown_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(shown_text.contains("▸ Headers (6)"))
  assert_true(shown_text.contains("▾ Builtin (6)"))
  assert_true(shown_text.contains("(overridden)"))
  assert_true(shown_text.contains("User-Agent"))
  assert_false(shown_text.contains("[body content-type]"))
  assert_false(shown_text.contains("[mpost default]"))
  assert_true(shown_text.contains("  Custom (2)"))
  // 禁用自定义 Content-Type 后，内置 body Content-Type 自动恢复生效（不再显示 overridden）
  editor.active = HeaderCheck
  editor.header_index = 0
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_false(editor.headers[0].enabled)
  assert_true(editor.is_dirty())
  let after_uncheck = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(after_uncheck.contains("▸ Headers (6)"))
  assert_false(after_uncheck.contains("(overridden)"))
  // 勾选禁用 BuiltinItem（如 User-Agent）：不可输入编辑文本，只可切换勾选，且反映在 SendRequest.disabled_builtins 中
  editor.active = BuiltinItem
  editor.builtin_index = 4
  let before_ua = editor.builtin_headers()[4].key
  assert_eq(before_ua, "User-Agent")
  ignore(handle_text_mode(key(Char('x')), state))
  assert_eq(editor.builtin_headers()[4].key, "User-Agent")
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_false(editor.builtin_headers()[4].enabled)
  assert_true(editor.to_send_request().disabled_builtins.contains("user-agent"))
  // 再开启 Bearer auth 提供 Authorization
  editor.auth_type = Bearer
  editor.auth_token.insert_text("tok-edit")
  let live_text = editor_lines(editor, max_width=80)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(live_text.contains("▸ Headers (6)"))
  assert_true(live_text.contains("Auth (bearer)"))
  assert_true(live_text.contains("Bearer *******"))
  assert_false(live_text.contains("tok-edit"))
  editor.toggle_auth_secrets()
  let live_text_shown = editor_lines(editor, max_width=80)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(live_text_shown.contains("Bearer tok-edit"))
  // Esc 触发 UnsavedPrompt，按 s 保存并退出后，浏览态保留内置请求头展开状态与禁用内置头状态
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Char('s')), state))
  assert_true(state.editor is None)
  assert_true(state.show_builtin_headers)
  let send_after = state.details.unwrap().request.unwrap().to_send_request()
  assert_true(send_after.disabled_builtins.contains("user-agent"))
  assert_true(send_after.headers.contains(("Authorization", "Bearer tok-edit")))
  // 自定义 Content-Type 被禁用后，内置 body Content-Type 恢复生效
  assert_true(send_after.headers.contains(("Content-Type", "application/json")))
  // 若再将内置 Content-Type 也取消勾选，则不再发送 Content-Type 且列入 disabled_builtins
  state.toggle_builtin_header_by_name("Content-Type")
  let send_no_ct = state.details.unwrap().request.unwrap().to_send_request()
  assert_false(
    send_no_ct.headers.contains(("Content-Type", "application/json")),
  )
  assert_true(send_no_ct.disabled_builtins.contains("content-type"))
}

///|
/// 清空编辑器里的 name 缓冲（测试用：`Ctrl+U` 的等价动作）。
fn clear_name(editor : EditorState) -> Unit {
  editor.name.move_end()
  editor.name.kill_to_start()
}

///|
/// `file` / `formdata [file]` 路径格支持按 `Enter` 打开文件选择器浮层：
/// 支持 `{{var}}` / 相对路径文本输入，也支持 `↑↓` 从候选列表挑选并写回字段。
async test "editor file and formdata file fields open interactive file picker overlay" {
  let state = workspace_state()
  state.open_editor()
  guard state.editor is Some(editor) else { fail("expected editor") }
  // 1. file 模式：Enter 打开选择器，挂上 ListBodyFiles("")
  editor.set_tab(Body)
  select_body_file_mode(editor)
  assert_eq(editor.body_mode, File)
  assert_eq(editor.active, BodyFile)
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_true(state.pending_effect is Some(ListBodyFiles("")))
  state.apply_effect_outcome(EffectOutcome::listing(["a.bin", "payload.json"]))
  // 浮层能画出来
  let overlay_text = draw_text_of(state)
  assert_true(overlay_text.contains("pick file"))
  assert_true(overlay_text.contains("payload.json"))
  // ↓ 选中第二项并回车写回 body_file
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "payload.json")
  // 再次打开时预填当前路径，手输 {{var}} + 相对路径并回车覆盖
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(state.file_picker.unwrap().query.text(), "payload.json")
  for _ in 0..<12 {
    ignore(handle_text_mode(key(Backspace), state))
  }
  for ch in "{{dir}}/rel.bin" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.body_file.text(), "{{dir}}/rel.bin")
  // Esc 取消不改原值
  ignore(handle_text_mode(key(Enter), state))
  ignore(handle_text_mode(key(Backspace), state))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "{{dir}}/rel.bin")
  // 2. formdata 模式：file 行按 Enter 打开选择器，text 行按 Enter 仍新增一行
  select_body_formdata_mode(editor)
  assert_eq(editor.body_mode, FormData)
  editor.formdata[0].key.insert_text("avatar")
  editor.formdata[0].kind = File
  editor.active = FormValue
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  for ch in "./avatar.png" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.formdata[0].value.text(), "./avatar.png")
  // text 行可通过 add_form_row 新增一行
  editor.formdata[0].kind = Text
  editor.add_form_row()
  assert_true(state.file_picker is None)
  assert_eq(editor.formdata.length(), 2)
}

///|
/// 文件选择器支持目录切换：目录条目只导航不确认，最终只能选文件。
async test "file picker navigates directories and confirms file with dir prefix" {
  let state = workspace_state()
  state.open_editor()
  guard state.editor is Some(editor) else { fail("expected editor") }
  editor.set_tab(Body)
  select_body_file_mode(editor)
  assert_eq(editor.body_mode, File)
  assert_eq(editor.active, BodyFile)
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.pending_effect is Some(ListBodyFiles("")))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:/work", ["../", "docs/", "payload.json"]),
  )
  let picker = state.file_picker.unwrap()
  assert_eq(picker.dir, "")
  assert_true(draw_text_of(state).contains("pick file · D:/work"))
  // 光标 0 是 `../`，下移到 `docs/` 回车进入目录
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "docs/")
  assert_eq(picker.selected_path(), "")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_eq(picker.dir, "docs")
  assert_true(state.pending_effect is Some(ListBodyFiles("docs")))
  assert_eq(picker.files, [])
  assert_eq(editor.body_file.text(), "")
  // 子目录回执；进入后光标从 `../` 开始，标题显示绝对路径
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:/work/docs", ["../", "nested/", "inner.json"]),
  )
  let overlay_text = draw_text_of(state)
  assert_true(overlay_text.contains("pick file · D:/work/docs"))
  assert_true(overlay_text.contains("nested/"))
  assert_eq(picker.selected(), "../")
  // `../` 回上一级（docs -> 初始目录）
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_eq(picker.dir, "")
  assert_true(state.pending_effect is Some(ListBodyFiles("")))
  assert_eq(editor.body_file.text(), "")
  // 回到根目录列表，重新进入 docs 再选文件
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:/work", ["../", "docs/", "payload.json"]),
  )
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "docs")
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:/work/docs", ["../", "nested/", "inner.json"]),
  )
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "nested/")
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "inner.json")
  assert_eq(picker.selected_path(), "docs/inner.json")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "docs/inner.json")
}

///|
/// 文件选择器可以一路往上级走，并从 `..` 继续进入子目录。
async test "file picker goes to parent directory and supports nested parent paths" {
  let state = workspace_state()
  state.open_editor()
  guard state.editor is Some(editor) else { fail("expected editor") }
  editor.set_tab(Body)
  select_body_file_mode(editor)
  ignore(handle_text_mode(key(Enter), state))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "docs/"]))
  let picker = state.file_picker.unwrap()
  // 初始目录的 `../` 回到上级（dir = ".."）
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_eq(picker.dir, "..")
  assert_true(state.pending_effect is Some(ListBodyFiles("..")))
  assert_eq(editor.body_file.text(), "")
  state.apply_effect_outcome(
    EffectOutcome::listing(["../", "sub/", "above.json"]),
  )
  // 再上一级：../.. 
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "../..")
  assert_true(state.pending_effect is Some(ListBodyFiles("../..")))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "sub/"]))
  // 从 `../..` 进入 child 仍拼相对前缀
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "sub/")
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "../../sub")
  assert_true(state.pending_effect is Some(ListBodyFiles("../../sub")))
  assert_true(state.file_picker is Some(_))
}

///|
/// 手输路径优先于目录高亮：初始路径非空时回车仍直接确认，不会误进 `../`。
async test "file picker keeps typed path priority over directory rows" {
  let state = workspace_state()
  state.open_editor()
  guard state.editor is Some(editor) else { fail("expected editor") }
  editor.set_tab(Body)
  select_body_file_mode(editor)
  editor.body_file.set_text("typed.bin")
  ignore(handle_text_mode(key(Enter), state))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "docs/"]))
  assert_eq(state.file_picker.unwrap().selected(), "../")
  assert_false(state.file_picker.unwrap().prefer_selected)
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "typed.bin")
}

///|
/// `Ctrl+Enter` 在 body 多行字段上也是保存并发送，而不是插入换行；
/// Windows Terminal 未启用 win32-input-mode 时 `Ctrl+Enter` 发 LF，解码成
/// `Ctrl+J`，同样按保存并发送处理。
async test "ctrl+enter and legacy ctrl+j send from the body field" {
  let state = plain_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.active = Body
  ignore(handle_text_mode(key(Enter, ctrl=true), state))
  assert_true(state.editor is None)
  assert_true(state.pending_request() is Some(_))

  let state2 = plain_state()
  state2.view.move_to(1)
  state2.refresh_details_after_action()
  ignore(apply_action(Edit, state2))
  let editor2 = state2.editor.unwrap()
  editor2.active = Body
  ignore(handle_text_mode(key(Char('j'), ctrl=true), state2))
  assert_true(state2.editor is None)
  assert_true(state2.pending_request() is Some(_))
}

///|
/// Windows 盘符根上列出可用磁盘，选中 `C:/` 可以切盘；盘符根的 `../` 仍是自己。
async test "file picker switches Windows drives from a drive root" {
  let state = workspace_state()
  state.open_editor()
  guard state.editor is Some(editor) else { fail("expected editor") }
  editor.set_tab(Body)
  select_body_file_mode(editor)
  ignore(handle_text_mode(key(Enter), state))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:\\", ["../", "C:/", "D:/", "Users/"]),
  )
  let picker = state.file_picker.unwrap()
  assert_true(draw_text_of(state).contains("pick file · D:\\"))
  // 光标 0 是 `../`，下移到 `C:/` 回车切盘
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "C:/")
  assert_eq(picker.selected_path(), "")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_eq(picker.dir, "C:/")
  assert_true(state.pending_effect is Some(ListBodyFiles("C:/")))
  assert_eq(editor.body_file.text(), "")
  state.apply_effect_outcome(
    EffectOutcome::listing_in("C:/", ["../", "Users/", "Windows/"]),
  )
  assert_true(draw_text_of(state).contains("pick file · C:/"))
  // 从 C:/ 进入 Users/
  ignore(handle_text_mode(key(Down), state))
  assert_eq(picker.selected(), "Users/")
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "C:/Users")
  assert_true(state.pending_effect is Some(ListBodyFiles("C:/Users")))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("C:/Users", ["../", "notes.txt"]),
  )
  // C:/Users 的上一级回到 C:/
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "C:/")
  assert_true(state.pending_effect is Some(ListBodyFiles("C:/")))
  // C:/ 的上一级仍是 C:/
  state.apply_effect_outcome(
    EffectOutcome::listing_in("C:/", ["../", "Users/"]),
  )
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(picker.dir, "C:/")
  assert_true(state.pending_effect is Some(ListBodyFiles("C:/")))
  assert_true(state.file_picker is Some(_))
}

///|
/// 按 label 选中 body 模式，避免 BodyMode 新增选项后下标变化。
fn select_body_mode(editor : EditorState, mode : BodyMode) -> Unit {
  for i, label in body_mode_options() {
    if label == mode.label() {
      editor.select_body_index(i)
    }
  }
}

///|
fn select_body_file_mode(editor : EditorState) -> Unit {
  select_body_mode(editor, File)
}

///|
fn select_body_formdata_mode(editor : EditorState) -> Unit {
  select_body_mode(editor, FormData)
}

///|
/// `graphql` 的 variables 必须是合法 JSON：发送前拦下并给状态行提示，
/// 状态不转 `Sending`；改成合法 JSON 后再按 Enter 才发得出去。
async test "graphql variables 非 JSON 时发送前拦下并给状态行提示" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.switch_body_mode(GraphQL)
  editor.graphql_query.set_text("query { a }")
  editor.graphql_variables.set_text("{id: 7")
  // `Ctrl+S` 保存草稿并留在编辑态
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_eq(state.draft.unwrap().body_config.graphql_variables, "{id: 7")
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  // 内容行能看到非法提示
  let text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(text.contains("graphql variables is not valid JSON"))
  // 发送前拦下
  ignore(apply_action(Send, state))
  assert_eq(state.response, Idle)
  assert_eq(state.status, Some("graphql variables is not valid JSON"))
  assert_true(state.status_error)
  // 改成合法 JSON 后能发出去
  ignore(apply_action(Edit, state))
  let editor2 = state.editor.unwrap()
  editor2.graphql_variables.set_text("{\"id\": 7}")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  ignore(handle_text_mode(key(Escape), state))
  ignore(apply_action(Send, state))
  assert_eq(state.response, Sending)
}

///|
/// `graphql` 的 query 里 `{{var}}` 与其它字段同一条插值路径：未定义变量标出来，
/// 已定义的照常展开。
async test "graphql query / variables 参与变量插值" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.switch_body_mode(GraphQL)
  editor.graphql_query.set_text("query { user(id: {{nope}}) { name } }")
  editor.graphql_variables.set_text("{\"page\": \"{{page}}\"}")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  ignore(handle_text_mode(key(Escape), state))
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  assert_true(details.undefined_vars.contains("nope"))
  let body = details.request.unwrap().body.unwrap()
  assert_true(body.contains("query { user(id: {{nope}}) { name } }"))
  assert_true(body.contains("\"variables\":{\"page\":\"1\"}"))
}

///|
/// `graphql` 编辑态画两块多行框（`query` / `variables`），光标行号与
/// `editor_caret_line` 对齐。
async test "graphql 编辑态渲染 query / variables 两块并定位光标行" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.switch_body_mode(GraphQL)
  editor.graphql_query.set_text("query {\n  a\n}")
  editor.graphql_variables.set_text("{\"id\":1}")
  editor.active = GraphQLQuery
  editor.graphql_query.move_home()
  let lines = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(lines.contains("[graphql]"))
  assert_true(lines.contains("> query:"))
  assert_true(lines.contains("variables:"))
  assert_true(lines.contains("{\"id\":1}"))
  // 行 2 = `[graphql]`，行 3 = `query:` 标签，行 4 起是 query 内容
  assert_eq(editor_caret_line(editor), 4)
  assert_true(editor_lines(editor)[3].text().has_prefix("> query:"))
  // Tab 到 variables：行 7 是 `variables:` 标签，行 8 是它的第 0 行
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, GraphQLVariables)
  assert_eq(editor_caret_line(editor), 8)
  assert_true(editor_lines(editor)[7].text().has_prefix("> variables:"))
}

///|
/// 模板校验：variables 里带 `{{var}}` 时不该被判成非法 JSON（`Ctrl+S` 保存照常）。
async test "graphql variables 里带 {{var}} 占位时不算非法 JSON" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.switch_body_mode(GraphQL)
  editor.graphql_query.set_text("query { a }")
  editor.graphql_variables.set_text("{\"id\": {{userId}}, \"page\": {{page}}}")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  assert_false(state.status_error)
  // 真正歪掉的（不是占位）还是要拦
  assert_eq(
    graphql_variables_template_error("{\"id\": {{userId}}"),
    Some("graphql variables is not valid JSON"),
  )
  assert_eq(graphql_variables_template_error("{\"id\": {{userId}}}"), None)
}

///|
/// 编辑态取消勾选内置头会标记脏状态，并在保存草稿里携带 `disabled_builtins`；
/// 浏览态在工作区请求上切换内置头也会立刻挂出 `SaveRequest` 落盘，且不丢原请求已有的禁用项。
async test "disabled_builtins persists through editor and browse toggle" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("http://127.0.0.1:1/ping"),
  ).with_disabled_builtins(["User-Agent"])
  let item = @collection.Item::new("ping", Some(req)).with_id(
    "req-builtin-0001",
  )
  let collection = @collection.Collection::new(
    "ws",
    [item],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(
    collection,
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  // 1. 初始加载就能读到持久化的 user-agent 禁用项
  assert_eq(state.details.unwrap().request.unwrap().disabled_builtins, [
    "user-agent",
  ])
  // 2. 浏览态再禁用 Accept：保留 user-agent 并挂 SaveRequest，回执落地后不标脏
  state.toggle_builtin_header_by_name("Accept")
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.disabled_builtins, ["user-agent", "accept"])
  let persisted = @collection.Collection::new(
    "ws",
    [
      @collection.Item::new(
        "ping",
        Some(req.with_disabled_builtins(draft.disabled_builtins)),
      ).with_id("req-builtin-0001"),
    ],
    [],
    Json::object(Map([])),
  )
  state.apply_effect_outcome(EffectOutcome::done(collection=Some(persisted)))
  // 3. 进编辑态切换 Connection：未改前不脏，切换后 is_dirty 为真，Esc 保存携带 disabled_builtins
  state.open_editor()
  let editor = state.editor.unwrap()
  assert_false(editor.is_dirty())
  editor.toggle_builtin_by_name("Connection")
  assert_true(editor.is_dirty())
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(saved)) else {
    fail("expected SaveRequest effect after editor commit")
  }
  assert_eq(saved.disabled_builtins, ["user-agent", "accept", "connection"])
}

///|
/// Issue #92：method 是可输入下拉——直接键入自定义方法名，`verb()` 归一化成大写，
/// `to_draft` 里带出去也是它；非法字符（空格 / 控制符）丢弃并给状态行红字。
async test "custom method can be typed directly in the editor" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Method
  ignore(handle_text_mode(key(Char('u'), ctrl=true), state))
  assert_eq(editor.verb_buf.text(), "")
  for ch in "propfind" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(editor.verb_buf.text(), "PROPFIND")
  assert_eq(editor.verb(), "PROPFIND")
  assert_eq(editor.to_draft().http_method, "PROPFIND")
  // 非法字符（空格 / 换行）不进缓冲，状态行给红字
  ignore(handle_text_mode(key(Char(' ')), state))
  ignore(handle_text_mode(key(Char('\n')), state))
  assert_eq(editor.verb(), "PROPFIND")
  assert_true(state.status.unwrap().contains("invalid method"))
  assert_true(state.status_error)
  // Backspace 删一个字符
  ignore(handle_text_mode(key(Backspace), state))
  assert_eq(editor.verb(), "PROPFIN")
}

///|
/// Issue #92：自定义方法不会被 `←→` / 开菜单回车抹成 `GET`。
async test "custom method survives arrows and method menu" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Method
  editor.set_verb_text("MKCOL")
  // `←→`：自定义方法不在 7 项候选里，保持原值
  ignore(handle_text_mode(key(Left), state))
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.verb(), "MKCOL")
  // 开菜单：当前值不在候选里则无高亮，回车不改值
  editor.open_method_menu()
  assert_eq(editor.method_menu_index, -1)
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.verb(), "MKCOL")
  assert_false(editor.method_menu_open)
  // 菜单打开时直接键入字符：关菜单并把字符插进缓冲
  editor.active = Method
  editor.set_verb_text("")
  editor.open_method_menu()
  ignore(handle_text_mode(key(Char('c')), state))
  assert_false(editor.method_menu_open)
  assert_eq(editor.verb(), "C")
}

///|
/// Issue #92：粘贴进 Method 落进方法缓冲（不再写进临时空缓冲丢掉）；
/// 只保留合法 tchar，转大写，截到 32 位。
async test "paste into method field keeps the text" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Method
  state.handle_paste("  propfind  ")
  // 前后空格（非法字符）丢弃，小写转大写，插到光标处（此刻在末尾）
  assert_eq(editor.verb(), "POSTPROPFIND")
  editor.set_verb_text("")
  state.handle_paste("x-cre/y\nzz")
  assert_eq(editor.verb(), "X-CREYZZ")
  // 超 32 位截断
  editor.set_verb_text("")
  state.handle_paste("A" + "BCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
  assert_eq(editor.verb().length(), 32)
}

///|
/// Issue #92：非法 / 超长方法拦在保存前，编辑态保留并把焦点挪回 method。
async test "invalid method blocks commit and stays in editor" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = Url
  editor.verb_buf.set_text("BAD VERB")
  assert_true(editor.verb_error() is Some(_))
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_true(state.status.unwrap().contains("invalid method"))
  assert_eq(editor.active, Method)
  // 空串回退 GET，不报错也不拦；Esc 弹出 Unsaved Changes 选 s 保存离开
  editor.verb_buf.set_text("")
  assert_eq(editor.verb_error(), None)
  assert_eq(editor.verb(), "GET")
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Char('s')), state))
  assert_true(state.editor is None)
  assert_eq(state.details.unwrap().request.unwrap().http_method, "GET")
}

///|
/// Issue #92：`append_verb_char` / `clear_verb` / `backspace_verb` 的边界。
async test "append_verb_char / clear_verb unit" {
  let editor = EditorState::blank()
  editor.clear_verb()
  assert_eq(editor.verb_buf.text(), "")
  assert_true(editor.append_verb_char('p'))
  assert_true(editor.append_verb_char('-'))
  assert_false(editor.append_verb_char(' '))
  assert_false(editor.append_verb_char('\r'))
  assert_eq(editor.verb_buf.text(), "P-")
  editor.backspace_verb()
  assert_eq(editor.verb_buf.text(), "P")
  editor.clear_verb()
  assert_eq(editor.verb(), "GET")
  // 32 位上限
  for _i = 0; _i < 40; _i = _i + 1 {
    ignore(editor.append_verb_char('a'))
  }
  assert_eq(editor.verb_buf.text().length(), 32)
  assert_eq(editor.verb_error(), None)
}

///|
/// 编辑态 auth 输入框默认显示 `*`：继续输入仍写入真实缓冲，光标按字符对齐；
/// 点 `[show secrets]` 后显示原文。
async test "auth editor masks secret inputs while editing and reveals on toggle" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.tab = Some(Auth)
  editor.auth_type = Basic
  editor.auth_username.insert_text("alice")
  editor.auth_password.insert_text("pa55")
  editor.active = AuthField2
  let masked_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(masked_text.contains("alice"))
  assert_true(masked_text.contains("*****"))
  assert_false(masked_text.contains("pa55"))
  assert_true(masked_text.contains("[show secrets]"))
  ignore(handle_text_mode(key(Char('x')), state))
  assert_eq(editor.auth_password.text(), "pa55x")
  let typed_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_false(typed_text.contains("pa55x"))
  assert_true(typed_text.contains("******"))
  editor.toggle_auth_secrets()
  let shown_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(shown_text.contains("pa55x"))
  assert_true(shown_text.contains("[hide secrets]"))
  // ApiKey 的 key/value 同样默认遮蔽
  editor.toggle_auth_secrets()
  editor.auth_type = ApiKey
  editor.auth_key.insert_text("X-Key")
  editor.auth_value.insert_text("k1")
  let apikey_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_false(apikey_text.contains("X-Key"))
  assert_false(apikey_text.contains("k1"))
  assert_true(apikey_text.contains("*****"))
  assert_true(apikey_text.contains("**"))
}

///|
/// 请求头已有 1 条或多条时，`+ Add` 行始终存在；键盘 `↓`/`Tab` 可落到 `[-]` 删除按钮与 `+ Add` 行。
async test "persistent + Add row and [-] delete button work by keyboard" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.headers.length(), 2)
  // 删除到只剩 1 条 header 后仍展示 `+ Add` 与 `[-]`
  editor.active = HeaderKey
  editor.header_index = 0
  ignore(handle_text_mode(key(Char('d'), ctrl=true), state))
  assert_eq(editor.headers.length(), 1)
  let rendered_one = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(rendered_one.contains("+ Add"))
  assert_true(rendered_one.contains("[-]"))
  // ↓ 落到 `+ Add`，Enter 新增第 2 条
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, HeaderAdd)
  // `+ Add` 行不再把 `a` 当成新增快捷键，只响应 Enter / Space / 鼠标点击
  ignore(handle_text_mode(key(Char('a')), state))
  assert_eq(editor.headers.length(), 1)
  assert_eq(editor.active, HeaderAdd)
  let lines = editor_lines(editor)
  let mut add_row : Int32 = -1
  for i, line in lines {
    if line.text().contains("> + Add") {
      add_row = i
    }
  }
  assert_true(add_row >= 2)
  assert_eq(editor_caret_line(editor), add_row)
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.headers.length(), 2)
  assert_eq(editor.header_index, 1)
  assert_eq(editor.active, HeaderKey)
  assert_true(editor.cell_editing)
  // 输入 key/value 后 Tab 到 `[-]`（HeaderDelete），再 Tab 到 `+ Add`，Space 继续新增第 3 条
  ignore(handle_text_mode(key(Char('X')), state))
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderValue)
  ignore(handle_text_mode(key(Char('2')), state))
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderDelete)
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderAdd)
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_eq(editor.headers.length(), 3)
  assert_eq(editor.header_index, 2)
  assert_eq(editor.active, HeaderKey)
  assert_true(editor.cell_editing)
  assert_eq(editor.headers[1].key.text(), "X")
  assert_eq(editor.headers[1].value.text(), "2")
  // Shift+Tab 回到上一个字段 `[-]`，Enter 删除第 2 条
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderValue)
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, HeaderDelete)
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.headers.length(), 2)
}

///|
/// query 参数表始终保留 `+ Add` 行：已有参数时 `↓` / `Tab` 可落到 `+ Add`，
/// `Enter` / `Space` 继续新增并聚焦 key 格，`a` 不再触发新增。
async test "persistent params + Add row works by keyboard" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('q'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Params))
  // 空表时也渲染 `+ Add`；焦点在标签行时 `> ` 落在该行
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, Tab)
  let empty_text = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(empty_text.contains("> + Add"))
  // ↓ 空表直接新增第一条并进入 key 单元格
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.params.length(), 1)
  assert_eq(editor.active, ParamKey)
  assert_true(editor.cell_editing)
  for ch in "page" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamValue)
  for ch in "1" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  // Tab 从 ParamValue 落到 + Add；光标行对齐 `> + Add`
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamAdd)
  let lines = editor_lines(editor)
  let mut add_row : Int32 = -1
  for i, line in lines {
    if line.text().contains("> + Add") {
      add_row = i
    }
  }
  assert_true(add_row >= 2)
  assert_eq(editor_caret_line(editor), add_row)
  // Enter 新增第二条
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.params.length(), 2)
  assert_eq(editor.param_index, 1)
  assert_eq(editor.active, ParamKey)
  assert_true(editor.cell_editing)
  for ch in "limit" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  for ch in "10" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  // Tab 到 + Add，Space 新增第三条
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamAdd)
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_eq(editor.params.length(), 3)
  assert_eq(editor.param_index, 2)
  assert_eq(editor.active, ParamKey)
  assert_true(editor.cell_editing)
  for ch in "tag" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  for ch in "x" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login?page=1&limit=10&tag=x")
  // Tab 到 + Add 后，`a` 不再触发新增；仍可用 Enter 新增
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamAdd)
  ignore(handle_text_mode(key(Char('a')), state))
  assert_eq(editor.params.length(), 3)
  assert_eq(editor.active, ParamAdd)
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(editor.params.length(), 4)
  assert_eq(editor.param_index, 3)
  assert_eq(editor.active, ParamKey)
  assert_true(editor.cell_editing)
  ignore(handle_text_mode(key(Tab), state))
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamAdd)
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, ParamValue)
  assert_eq(editor.param_index, 3)
  // Tab 经 `+ Add` 离开内容区，Shift+Tab 回到 `+ Add`
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, ParamAdd)
  ignore(handle_text_mode(key(Tab), state))
  assert_eq(editor.active, Tab)
  ignore(handle_text_mode(key(Tab, shift=true), state))
  assert_eq(editor.active, ParamAdd)
}

///|
/// 激活 key 格时末尾光标占位不能挤动冒号和右侧 value（Headers / Params 对齐一致）。
async test "active key cell keeps colon and value aligned" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  editor.active = HeaderKey
  editor.header_index = 0
  let row = editor_caret_line(editor)
  let key_text = editor_lines(editor)[row].text()
  let key_prefix = match key_text.split_once(":") {
    Some((prefix, _)) => prefix.to_owned()
    None => ""
  }
  editor.active = HeaderValue
  let val_text = editor_lines(editor)[row].text()
  let val_prefix = match val_text.split_once(":") {
    Some((prefix, _)) => prefix.to_owned()
    None => ""
  }
  assert_eq(key_prefix, val_prefix)
  // Params 同样不因 key 激活而右移冒号后的 value
  ignore(handle_text_mode(key(Char('q'), ctrl=true), state))
  editor.add_param()
  for ch in "page" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  for ch in "1" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  editor.cell_editing = false
  editor.active = ParamKey
  editor.param_index = 0
  let p_row = editor_caret_line(editor)
  let p_key_text = editor_lines(editor)[p_row].text()
  let p_key_prefix = match p_key_text.split_once(":") {
    Some((prefix, _)) => prefix.to_owned()
    None => ""
  }
  editor.active = ParamValue
  let p_val_text = editor_lines(editor)[p_row].text()
  let p_val_prefix = match p_val_text.split_once(":") {
    Some((prefix, _)) => prefix.to_owned()
    None => ""
  }
  assert_eq(p_key_prefix, p_val_prefix)
}

///|
/// 结构化 k/v 行支持 `←→` 在列间切换（非单元格编辑态），单元格编辑态下仍移光标。
async test "arrow keys move between key and value columns" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  editor.cell_editing = false
  editor.active = HeaderKey
  editor.header_index = 0
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.active, HeaderValue)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.active, HeaderDelete)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, HeaderValue)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, HeaderKey)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, HeaderCheck)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.active, HeaderKey)
  // 单元格编辑态下箭头仍移动光标，不切格
  editor.cell_editing = true
  editor.headers[0].key.caret = 5
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, HeaderKey)
  assert_eq(editor.headers[0].key.caret, 4)
  // Params：key ↔ value
  ignore(handle_text_mode(key(Char('q'), ctrl=true), state))
  editor.add_param()
  for ch in "page" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Tab), state))
  for ch in "1" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  editor.cell_editing = false
  editor.active = ParamKey
  editor.param_index = 0
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.active, ParamValue)
  ignore(handle_text_mode(key(Right), state))
  assert_eq(editor.active, ParamValue)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, ParamKey)
  ignore(handle_text_mode(key(Left), state))
  assert_eq(editor.active, ParamKey)
}

///|
/// `Ctrl+N` 在 Headers / Params / 表单表格里直接新增一行并聚焦 key 格。
async test "ctrl+n adds a new row in structured tables" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  let headers_before = editor.headers.length()
  editor.active = HeaderKey
  editor.cell_editing = true
  ignore(handle_text_mode(key(Char('n'), ctrl=true), state))
  assert_eq(editor.headers.length(), headers_before + 1)
  assert_eq(editor.header_index, headers_before)
  assert_eq(editor.active, HeaderKey)
  assert_true(editor.cell_editing)
  // Params
  ignore(handle_text_mode(key(Char('q'), ctrl=true), state))
  editor.add_param()
  let params_before = editor.params.length()
  editor.active = ParamValue
  editor.param_index = 0
  editor.cell_editing = true
  ignore(handle_text_mode(key(Char('n'), ctrl=true), state))
  assert_eq(editor.params.length(), params_before + 1)
  assert_eq(editor.param_index, params_before)
  assert_eq(editor.active, ParamKey)
  assert_true(editor.cell_editing)
  // urlencoded 表单
  ignore(handle_text_mode(key(Char('b'), ctrl=true), state))
  editor.select_body_index(body_mode_options().search("urlencoded").unwrap())
  let form_before = editor.urlencoded.length()
  editor.active = FormValue
  editor.form_index = 0
  editor.cell_editing = true
  ignore(handle_text_mode(key(Char('n'), ctrl=true), state))
  assert_eq(editor.urlencoded.length(), form_before + 1)
  assert_eq(editor.active, FormKey)
  assert_true(editor.cell_editing)
}
