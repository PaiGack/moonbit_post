///|
/// P3 请求编辑（内存态）单测：请求行同行 + 结构化 k/v headers + 单选标签。

///|
/// 造一个编辑器：选中 login 那条请求（光标在 `visible` 第 1 行）。
fn open_login_editor() -> AppState {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  state
}

///|
/// `i` 进入编辑模式，字段预填成 collection 里的**原文**（`{{var}}` 留着）：
/// headers 拆成独立 k/v 缓冲，不是一整段字符串。
async test "i opens the editor with the raw request filled in" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.path, "auth/login")
  assert_eq(editor.verb, "POST")
  assert_eq(editor.scheme, "")
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.url_text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.headers.length(), 1)
  assert_eq(editor.headers[0].key.text(), "Content-Type")
  assert_eq(editor.headers[0].value.text(), "application/json")
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
  assert_eq(editor.tab, Some(RequestTab::Body))
}

///|
/// 光标落在文件夹行上按 `i`：没请求可编辑，空操作。
async test "edit on a folder row is a no-op" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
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
  ignore(handle_text_mode(key(@input.KeyCode::Backspace), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('/')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('v')), state))
  assert_eq(state.editor.unwrap().url.text(), "{{baseUrl}}/auth/logi/v")
  // Tab 从 Url 到标签行后的内容字段
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(state.editor.unwrap().active, EditField::Body)
  ignore(handle_text_mode(key(@input.KeyCode::Tab, shift=true), state))
  assert_eq(state.editor.unwrap().active, EditField::Url)
}

///|
/// `Ctrl+S` 存草稿：详情面板换成草稿内容，`pending_request` 也走草稿。
async test "ctrl+s saves the draft and overrides the request" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  for i = 0; i < 200; i = i + 1 {
    editor.url.backspace()
  }
  editor.url.insert_text("{{baseUrl}}/auth/v2_login")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.editor is None)
  let details = state.details.unwrap()
  let request = details.request.unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/auth/v2_login")
  ignore(apply_action(Action::Send, state))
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
  editor.set_tab(RequestTab::Headers)
  editor.headers.push(HeaderRow::from_pair("X-Trace", "{{trace}}"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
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
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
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
/// #53：`Esc` 是**保存并退出**编辑模式，不是取消。
async test "escape commits the edit and enter then sends it" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?v=2")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.editor is None)
  assert_true(state.details.unwrap().request.unwrap().url.has_suffix("?v=2"))
  ignore(apply_action(Action::Send, state))
  let send = state.pending_request().unwrap()
  assert_true(send.url.has_suffix("/auth/login?v=2"))
}

///|
/// 没改过就按 `Esc`：只退出编辑模式，不挂落盘。
async test "escape on an unchanged editor queues nothing" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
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
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("/v2")
  ignore(handle_text_mode(key(@input.KeyCode::Enter, ctrl=true), state))
  assert_true(state.editor is None)
  guard state.pending_effect is Some(Effect::SaveRequest(_)) else {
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
  assert_eq(state.response, ResponseState::Sending)
}

///|
/// `Ctrl+Enter` 在一次性入口（没有后端）上：提交完直接发。
async test "ctrl+enter without a backend sends right away" {
  let state = plain_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?q=1")
  ignore(handle_text_mode(key(@input.KeyCode::Enter, ctrl=true), state))
  assert_true(state.editor is None)
  let send = state.pending_request().unwrap()
  assert_true(send.url.has_suffix("?q=1"))
}

///|
/// 编辑器是模态的：开着时 `q` 只是输入字符，不退出。
async test "editor swallows keys that would otherwise quit" {
  let state = open_login_editor()
  let quit = handle_text_mode(key(@input.KeyCode::Char('q')), state)
  assert_eq(quit, Some(false))
  assert_true(state.editor.unwrap().url.text().has_suffix("q"))
  assert_eq(
    handle_text_mode(key(@input.KeyCode::Char('c'), ctrl=true), state),
    Some(true),
  )
}

///|
/// 结构化 k/v 编辑：key 与 value 各自独立缓冲，`Tab` 在两格间移动，
/// `Ctrl+D` 删当前 header 行，`d` 与 `Backspace` 都是普通输入/退格。
async test "structured header key value editing" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(@input.KeyCode::Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.active, EditField::Url)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_eq(editor.active, EditField::Tab)
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, EditField::HeaderKey)
  ignore(handle_text_mode(key(@input.KeyCode::Char('X')), state))
  assert_eq(editor.headers[0].key.text(), "Content-TypeX")
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(editor.active, EditField::HeaderValue)
  ignore(handle_text_mode(key(@input.KeyCode::Char('!')), state))
  assert_eq(editor.headers[0].value.text(), "application/json!")
  // `d` 是普通字符，不删行
  ignore(handle_text_mode(key(@input.KeyCode::Char('d')), state))
  assert_eq(editor.headers.length(), 1)
  assert_eq(editor.headers[0].value.text(), "application/json!d")
  // `Ctrl+D` 才删整行
  ignore(handle_text_mode(key(@input.KeyCode::Char('d'), ctrl=true), state))
  assert_eq(editor.headers.length(), 0)
  assert_eq(editor.active, EditField::Tab)
}

