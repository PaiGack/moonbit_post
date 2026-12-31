///|
/// 工作区编辑（#40）：`a` 新建 / `d` 删除 / `i` 导入 / `v` env 的状态转移。
///
/// 这些都是纯状态机断言：挂 `pending_effect`、切模态态、改视图数据源；
/// 真落盘在 `tests/workspace_cli_test.mbt` 的 pty 用例里钉。

///|
/// 一个没有后端的 AppState（纯内存，模拟一次性入口）。
fn plain_state() -> AppState {
  AppState::new(test_collection(), start=StartConfig::new())
}

///|
/// `a` 打开空编辑器：光标在 name、方法 GET、url 留 `http://`。
async test "a opens a blank editor for a new request" {
  let state = workspace_state()
  assert_false(apply_action(NewRequest, state))
  let editor = state.editor.unwrap()
  assert_true(editor.is_new)
  assert_true(editor.id is None)
  assert_eq(editor.active, Name)
  assert_eq(editor.verb(), "GET")
  assert_eq(editor.url.text(), "https://")
  assert_eq(editor.url_text(), "https://")
  assert_eq(editor.name.text(), "")
}

///|
/// 没后端时 `Ctrl+S` 仍然只存内存草稿（一次性入口的老行为不回退）。
async test "ctrl+s without a backend still saves a memory draft" {
  let state = plain_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?x=1")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  assert_true(state.pending_effect is None)
  assert_true(state.draft is Some(_))
  assert_true(state.details.unwrap().request.unwrap().url.contains("?x=1"))
  assert_true(state.status.unwrap().contains("memory"))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
}

///|
/// 一次性会话（没后端）里改完一次再按 `i`：编辑器得接着内存草稿改，
/// 不能回到磁盘/内存里那份原始请求——否则第二次编辑会把第一次的改动抹掉。
async test "reopening the editor keeps the memory draft" {
  let state = plain_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("/first")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.draft is Some(_))
  ignore(apply_action(Edit, state))
  let again = state.editor.unwrap()
  assert_eq(again.url_text(), "{{baseUrl}}/auth/login/first")
  assert_false(again.is_dirty())
}

///|
/// 有后端 + 工作区请求（有 id）时 `Ctrl+S` 挂 `SaveRequest`，并先把改动套在
/// 内存草稿上（`Esc` 之后马上 `Enter` 发的是改过的内容，不等异步落盘回执）。
async test "ctrl+s on a workspace request queues SaveRequest" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().id, Some("req-1"))
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  assert_eq(editor.url.text(), "http://127.0.0.1:1/one")
  editor.url.move_end()
  editor.url.insert_text("/v2")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.id, Some("req-1"))
  assert_eq(draft.name, "one")
  assert_eq(draft.url, "http://127.0.0.1:1/one/v2")
  // 落盘回执回来之前，界面与发送都先用这份草稿（保存后的 Enter 才发得出改过的内容）
  guard state.draft is Some(memory) else { fail("expected a memory draft") }
  assert_eq(memory.url, "http://127.0.0.1:1/one/v2")
  assert_eq(
    state.details.unwrap().request.unwrap().url,
    "http://127.0.0.1:1/one/v2",
  )
}

///|
/// #74：只改名字也算改过 → `Esc` 会挂 `SaveRequest`（id 不变、只换 name），
/// 且落盘回执回来之前界面就通过 draft 用上新名字。
async test "renaming a workspace request queues SaveRequest and shows it at once" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().name, "one")
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.active = Name
  editor.name.move_end()
  editor.name.kill_to_start()
  editor.name.insert_text("renamed one")
  assert_true(editor.is_dirty())
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.id, Some("req-1"))
  assert_eq(draft.name, "renamed one")
  // 落盘还没回来：草稿已经把名字顶上去，不用等 replace_collection
  guard state.draft is Some(memory) else { fail("expected a memory draft") }
  assert_eq(memory.name, "renamed one")
  assert_eq(state.details.unwrap().name, "renamed one")
  // 名字清空 → Ctrl+S 保存时回退 URI 末段，不会写出空名字
  ignore(handle_text_mode(key(Escape), state))
  ignore(apply_action(Edit, state))
  let again = state.editor.unwrap()
  again.active = Name
  again.name.move_end()
  again.name.kill_to_start()
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(second)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(second.name, "one")
}

