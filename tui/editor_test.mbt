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
/// `i` 进入编辑模式，字段预填成 collection 里的**原文**（`{{var}}` 留着）：
/// 存回工作区时不能把插值结果写进文件。
async test "i opens the editor with the raw request filled in" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.path, "auth/login")
  assert_eq(editor.verb, "POST")
  assert_eq(editor.scheme, "")
  assert_eq(editor.url.text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.url_text(), "{{baseUrl}}/auth/login")
  assert_eq(editor.headers.text(), "Content-Type: application/json")
  assert_eq(editor.body.text(), "{ \"user\": \"a\" }")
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
  // 回到 login：草稿还在
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.details.unwrap().request.unwrap().url.contains("?x=1"))
}

///|
/// #53：`Esc` 是**保存并退出**编辑模式，不是取消 —— 退出之后 `Enter` 直接发送，
/// 发出去的就是刚改过的内容。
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
/// 没改过就按 `Esc`：只退出编辑模式，不挂落盘（不该因为常常按 Esc 反复写文件）。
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
/// `Ctrl+Enter`：编辑态里提交并立刻发一次；工作区请求要等落盘回执回来才发
/// （不然发出去的是改之前的旧请求）。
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
  // 落盘回执还没回来：请求先不发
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
  // 回执到了：自动发那一条（内容是新落盘的）
  let send = state.pending_request().unwrap()
  assert_eq(send.url, "http://127.0.0.1:1/one/v2")
  assert_eq(state.response, ResponseState::Sending)
}

///|
/// `Ctrl+Enter` 在一次性入口（没有后端，只能存内存草稿）上：提交完直接发。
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
/// 编辑是**就地**的（#53）：编辑态下右栏 `request` 面板的标题换成 `edit request`，
/// 表单画在那块面板里；左栏请求树照旧可见（不像浮层那样盖住整屏）。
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
  // 右栏标题换成 `edit request`
  assert_true(text.contains("edit request"))
  // 左栏请求树还在：编辑不是一块盖住整屏的浮层
  assert_true(text.contains("workspace"))
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  // 下拉字段画成 `[ POST v ]` / `[ (as-is) v ]`，文本字段是名字
  assert_true(text.contains("[ POST v ]"))
  assert_true(text.contains("uri"))
  assert_true(text.contains("headers"))
  assert_true(text.contains("body"))
  // 状态行给的是编辑模式的专属键位
  assert_true(text.contains("esc save & exit"))
}

///|
/// 编辑态里字段逐行摊开：六个字段各占一段，光标落在现行字段那一行。
async test "in-place editor lays out the six fields" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  let lines = editor_lines(editor)
  let text = lines.map(fn(line) { line.text() }).join("\n")
  for label in ["name", "method", "protocol", "uri", "headers", "body"] {
    assert_true(text.contains(label))
  }
  // 打开编辑器时光标在 uri 上：带 `>` 行标记的那一行就是它
  let caret = editor_caret_line(editor)
  assert_true(lines[caret].text().has_prefix("> uri"))
  // Tab 到 headers：行标记与光标行一起换过去
  editor.next_field()
  let caret2 = editor_caret_line(editor)
  assert_true(caret2 > caret)
  let moved = editor_lines(editor)
  assert_true(moved[caret2].text().has_prefix("> headers"))
  assert_true(moved[caret].text().has_prefix("  uri"))
}

///|
/// 下拉字段：`←→` / 空格在候选里轮转，不是在文本里塞字符。
async test "method and protocol are dropdowns, not free text" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  // 打开编辑器时光标在 uri 上；Tab 到 method 之前先把它挪到 Method
  editor.active = EditField::Method
  assert_eq(editor.verb, "POST")
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.verb, "PUT")
  ignore(handle_text_mode(key(@input.KeyCode::Left), state))
  assert_eq(editor.verb, "POST")
  // 空格也是「换下一个」
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  assert_eq(editor.verb, "PUT")
  // 敲字母不写进 method（不是文本字段）
  ignore(handle_text_mode(key(@input.KeyCode::Char('x')), state))
  assert_eq(editor.verb, "PUT")
  // 协议字段：候选是 https / http / (as-is)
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
/// 协议 + uri 拼回完整 url：选中的协议盖掉 uri 里手写的前缀，`(as-is)` 不改原文。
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
  // 原请求的 url 是 `{{baseUrl}}/auth/login`（没写协议，协议下拉是 (as-is)）
  assert_eq(editor.scheme, "")
  editor.active = EditField::Scheme
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.scheme, "https")
  assert_eq(editor.url_text(), "https://{{baseUrl}}/auth/login")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  // 存成内存草稿：url 保留未插值原文，之后照常插值
  guard state.draft is Some(draft) else { fail("expected a memory draft") }
  assert_eq(draft.url, "https://{{baseUrl}}/auth/login")
  assert_eq(draft.http_method, "POST")
}

///|
/// 就地编辑在 80×24 下画得下六个字段；字段内容多到超出右栏时，光标所在行
/// 会被滚进视口（不然「在改哪儿」看不见）。
async test "in-place editor fits in 80x24 and scrolls the caret into view" {
  let state = open_login_editor()
  let editor = state.editor.unwrap()
  // 把 body 撑成 30 行：远超右栏高度，光标挪到 body 末尾时那一行必须看得见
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
  assert_true(text.contains("esc save & exit"))
  // 光标在 body 最后一行：那一行滚进了视口
  assert_true(text.contains("line 29"))
}
