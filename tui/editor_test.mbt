///|
/// P3 请求编辑（内存态）单测。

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
/// `e` 打开编辑器，字段预填成 collection 里的**原文**（`{{var}}` 留着）：
/// 存回工作区时不能把插值结果写进文件。
async test "e opens the editor with the raw request filled in" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.path, "auth/login")
  assert_eq(editor.verb.text(), "POST")
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.headers.text(), "Content-Type: application/json")
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
}

///|
/// 先在详情面板上按 `e` 也能开编辑器。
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
  // 光标在 url 末尾，退格删掉一格再敲一个
  ignore(handle_text_mode(key(@input.KeyCode::Backspace), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('/')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('v')), state))
  // 原 url 以 `login` 结尾：退格删掉 `n`，再敲 `/v` → `logi/v`
  assert_eq(state.editor.unwrap().url.text(), "{{baseUrl}}/auth/logi/v")
  // Tab 到 headers 字段
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(state.editor.unwrap().active, EditField::Headers)
  // Shift+Tab 回到 url
  ignore(handle_text_mode(key(@input.KeyCode::Tab, shift=true), state))
  assert_eq(state.editor.unwrap().active, EditField::Url)
}

///|
/// `Ctrl+S` 存草稿：详情面板换成草稿内容，`pending_request` 也走草稿。
async test "ctrl+s saves the draft and overrides the request" {
  let state = open_login_editor()
  // 把 url 改成带变量的（`{{baseUrl}}` 会插值成真实地址）
  let editor = state.editor.unwrap()
  editor.url.move_end()
  // 删光后重打
  for i = 0; i < 200; i = i + 1 {
    editor.url.backspace()
  }
  editor.url.insert_text("{{baseUrl}}/auth/v2_login")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.editor is None)
  let details = state.details.unwrap()
  let request = details.request.unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/auth/v2_login")
  // 发出去的也是改过的那条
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
  editor.headers.move_end()
  editor.headers.insert_text("\nX-Trace: {{trace}}")
  editor.verb.move_end()
  editor.verb.insert_text("X")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  let details = state.details.unwrap()
  let request = details.request.unwrap()
  assert_eq(request.http_method, "POSTX")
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
  // 回到 login：草稿还在
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.details.unwrap().request.unwrap().url.contains("?x=1"))
}

///|
/// `Esc` 取消编辑：不留草稿。
async test "escape cancels the edit without saving" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?never=1")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.editor is None)
  assert_true(state.draft is None)
  assert_false(state.details.unwrap().request.unwrap().url.contains("never"))
}

///|
/// 编辑器是模态的：开着时 `q` 只是输入字符，不退出。
async test "editor swallows keys that would otherwise quit" {
  let state = open_login_editor()
  let quit = handle_text_mode(key(@input.KeyCode::Char('q')), state)
  assert_eq(quit, Some(false))
  assert_true(state.editor.unwrap().url.text().has_suffix("q"))
  // `Ctrl+C` 才退出
  assert_eq(
    handle_text_mode(key(@input.KeyCode::Char('c'), ctrl=true), state),
    Some(true),
  )
}

///|
/// headers 文本按行拆：`K: V`，空行与没冒号的行跳过。
async test "header lines parse into pairs" {
  let pairs = parse_header_lines(
    "Accept: application/json\n\n  X-A : 1 : 2 \nnonsense",
  )
  assert_eq(pairs.length(), 2)
  assert_eq(pairs[0], ("Accept", "application/json"))
  assert_eq(pairs[1], ("X-A", "1 : 2"))
}

///|
/// 编辑器的写法在渲染层可见：编辑器开着时画布上有 `edit request` 浮层。
async test "editor overlay is painted over the body" {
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
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    folds: state.folds,
    detail_cursor: state.detail_cursor,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    importer: state.importer,
    env_editor: state.env_editor,
  })
  let text = rows_text(screen)
  assert_true(text.contains("edit request"))
  assert_true(text.contains("url"))
}