///|
/// `a` 新建 + `Ctrl+S`：`SaveRequest` 的 `id` 为空（后端新建一条）。
async test "new request save queues SaveRequest with no id" {
  let state = workspace_state()
  ignore(apply_action(NewRequest, state))
  let editor = state.editor.unwrap()
  name_into(editor, "fresh")
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/fresh")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_true(draft.id is None)
  assert_eq(draft.name, "fresh")
  assert_eq(draft.url, "https://127.0.0.1:1/fresh")
}

///|
/// `a` 之后一个字都没敲就 `Esc`：什么都不写（不该在 `.mpost/requests/` 里
/// 留一条空请求）。
async test "escape on an untouched new editor writes nothing" {
  let state = workspace_state()
  ignore(apply_action(NewRequest, state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  assert_true(state.pending_effect is None)
  assert_true(state.draft is None)
}

///|
/// 把 name 字段填成 `text`（新建时它是空的）。
fn name_into(editor : EditorState, text : String) -> Unit {
  editor.name.move_end()
  for ch in text {
    editor.name.insert(ch)
  }
}

///|
/// `d` 要二次确认：第一次只挂 `confirm_delete`，`y` 才真的挂删除，
/// 别的键当取消、不删。
async test "d asks for confirmation before deleting" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(DeleteRequest, state))
  assert_eq(state.confirm_delete, Some("req-1"))
  assert_true(state.pending_effect is None)
  // 按 Esc 取消，其它非 y/n/Enter 键被确认框吞掉不取消/不穿透
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_delete is None)
  assert_true(state.pending_effect is None)
  // 再来一次，`y` 确认
  ignore(apply_action(DeleteRequest, state))
  ignore(handle_text_mode(key(Char('y')), state))
  assert_true(state.confirm_delete is None)
  guard state.pending_effect is Some(DeleteRequest(id)) else {
    fail("expected DeleteRequest effect")
  }
  assert_eq(id, "req-1")
}

///|
/// 没有工作区（`mpost <file>` 一次性入口）时，写盘的键只在状态行说一句、
/// 不开模态：`a` / `d` / `i` / `v` 都不偷偷留在内存里假装保存过。
async test "workspace keys refuse to run without a workspace" {
  for
    (action, hint) in [
      (Action::NewRequest, "new request"),
      (DeleteRequest, "delete"),
      (ImportFile, "import"),
      (ManageEnvs, "env"),
    ] {
    let state = plain_state()
    ignore(apply_action(action, state))
    assert_true(state.editor is None)
    assert_true(state.confirm_delete is None)
    assert_true(state.importer is None)
    assert_true(state.env_editor is None)
    assert_true(state.pending_effect is None)
    assert_true(state.status.unwrap().contains(hint))
    assert_true(state.status.unwrap().contains("no workspace"))
    assert_true(state.status_error)
  }
}

///|
/// 有后端但没有 id 的项（导入来源 / 文件夹）不可删：状态行一句话，不挂确认。
async test "d on a non-workspace row only reports a message" {
  let state = AppState::new(
    test_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(DeleteRequest, state))
  assert_true(state.confirm_delete is None)
  assert_true(state.status.unwrap().contains("only workspace requests"))
  assert_true(state.status_error)
}

