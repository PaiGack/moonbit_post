///|
/// Batch 1: 文件选择器（FilePickerState）与多种 Body 模式（UrlEncoded / FormData / File / GraphQL）及 Name 编辑单测。

///|
fn open_login_for_batch1() -> AppState {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  ignore(apply_action(Action::Edit, state))
  state
}

///|
async test "file picker state navigates directories, edits query and resolves path" {
  let picker = FilePickerState::new(
    FilePickerTarget::BodyFile,
    initial="init.txt",
  )
  assert_eq(picker.query.text(), "init.txt")
  assert_eq(picker.resolved_path(), "init.txt")

  picker.set_files(["../", "docs/", "payload.json", "sample.bin"])
  assert_eq(picker.selected(), "../")
  assert_eq(picker.selected_path(), "")

  picker.move_by(1)
  assert_eq(picker.selected(), "docs/")
  assert_eq(picker.selected_path(), "")

  picker.move_by(1)
  assert_eq(picker.selected(), "payload.json")
  assert_eq(picker.selected_path(), "payload.json")
  assert_eq(picker.resolved_path(), "payload.json")

  picker.insert_text("{{dir}}/custom")
  picker.insert('/')
  picker.insert('a')
  picker.backspace()
  picker.insert('b')
  assert_eq(picker.query.text(), "init.txt{{dir}}/custom/b")
  assert_eq(picker.resolved_path(), "init.txt{{dir}}/custom/b")

  picker.query.move_home()
  picker.delete()
  assert_eq(picker.query.text(), "nit.txt{{dir}}/custom/b")

  picker.enter_dir("docs")
  picker.set_files(["../", "spec.yaml"])
  picker.move_by(1)
  assert_eq(picker.selected_path(), "docs/spec.yaml")

  picker.ensure_visible(1)
  assert_eq(picker.offset, 1)

  picker.set_error("not found")
  assert_eq(picker.error, Some("not found"))
}

///|
async test "app opens and confirms file picker for BodyFile and FormData File rows" {
  let state = open_login_for_batch1()
  let editor = state.editor.unwrap()
  editor.select_body_index(body_mode_options().search("file").unwrap())
  editor.active = EditField::BodyFile

  // 通过按键 Enter 打开文件选择器
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.file_picker is Some(_))

  let picker = state.file_picker.unwrap()
  picker.set_files(["../", "fixtures/", "body.bin"])
  // 空输入 + 高亮目录 → 确认进入目录
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(picker.selected(), "fixtures/")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.file_picker is Some(_))
  assert_eq(state.file_picker.unwrap().dir, "fixtures")

  // 填入文件并选择 → 写回 editor.body_file 并关闭浮层
  state.file_picker.unwrap().set_files(["../", "upload.json"])
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "fixtures/upload.json")

  // Esc 关闭文件选择器不修改原值
  state.open_file_picker()
  assert_true(state.file_picker is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.body_file.text(), "fixtures/upload.json")

  // FormData File 行也可打开文件选择器并回填（select_body_index 已自动创建第 0 行）
  editor.select_body_index(body_mode_options().search("formdata").unwrap())
  editor.formdata[0].kind = FormFieldKind::File
  editor.formdata[0].key.set_text("avatar")
  editor.active = EditField::FormValue
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.file_picker is Some(_))
  state.file_picker.unwrap().insert_text("{{dir}}/pic.png")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.file_picker is None)
  assert_eq(editor.formdata[0].value.text(), "{{dir}}/pic.png")
}

///|
async test "urlencoded and formdata keyboard editing, add/delete row and kind toggle" {
  let state = open_login_for_batch1()
  let editor = state.editor.unwrap()

  // UrlEncoded：select_body_index 已创建第 0 行，add_form_row 新增第 1 行，编辑 key/value，Ctrl+D 删除
  editor.select_body_index(body_mode_options().search("urlencoded").unwrap())
  editor.add_form_row()
  assert_eq(editor.urlencoded.length(), 2)
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(editor.active, EditField::FormValue)
  ignore(handle_text_mode(key(@input.KeyCode::Char('1')), state))
  assert_eq(editor.urlencoded[1].key.text(), "a")
  assert_eq(editor.urlencoded[1].value.text(), "1")

  ignore(handle_text_mode(key(@input.KeyCode::Char('d'), ctrl=true), state))
  assert_eq(editor.urlencoded.length(), 1)

  // FormData：select_body_index 已创建第 0 行，切到 FormKind 并轮转 Text -> File
  editor.select_body_index(body_mode_options().search("formdata").unwrap())
  editor.active = EditField::FormKey
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(editor.active, EditField::FormKind)
  assert_eq(editor.formdata[0].kind, FormFieldKind::Text)
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  assert_eq(editor.formdata[0].kind, FormFieldKind::File)
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(editor.active, EditField::FormValue)
}

///|
async test "graphql body mode editing and serialization" {
  let state = open_login_for_batch1()
  let editor = state.editor.unwrap()
  editor.select_body_index(body_mode_options().search("graphql").unwrap())
  editor.active = EditField::GraphQLQuery
  ignore(handle_text_mode(key(@input.KeyCode::Char('{')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('h')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('i')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('}')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  assert_eq(editor.active, EditField::GraphQLVariables)
  editor.graphql_variables.set_text("{\"id\":1}")

  let cfg = editor.body_config()
  assert_eq(cfg.mode, BodyMode::GraphQL)
  assert_eq(cfg.graphql_query, "{ hi }")
  assert_eq(cfg.graphql_variables, "{\"id\":1}")
  let built = editor.to_request_draft()
  assert_true(built.body is Some(_))
}

///|
async test "editing request name in header row commits renamed request" {
  let state = open_login_for_batch1()
  let editor = state.editor.unwrap()
  editor.active = EditField::Url
  // Up 从请求行回到标题行 Name
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, EditField::Name)
  editor.name.set_text("")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('i')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('g')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('n')), state))
  assert_eq(editor.name.text(), "sign")
  // Enter 进入单元格，再 Enter 退出单元格进入 Method，ctrl+s 保存，Esc 离开
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.editor is None)
  assert_eq(state.details.unwrap().name, "sign")
}
