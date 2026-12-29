///|
/// Batch 2: JSON / XML Body 树编辑器（`body_tree_edit` / `body_tree_editor` / `keys` 树导航）单测。

///|
fn body_tree_state(body_text : String, raw_language : String) -> AppState {
  let state = tree_editor_state_with_body(body_text, raw_language, "")
  let editor = state.editor.unwrap()
  editor.tab = Some(RequestTab::Body)
  editor.active = EditField::BodyTree
  state
}

///|
async test "json body tree keyboard navigation, add/delete, kind menu and inline validation" {
  let state = body_tree_state("{\"ok\": true, \"count\": 1}", "json")
  let editor = state.editor.unwrap()
  let tree = editor.body_tree.unwrap()

  // 从根对象下移到 ok 行，切到 ValueCell 并按 Enter 切换 boolean
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_true(tree.selected == JsonNodeRow("$/0"))
  while tree.cell != BodyTreeCell::ValueCell {
    ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  }
  assert_eq(tree.cell, BodyTreeCell::ValueCell)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.body.text().contains("\"ok\": false"))

  // 下移到 count 行，打开类型菜单（t）并按 Escape 关闭
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_true(tree.selected == JsonNodeRow("$/1"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('t')), state))
  assert_true(tree.kind_menu_open)
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(tree.kind_menu_open)

  // 切回 ValueCell，进入内联编辑输入非法数字 → 提交失败并保留错误提示，Escape 取消回退
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.tree_editing_active())
  let buf = editor.tree_editing_buffer().unwrap()
  buf.set_text("not_a_num")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.tree_editing_active())
  assert_true(editor.tree_error_message() is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(editor.tree_editing_active())

  // 输入合法数字并提交
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  editor.tree_editing_buffer().unwrap().set_text("42")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_false(editor.tree_editing_active())
  assert_true(editor.body.text().contains("\"count\": 42"))

  // 新增子节点（a）再删掉（Ctrl+D）
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  assert_true(editor.body.text().contains("new_key"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('d'), ctrl=true), state))
  assert_false(editor.body.text().contains("new_key"))
}

///|
async test "xml body tree edits tag, adds attribute and recovers via Ctrl+R reparse" {
  let state = body_tree_state("<root id=\"1\">hello</root>", "xml")
  let editor = state.editor.unwrap()
  let tree = editor.body_tree.unwrap()

  // 选中属性行，切到 AttrNameCell 并编辑属性名
  editor.tree_set_selected(XmlAttrRow("$", 0))
  assert_true(tree.selected == XmlAttrRow("$", 0))
  tree.set_cell(BodyTreeCell::AttrNameCell)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.tree_editing_active())
  editor.tree_editing_buffer().unwrap().set_text("code")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.body.text().contains("code=\"1\""))

  // 移到新增属性动作行并激活
  editor.tree_set_selected(XmlAddAttrRow("$"))
  assert_true(tree.selected == XmlAddAttrRow("$"))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.body.text().contains("name=\"\""))

  // 非法 XML 回退到文本模式后，修正文本并按 Ctrl+R 重新解析回树编辑
  editor.body.set_text("<broken")
  assert_false(editor.tree_reparse())
  assert_eq(editor.active, EditField::Body)
  assert_true(editor.tree_error_message() is Some(_))

  editor.body.set_text("<user name=\"bob\"/>")
  ignore(handle_text_mode(key(@input.KeyCode::Char('r'), ctrl=true), state))
  assert_eq(editor.active, EditField::BodyTree)
  assert_true(editor.body_tree is Some(_))
  assert_true(editor.prepare_tree_commit())
}