///|
/// `i` 打开选择器并让后端列候选文件；候选到了能 `↑↓` 挑。
async test "i opens the importer and lists candidates" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  assert_true(state.importer is Some(_))
  assert_true(state.pending_effect is Some(ListFiles("")))
  state.apply_effect_outcome(EffectOutcome::listing(["a.json", "b.yaml"]))
  let importer = state.importer.unwrap()
  assert_eq(importer.files, ["a.json", "b.yaml"])
  ignore(handle_text_mode(key(Down), state))
  assert_eq(state.importer.unwrap().selected(), "b.yaml")
  // 回车：用高亮的那条挂 ImportFile
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is None)
  guard state.pending_effect is Some(ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "b.yaml")
}

///|
/// 选择器里手敲路径优先于高亮候选；空输入 + 没候选时给一句错误、不关选择器。
async test "importer prefers typed path and reports an empty confirm" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  // 后端回执（一个候选都没有）把 ListFiles 待办清掉
  state.apply_effect_outcome(EffectOutcome::listing([]))
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is Some(_))
  assert_true(state.importer.unwrap().error is Some(_))
  assert_true(state.pending_effect is None)
  for ch in "docs/api.yaml" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Enter), state))
  guard state.pending_effect is Some(ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "docs/api.yaml")
}

///|
/// `Esc` 关掉导入选择器，什么都不做。
async test "esc closes the importer without importing" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  state.apply_effect_outcome(EffectOutcome::listing(["a.json"]))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.importer is None)
  assert_true(state.pending_effect is None)
}

///|
/// `v` 打开 env 编辑器，铺成 `KEY=VALUE` 多行文本；`Ctrl+S` 挂 SaveVariables。
async test "env editor ctrl+s queues SaveVariableEntries" {
  let state = workspace_state()
  state.open_env_editor()
  let editor = state.env_editor.unwrap()
  assert_eq(editor.buf.text(), "baseUrl=http://127.0.0.1:8080\ntoken=t0ken")
  // 追加一行变量
  editor.add_row()
  ignore(handle_text_mode(key(Char('p')), state))
  ignore(handle_text_mode(key(Char('a')), state))
  ignore(handle_text_mode(key(Char('g')), state))
  ignore(handle_text_mode(key(Char('e')), state))
  ignore(handle_text_mode(key(Tab), state))
  ignore(handle_text_mode(key(Enter), state))
  ignore(handle_text_mode(key(Char('2')), state))
  ignore(handle_text_mode(key(Enter), state))
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.env_editor is None)
  guard state.pending_effect is Some(SaveVariableEntries(items, baseline)) else {
    fail("expected SaveVariableEntries effect")
  }
  assert_eq(baseline, ["baseUrl", "token"])
  assert_eq(items.map(fn(it) { (it.key, it.value) }), [
    ("baseUrl", "http://127.0.0.1:8080"),
    ("token", "t0ken"),
    ("page", "2"),
  ])
}

///|
/// env 文本解析：注释 / 空行 / 没 `=` 的行跳过，引号去掉，同 key 后写的赢。
async test "env lines parse into pairs" {
  let pairs = parse_env_lines(
    "# comment\n\nbaseUrl=http://x\nnoequals\nquoted=\"v\"\nbaseUrl=http://y\n",
  )
  assert_eq(pairs, [("baseUrl", "http://y"), ("quoted", "v")])
}

///|
/// 后端回执换数据源：新树画出来、变量作用域跟着换、光标留在原来那条请求上。
async test "effect outcome replaces the collection and keeps the cursor" {
  let state = workspace_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().name, "two")
  let next = workspace_collection_after(
    [("req-2", "two", "http://127.0.0.1:1/two-v2")],
    [("baseUrl", "http://127.0.0.1:9")],
  )
  state.apply_effect_outcome(
    EffectOutcome::done(collection=Some(next), message="saved two"),
  )
  assert_eq(state.status, Some("saved two"))
  assert_false(state.status_error)
  assert_true(state.pending_effect is None)
  assert_eq(state.view.visible.map(fn(r) { r.name }), ["two"])
  assert_eq(state.details.unwrap().name, "two")
  assert_eq(
    state.details.unwrap().request.unwrap().url,
    "http://127.0.0.1:1/two-v2",
  )
  // 变量作用域跟着换（新的 baseUrl 生效）
  let resolved = @collection.interpolate("{{baseUrl}}/x", state.vars)
  assert_eq(resolved.text, "http://127.0.0.1:9/x")
}