///|
/// 标签切换不丢内容：`Ctrl+B` / `Ctrl+H` 在 body 与 headers 间切换，
/// 各自缓冲独立保留。
async test "content tab switching keeps both buffers" {
  let state = open_login_editor()
  ignore(handle_text_mode(key(@input.KeyCode::Char('h'), ctrl=true), state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.headers[0].key.text(), "Content-Type")
  editor.headers[0].value.insert_text("; charset=utf-8")
  ignore(handle_text_mode(key(@input.KeyCode::Char('b'), ctrl=true), state))
  assert_eq(editor.tab, Some(RequestTab::Body))
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
  editor.body.insert('\n')
  editor.body.insert_text("more")
  ignore(handle_text_mode(key(@input.KeyCode::Char('h'), ctrl=true), state))
  assert_eq(editor.headers[0].value.text(), "application/json; charset=utf-8")
  ignore(handle_text_mode(key(@input.KeyCode::Char('b'), ctrl=true), state))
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
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    importer: state.importer,
    env_editor: state.env_editor,
  })
  let text = rows_text(screen)
  assert_true(text.contains("[edit] [SEND]"))
  assert_false(text.contains("workspace"))
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  // 请求行 method / protocol 同行，URI 独占第 2 行，标签在第 3 行
  assert_true(screen.row_string(1).contains("[POST v]"))
  assert_true(screen.row_string(1).contains("(as-is) v]"))
  assert_true(screen.row_string(2).contains("{{baseUrl}}/auth/login"))
  // 标签行
  assert_true(screen.row_string(3).contains("[- body]"))
  assert_true(screen.row_string(3).contains("[+ headers (1)]"))
  assert_true(text.contains("esc save"))
}

///|
/// 编辑态里 method / protocol / uri 在同一行，headers 是结构化 k/v 表。
async test "in-place editor lays out the request row and kv table" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  let lines = editor_lines(editor)
  assert_true(lines[0].text().contains("[POST v]"))
  assert_true(lines[0].text().contains("(as-is) v]"))
  assert_true(lines[1].text().contains("{{baseUrl}}/auth/login"))
  assert_true(lines[2].text().contains("[- body]"))
  assert_true(lines[2].text().contains("[+ headers (1)]"))
  assert_eq(lines[4].text(), "{ \"user\": \"a\" }")
  editor.set_tab(RequestTab::Headers)
  editor.active = EditField::HeaderKey
  let kv = editor_lines(editor)
  assert_true(kv[2].text().contains("[+ body]"))
  assert_true(kv[2].text().contains("[- headers (1)]"))
  assert_true(kv[4].text().contains("Content-Type"))
  assert_true(kv[4].text().contains("application/json"))
  assert_eq(editor_caret_line(editor), 4)
}