///|
/// 失败回执：状态行标红，数据源不动。
async test "failed effect outcome marks the status line as an error" {
  let state = workspace_state()
  let before = state.view.visible.length()
  state.apply_effect_outcome(EffectOutcome::failed("cannot write x"))
  assert_eq(state.status, Some("cannot write x"))
  assert_true(state.status_error)
  assert_true(state.pending_effect is None)
  assert_eq(state.view.visible.length(), before)
}

///|
/// 空工作区的提示改成「按 a 新建 / 按 o 导入」，不再说 `(empty collection)`。
async test "empty workspace paints the new/import hint" {
  let collection = @collection.Collection::new(
    "empty ws",
    [],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(
    collection,
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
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
    env_manager: state.env_manager,
    env_busy: state.env_busy,
    settings_editor: state.settings_editor,
    cookie_manager: state.cookie_manager,
    confirm_unsaved: state.confirm_unsaved,
    import_summary: state.import_summary,
    command_palette: state.command_palette,
    curl_preview: state.curl_preview,
    history_view: state.history_view,
    history_entries: state.history_entries_for_view(),
    response_history: state.response_history_frame(),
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
  // 左栏空态提示 + 右栏请求区占位模板（仅在右栏提示 `a` 新建 / `o` 导入，避免重复）
  assert_true(text.contains("(empty)"))
  assert_true(text.contains("Request"))
  assert_true(text.contains("o import"))
  assert_true(text.contains("a new"))
}

///|
/// 三块新浮层都画得出来：导入选择器 / env 编辑器 / 删除确认。
async test "importer, env editor and delete confirm overlays are painted" {
  let state = workspace_state()
  // 导入选择器
  ignore(apply_action(ImportFile, state))
  state.apply_effect_outcome(
    EffectOutcome::listing(["api.json", "swagger.yaml"]),
  )
  let text = draw_text_of(state)
  assert_true(text.contains("import file"))
  assert_true(text.contains("api.json"))
  assert_true(text.contains("swagger.yaml"))
  ignore(handle_text_mode(key(Escape), state))
  // env 编辑器
  state.open_env_editor()
  let env_text = draw_text_of(state)
  assert_true(env_text.contains("Workspace Globals"))
  assert_true(env_text.contains("baseUrl"))
  ignore(handle_text_mode(key(Escape), state))
  // 删除确认
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(DeleteRequest, state))
  let confirm_text = draw_text_of(state)
  assert_true(confirm_text.contains("Delete Request"))
  assert_true(confirm_text.contains("[ Cancel ]"))
  assert_true(confirm_text.contains("y delete"))
}

///|
/// env 编辑器里 `Esc` 取消、不挂 `SaveVariables`。
async test "esc cancels the env editor" {
  let state = workspace_state()
  state.open_env_editor()
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.env_editor is None)
  assert_true(state.pending_effect is None)
}

///|
/// 模态态下鼠标与常规键位不穿透（编辑器 / 选择器 / env / 删除确认）。
async test "modal states swallow the mouse" {
  let state = workspace_state()
  let click = @input.MouseEvent::MouseEvent(Press(Left), 4, 4)
  ignore(apply_action(ImportFile, state))
  assert_false(handle_mouse(click, state))
  ignore(handle_text_mode(key(Escape), state))
  state.open_env_editor()
  assert_false(handle_mouse(click, state))
  ignore(handle_text_mode(key(Escape), state))
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(DeleteRequest, state))
  assert_false(handle_mouse(click, state))
}

///|
/// 把当前状态按 80x24 画一帧，返回整屏文本。
fn draw_text_of(state : AppState) -> String {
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
    env_manager: state.env_manager,
    env_busy: state.env_busy,
    settings_editor: state.settings_editor,
    cookie_manager: state.cookie_manager,
    confirm_unsaved: state.confirm_unsaved,
    import_summary: state.import_summary,
    command_palette: state.command_palette,
    curl_preview: state.curl_preview,
    history_view: state.history_view,
    history_entries: state.history_entries_for_view(),
    response_history: state.response_history_frame(),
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
  rows_text(screen)
}

///|
/// 新建保存后光标落到新请求上（`focus_id`）：换树后右侧面板就是那条新请求，
/// 接着按 Enter 发出去的是它，而不是原来选中那条。
async test "save outcome focuses the newly created request" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().name, "one")
  ignore(apply_action(NewRequest, state))
  let editor = state.editor.unwrap()
  name_into(editor, "fresh")
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/fresh")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(_)) else {
    fail("expected SaveRequest effect")
  }
  // 后端落盘回来：新 collection 里多了 req-3，回执点名落到它上面
  let next = workspace_collection_after(
    [
      ("req-1", "one", "http://127.0.0.1:1/one"),
      ("req-2", "two", "http://127.0.0.1:1/two"),
      ("req-3", "fresh", "https://127.0.0.1:1/fresh"),
    ],
    [("baseUrl", "http://127.0.0.1:8080")],
  )
  state.apply_effect_outcome(
    EffectOutcome::done(
      collection=Some(next),
      message="saved fresh (req-3) · enter to send",
      focus_id=Some("req-3"),
    ),
  )
  assert_eq(state.view.cursor_path_from_visible(), Some("fresh"))
  assert_eq(state.details.unwrap().name, "fresh")
  assert_eq(state.details.unwrap().id, Some("req-3"))
  // 按 Enter：发出去的就是这条新请求
  ignore(apply_action(Send, state))
  let request = state.pending_request().unwrap()
  assert_eq(request.url, "https://127.0.0.1:1/fresh")
}

///|
/// `focus_id` 找不到（那条请求又被删了）时退到原光标位置，不崩。
async test "unknown focus id falls back to the previous selection" {
  let state = workspace_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let next = workspace_collection_after(
    [("req-2", "two", "http://127.0.0.1:1/two")],
    [],
  )
  state.apply_effect_outcome(
    EffectOutcome::done(collection=Some(next), focus_id=Some("req-gone")),
  )
  assert_eq(state.view.visible.length(), 1)
  assert_eq(state.details.unwrap().name, "two")
}

///|
/// 新增只有 `a` 一个键：`n` 不再作同义别名。
async test "a opens the new-request editor, n is unbound" {
  assert_eq(action_of_key(key(Char('a'))), NewRequest)
  assert_eq(action_of_key(key(Char('n'))), None)
  let state = workspace_state()
  ignore(apply_action(NewRequest, state))
  let editor = state.editor.unwrap()
  assert_true(editor.is_new)
  assert_eq(editor.url.text(), "https://")
}

///|
/// 导入选择器支持目录切换：目录行回车只导航，最终文件挂带目录前缀的 ImportFile。
async test "importer navigates directories and imports file with dir prefix" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  assert_true(state.pending_effect is Some(ListFiles("")))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("/work", ["../", "docs/", "a.json"]),
  )
  let importer = state.importer.unwrap()
  assert_eq(importer.dir, "")
  assert_true(draw_text_of(state).contains("import file · /work"))
  // 光标 0 是 `../`，下移到 `docs/` 回车进入目录
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected(), "docs/")
  assert_eq(importer.selected_path(), "")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is Some(_))
  assert_eq(importer.dir, "docs")
  assert_true(state.pending_effect is Some(ListFiles("docs")))
  assert_eq(importer.files, [])
  state.apply_effect_outcome(
    EffectOutcome::listing_in("/work/docs", ["../", "api.yaml"]),
  )
  let overlay_text = draw_text_of(state)
  assert_true(overlay_text.contains("import file · /work/docs"))
  assert_true(overlay_text.contains("../"))
  assert_true(overlay_text.contains("api.yaml"))
  // 光标回到 0 (`../`)，下移到 api.yaml
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected(), "api.yaml")
  assert_eq(importer.selected_path(), "docs/api.yaml")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is None)
  guard state.pending_effect is Some(ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "docs/api.yaml")
}