///|
/// 下拉字段：`←→` / 空格在候选里轮转，不是在文本里塞字符。
async test "method and protocol are dropdowns, not free text" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.active = EditField::Method
  assert_eq(editor.verb, "POST")
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.verb, "PUT")
  ignore(handle_text_mode(key(@input.KeyCode::Left), state))
  assert_eq(editor.verb, "POST")
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  assert_eq(editor.verb, "PUT")
  ignore(handle_text_mode(key(@input.KeyCode::Char('x')), state))
  assert_eq(editor.verb, "PUT")
  editor.active = EditField::Scheme
  assert_eq(editor.scheme, "")
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.scheme, "https")
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.scheme, "http")
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.scheme, "")
}

///|
/// 协议 + uri 拼回完整 url。
async test "protocol dropdown composes the url" {
  assert_eq(compose_url("https", "example.com/x"), "https://example.com/x")
  assert_eq(compose_url("http", "example.com/x"), "http://example.com/x")
  assert_eq(
    compose_url("https", "http://example.com/x"),
    "https://example.com/x",
  )
  assert_eq(compose_url("", "{{baseUrl}}/login"), "{{baseUrl}}/login")
  assert_eq(compose_url("", "http://example.com/x"), "http://example.com/x")
  assert_eq(split_url_scheme("https://a/b"), ("https", "a/b"))
  assert_eq(split_url_scheme("http://a/b"), ("http", "a/b"))
  assert_eq(split_url_scheme("a/b"), ("", "a/b"))
}

///|
/// 编辑器里的协议下拉改完，保存出去的 url 跟着变。
async test "changing the protocol dropdown changes the saved url" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.scheme, "")
  editor.active = EditField::Scheme
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.scheme, "https")
  assert_eq(editor.url_text(), "https://{{baseUrl}}/auth/login")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  guard state.draft is Some(draft) else { fail("expected a memory draft") }
  assert_eq(draft.url, "https://{{baseUrl}}/auth/login")
  assert_eq(draft.http_method, "POST")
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
  editor.active = EditField::Body
  let layout = Layout::compute(80, 24)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    importer: state.importer,
    env_editor: state.env_editor,
  })
  let text = rows_text(screen)
  assert_true(text.contains("esc save"))
  assert_true(screen.row_string(8).contains("── response  ● idle"))
}

///|
/// 编辑态上下移动与标签切换：`Url` ↓ 到 `Tab`（显示 `>` 焦点标记）、`Tab` ←/→ 切标签、
/// `Body` 首行 ↑ 回到 `Tab`、`Tab` ↑ 回到 `Url`。
async test "editor up/down navigation and tab focus visibility" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.active, EditField::Url)
  assert_eq(editor_caret_line(editor), 1)
  // Url ↑ moves to Method, Method ↑ stays on Method
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, EditField::Method)
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, EditField::Method)
  // Method ↓ moves to Url, Url ↓ moves to Tab and shows focus marker
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, EditField::Url)
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, EditField::Tab)
  assert_true(editor_lines(editor)[2].text().has_prefix("> "))
  // Left/Right on Tab switches between body and headers without leaving Tab
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.active, EditField::Tab)
  ignore(handle_text_mode(key(@input.KeyCode::Left), state))
  assert_eq(editor.tab, Some(RequestTab::Body))
  assert_eq(editor.active, EditField::Tab)
  // Tab ↓ enters Body, Body first-line ↑ returns to Tab, Tab ↑ returns to Url
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, EditField::Body)
  editor.body.move_home()
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, EditField::Tab)
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, EditField::Url)
}

///|
/// 长 URI 输入时围绕光标水平滚动，末尾光标始终可见；标签支持全部折叠。
async test "long uri scrolls horizontally and tabs can collapse to none" {
  let editor = EditorState::blank()
  editor.url.insert_text(
    "api.example.com/v1/organizations/acme/projects/12345/deployments/latest?verbose=true",
  )
  let lines = editor_lines(editor, max_width=40)
  assert_true(lines[1].text().contains("verbose=true"))
  editor.toggle_tab(RequestTab::Body)
  assert_eq(editor.tab, None)
  let collapsed = editor_lines(editor, max_width=40)
  assert_eq(collapsed.length(), 3)
  assert_true(collapsed[2].text().contains("[+ body (empty)]"))
  assert_true(collapsed[2].text().contains("[+ headers (empty)]"))
}