///|
/// 导入选择器可以返回上一级目录，且目录行不会触发 ImportFile。
async test "importer goes to parent directory without importing a directory row" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "docs/"]))
  let importer = state.importer.unwrap()
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is Some(_))
  assert_eq(importer.dir, "..")
  assert_true(state.pending_effect is Some(ListFiles("..")))
  state.apply_effect_outcome(
    EffectOutcome::listing(["../", "shared/", "outer.json"]),
  )
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(importer.dir, "../..")
  assert_true(state.pending_effect is Some(ListFiles("../..")))
  assert_true(state.importer is Some(_))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "shared/"]))
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected(), "shared/")
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(importer.dir, "../../shared")
  assert_true(state.pending_effect is Some(ListFiles("../../shared")))
  assert_true(state.importer is Some(_))
}

///|
/// 导入选择器里手输路径仍然优先于目录高亮，也不拼当前目录前缀。
async test "importer keeps typed path priority inside a navigated directory" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  state.apply_effect_outcome(EffectOutcome::listing(["../", "docs/"]))
  let importer = state.importer.unwrap()
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(importer.dir, "docs")
  state.apply_effect_outcome(EffectOutcome::listing(["../", "api.yaml"]))
  for ch in "other.json" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is None)
  guard state.pending_effect is Some(ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "other.json")
}

///|
/// 导入选择器在 Windows 盘符根上也能切换到其它磁盘并选文件。
async test "importer switches Windows drives from a drive root" {
  let state = workspace_state()
  ignore(apply_action(ImportFile, state))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("D:\\", ["../", "C:/", "D:/"]),
  )
  let importer = state.importer.unwrap()
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected(), "C:/")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is Some(_))
  assert_eq(importer.dir, "C:/")
  assert_true(state.pending_effect is Some(ListFiles("C:/")))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("C:/", ["../", "Users/"]),
  )
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected(), "Users/")
  ignore(handle_text_mode(key(Enter), state))
  assert_eq(importer.dir, "C:/Users")
  assert_true(state.pending_effect is Some(ListFiles("C:/Users")))
  state.apply_effect_outcome(
    EffectOutcome::listing_in("C:/Users", ["../", "api.json"]),
  )
  ignore(handle_text_mode(key(Down), state))
  assert_eq(importer.selected_path(), "C:/Users/api.json")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.importer is None)
  guard state.pending_effect is Some(ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "C:/Users/api.json")
}

///|
/// 带工作区标记的嵌套 collection：auth/admin/login + api/ping（合并后的同一棵
/// 工作区树，导入目录同样可继承）。
fn nested_native_collection() -> @collection.Collection {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("http://x/login"),
  )
  let leaf = @collection.Item::new("login", Some(req))
    .with_id("req-1")
    .with_extra_field(@collection.native_item_marker, Json::boolean(true))
  let admin = @collection.Item::new_folder("admin", [leaf])
    .with_id("dir-admin")
    .with_extra_field(@collection.native_item_marker, Json::boolean(true))
  let auth = @collection.Item::new_folder("auth", [admin])
    .with_id("dir-auth")
    .with_extra_field(@collection.native_item_marker, Json::boolean(true))
  let api_leaf = @collection.Item::new("ping", Some(req))
    .with_id("req-2")
    .with_extra_field(@collection.native_item_marker, Json::boolean(true))
  let api = @collection.Item::new_folder("api", [api_leaf])
    .with_id("dir-api")
    .with_extra_field(@collection.native_item_marker, Json::boolean(true))
  @collection.Collection::new("ws", [auth, api], [], Json::object(Map([])))
}

///|
async test "new request name is opaque and inherits parent node id" {
  let state = AppState::new(
    nested_native_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  state.view.move_to(0)
  state.open_new_editor()
  let editor = state.editor.unwrap()
  name_into(editor, "auth/admin/login")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.parent_id, Some("dir-auth"))
  assert_eq(draft.name, "auth/admin/login")
}

///|
async test "new request blank name derives from url and keeps parent id" {
  let state = AppState::new(
    nested_native_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  state.view.move_to(1)
  state.open_new_editor()
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/fresh")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.parent_id, Some("dir-admin"))
  assert_eq(draft.name, "fresh")
}

///|
async test "new request inherits parent node id from selected folder or request" {
  let state = AppState::new(
    nested_native_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  // rows: auth / admin / login / api / ping；选中 admin 文件夹
  state.view.move_to(1)
  state.open_new_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.parent_id, Some("dir-admin"))
  assert_eq(editor.name.text(), "")
  state.editor = None
  // 选中 admin 下的 login 请求：新建兄弟请求也落在 admin
  state.view.move_to(2)
  state.open_new_editor()
  let editor2 = state.editor.unwrap()
  assert_eq(editor2.parent_id, Some("dir-admin"))
  state.editor = None
  // 选中 api 文件夹
  state.view.move_to(3)
  state.open_new_editor()
  let editor3 = state.editor.unwrap()
  assert_eq(editor3.parent_id, Some("dir-api"))
  // 选中 api 下的 ping 请求
  state.editor = None
  state.view.move_to(4)
  state.open_new_editor()
  let editor4 = state.editor.unwrap()
  assert_eq(editor4.parent_id, Some("dir-api"))
}

///|
async test "folder prompt queues create/rename/move effects and folder delete confirms" {
  let state = AppState::new(
    nested_native_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  // row 0 是 auth 文件夹：新建子文件夹挂到 dir-auth
  state.view.move_to(0)
  state.open_create_folder_prompt()
  ignore(handle_text_mode(key(Char('n')), state))
  ignore(handle_text_mode(key(Char('e')), state))
  ignore(handle_text_mode(key(Char('w')), state))
  ignore(handle_text_mode(key(Enter), state))
  guard state.pending_effect is Some(CreateFolder(parent_id, name)) else {
    fail("expected CreateFolder effect")
  }
  assert_eq(parent_id, Some("dir-auth"))
  assert_eq(name, "new")
  state.pending_effect = None
  // row 1 是 admin 文件夹：重命名
  state.view.move_to(1)
  state.open_rename_folder_prompt()
  ignore(handle_text_mode(key(Char('2')), state))
  ignore(handle_text_mode(key(Enter), state))
  guard state.pending_effect is Some(RenameFolder(id, new_name)) else {
    fail("expected RenameFolder effect")
  }
  assert_eq(id, "dir-admin")
  assert_eq(new_name, "admin2")
  state.pending_effect = None
  // 移动到 api 文件夹
  state.open_move_node_prompt()
  ignore(handle_text_mode(key(Char('a')), state))
  ignore(handle_text_mode(key(Char('p')), state))
  ignore(handle_text_mode(key(Char('i')), state))
  ignore(handle_text_mode(key(Enter), state))
  guard state.pending_effect is Some(MoveNode(node_id, target)) else {
    fail("expected MoveNode effect")
  }
  assert_eq(node_id, "dir-admin")
  assert_eq(target, Some("dir-api"))
  state.pending_effect = None
  // 删除文件夹走二次确认
  state.request_delete()
  assert_eq(state.confirm_delete, Some("folder:dir-admin"))
  state.resolve_delete_confirm(true)
  assert_true(state.pending_effect is Some(DeleteFolder("dir-admin")))
}
