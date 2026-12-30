///|
/// JSON / XML 请求体树模型与节点编辑的单元测试。

///|
fn json_tree_doc_of(text : String) -> JsonNode {
  match parse_json_tree(text) {
    Ok(root) => root
    Err(message) => abort("parse json failed: \{message}")
  }
}

///|
fn xml_tree_doc_of(text : String) -> XmlTreeDoc {
  match parse_xml_tree(text) {
    Ok(doc) => doc
    Err(message) => abort("parse xml failed: \{message}")
  }
}

///|
fn tree_editor_state_with_body(
  raw : String,
  lang : String,
  mode : String,
) -> AppState {
  let body_json = if lang == "" {
    "{\"mode\": \"raw\", \"raw\": \"\{escape_test_json(raw)}\"}"
  } else {
    "{\"mode\": \"raw\", \"raw\": \"\{escape_test_json(raw)}\", \"options\": {\"raw\": {\"language\": \"\{lang}\"}}}"
  }
  let doc =
    $|{
    $|  "info": { "name": "tree demo" },
    $|  "item": [
    $|    {
    $|      "name": "node request",
    $|      "request": {
    $|        "method": "POST",
    $|        "header": [],
    $|        "body": \{body_json},
    $|        "url": { "raw": "http://127.0.0.1:1/node" }
    $|      }
    $|    }
    $|  ]
    $|}
  let collection = @collection.parse_collection_json(doc) catch {
    _ => abort("bad collection")
  }
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  ignore(mode)
  state
}

///|
fn escape_test_json(text : String) -> String {
  json_escape_string(text)
}

///|
/// JSON 模型：合法 / 占位符往返、增删、类型转换、校验与错误路径。
async test "body tree json model parses placeholders and round-trips" {
  let root = json_tree_doc_of(
    "{\"id\": {{id}}, \"name\": \"alice\", \"n\": 1.5, \"ok\": true}",
  )
  let text = serialize_json_tree(root)
  assert_true(text.contains("\"id\": {{id}}"))
  assert_true(text.contains("\"name\": \"alice\""))
  assert_true(text.contains("\"n\": 1.5"))
  assert_true(text.contains("\"ok\": true"))
  match root {
    ObjectNode(entries) => {
      assert_eq(entries.length(), 4)
      match entries[0].1 {
        VarNode(token) => assert_eq(token, "{{id}}")
        _ => fail("expected var node")
      }
      match entries[1].1 {
        StringNode(value) => assert_eq(value, "alice")
        _ => fail("expected string node")
      }
    }
    _ => fail("expected object root")
  }
  // 字符串里的 {{var}} 必须保持字符串节点
  let quoted = json_tree_doc_of("{\"s\": \"{{v}}\"}")
  match quoted {
    ObjectNode(entries) =>
      match entries[0].1 {
        StringNode(value) => assert_eq(value, "{{v}}")
        _ => fail("quoted placeholder should stay string")
      }
    _ => fail("expected object")
  }
  assert_true(serialize_json_tree(quoted).contains("\"s\": \"{{v}}\""))
  // 转义字符往返
  let escaped = json_tree_doc_of("{\"q\": \"a\\n\\\"b\\\\c\"}")
  assert_true(serialize_json_tree(escaped).contains("a\\n\\\"b\\\\c"))
  // 错误输入
  match parse_json_tree("{bad") {
    Ok(_) => fail("should reject invalid json")
    Err(_) => ()
  }
}

///|
async test "body tree json model supports add/delete/convert operations" {
  let root = json_tree_doc_of("{\"a\": 1, \"b\": [true]}")
  let with_member = json_add_child_at(
    root,
    "$",
    Some(json_unique_key(root, "a")),
    StringNode("x"),
  )
  assert_true(serialize_json_tree(with_member).contains("\"a_2\": \"x\""))
  let with_item = json_add_child_at(with_member, "$/1", None, NumberNode("3"))
  assert_true(serialize_json_tree(with_item).contains("3"))
  let deleted = json_delete_at(with_item, "$/0")
  assert_false(serialize_json_tree(deleted).contains("\"a\": 1"))
  let converted = json_convert_node(NumberNode("42"), StringKind)
  assert_true(serialize_json_tree(converted).contains("\"42\""))
  let back = json_convert_node(converted, NumberKind)
  assert_true(serialize_json_tree(back) == "42")
  assert_true(validate_json_cell(NumberKind, "1e3") is None)
  assert_true(validate_json_cell(NumberKind, "1.") is Some(_))
  assert_true(validate_json_cell(VarKind, "{{token}}") is None)
  assert_true(validate_json_cell(VarKind, "token") is Some(_))
}

///|
/// XML 模型：声明 / 属性转义 / 增删改 / 错误回退。
async test "body tree xml model preserves prolog and escapes attributes" {
  let doc = xml_tree_doc_of(
    "<?xml version=\"1.0\"?><user id=\"a&amp;b\"><name>alice</name><tag>1</tag></user>",
  )
  let text = serialize_xml_tree(doc)
  assert_true(text.has_prefix("<?xml version=\"1.0\"?>"))
  assert_true(text.contains("<user id=\"a&amp;b\">"))
  assert_true(text.contains("<name>alice</name>"))
  let renamed = xml_set_attr_value(doc, "$", 0, "x\"y")
  assert_true(serialize_xml_tree(renamed).contains("id=\"x&quot;y\""))
  let added_attr = xml_add_attr_at(renamed, "$", "role", "admin")
  assert_true(serialize_xml_tree(added_attr).contains("role=\"admin\""))
  let added_child = xml_add_child_at(
    added_attr,
    "$",
    ElementNode("note", [], [TextNode("hi")]),
  )
  let child_text = serialize_xml_tree(added_child)
  assert_true(child_text.contains("<note>hi</note>"))
  let deleted = xml_delete_attr_at(added_child, "$", 1)
  assert_false(serialize_xml_tree(deleted).contains("role="))
  assert_true(is_valid_xml_name("tag"))
  assert_false(is_valid_xml_name("bad name"))
  assert_false(is_valid_xml_name("<tag>"))
  match parse_xml_tree("<not-closed>") {
    Ok(_) => fail("should reject invalid xml")
    Err(_) => ()
  }
}

///|
/// 编辑器：json body 打开即树编辑；编辑节点/新增/删除同步正文并保留 raw_language。
async test "body tree editor edits json nodes and persists raw+json" {
  let state = tree_editor_state_with_body(
    "{\n  \"id\": {{id}},\n  \"name\": \"alice\"\n}", "json", "",
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.body_mode, BodyMode::Json)
  assert_eq(editor.tab, Some(RequestTab::Body))
  assert_true(editor.body_tree is Some(_))
  // 打开不重排原文
  assert_true(editor.body.text().contains("\"id\": {{id}}"))
  assert_false(editor.is_dirty())
  editor.active = EditField::BodyTree
  // 选中第 2 个成员（name）的 value 格并编辑
  editor.tree_set_selected(JsonNodeRow("$/1"))
  let tree = editor.body_tree.unwrap()
  assert_eq(tree.cell, ValueCell)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.tree_editing_active())
  let buf = editor.tree_editing_buffer().unwrap()
  buf.set_text("bob")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_false(editor.tree_editing_active())
  assert_true(editor.body.text().contains("\"name\": \"bob\""))
  assert_true(editor.is_dirty())
  // 在根对象上按 a 加成员：自动 new_key，随后 Ctrl+D 删除
  editor.tree_set_selected(JsonNodeRow("$"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  assert_true(editor.body.text().contains("\"new_key\": \"\""))
  editor.tree_set_selected(JsonNodeRow("$/2"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('d'), ctrl=true), state))
  assert_false(editor.body.text().contains("\"new_key\""))
  // kind 菜单：把 name 改成 number（默认 0）
  editor.tree_set_selected(JsonNodeRow("$/1"))
  editor.body_tree.unwrap().set_cell(KindCell)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.body_tree.unwrap().kind_menu_open)
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_false(editor.body_tree.unwrap().kind_menu_open)
  assert_true(editor.body.text().contains("\"name\": 0"))
  // `t` 快捷键直接打开类型菜单（无需先手动切到 type 格）
  ignore(handle_text_mode(key(@input.KeyCode::Char('t')), state))
  assert_true(editor.body_tree.unwrap().kind_menu_open)
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(editor.body_tree.unwrap().kind_menu_open)
  // 鼠标点击类型徽标列 → 落到 KindCell
  let kind_cell = editor_tree_cell_at_col(editor, JsonNodeRow("$/1"), 17)
  assert_true(kind_cell == Some(KindCell))
  // 点 value 直接进入值编辑（不再切类型菜单）
  state.last_layout = Some(
    Layout::compute(
      80,
      24,
      editing=true,
    ),
  )
  let layout = state.last_layout.unwrap()
  let pane = layout.pane(PaneId::Request).unwrap()
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 5 + 1,
        1 + pane.inner_left() + 24,
      ),
      state,
    ),
  )
  assert_true(editor.tree_editing_active())
  let value_buf = editor.tree_editing_buffer().unwrap()
  assert_eq(value_buf.text(), "0")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(editor.tree_editing_active())
  // 点 type 徽标（同 auth 类型）：开类型菜单
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 5 + 1,
        1 + pane.inner_left() + 17,
      ),
      state,
    ),
  )
  assert_true(editor.body_tree.unwrap().kind_menu_open)
  let kind_rect = kind_dropdown_rect(layout, editor).unwrap()
  // 类型菜单渲染为下拉框（与 auth 类型下拉一致）
  let (_, base_frame) = frame_fixture()
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    ..base_frame,
    layout,
    view: state.view,
    title: state.title,
    details: state.details,
    response: state.response,
    focus: Focus::Request,
    request_scroll: state.request_scroll,
    request_tab: state.request_tab,
    show_builtin_headers: state.show_builtin_headers,
    show_auth_secrets: state.show_auth_secrets,
    folds: state.folds,
    editor: state.editor,
  })
  let screen_text = rows_text(screen)
  assert_true(screen_text.contains("┌"))
  assert_true(screen_text.contains("> number"))
  assert_true(screen_text.contains("boolean"))
  // 点击菜单中的 string 选项：切换类型、关闭菜单并同步正文
  let mut string_index = 0
  for i, label in json_kind_options() {
    if label == "string" {
      string_index = i
    }
  }
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        kind_rect.top + 1 + string_index + 1,
        kind_rect.left + 3,
      ),
      state,
    ),
  )
  assert_false(editor.body_tree.unwrap().kind_menu_open)
  assert_true(editor.body.text().contains("\"name\": \"0\""))
  // 保存 / 发送口径：fixed content-type + raw_language json
  let send = editor.to_send_request()
  assert_true(send.headers.contains(("Content-Type", "application/json")))
  let draft = editor.to_request_draft()
  assert_eq(draft.body_config.mode, BodyMode::Json)
  assert_eq(draft.body_config.raw_language, Some("json"))
  let coll_body = draft.body_config.to_collection_body().unwrap()
  assert_eq(coll_body.mode, "raw")
  assert_eq(coll_body.raw_language, Some("json"))
  // Esc 触发 UnsavedPrompt，按 s 保存并退出编辑
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s')), state))
  assert_true(state.editor is None)
}

///|
/// 编辑器：XML 树渲染与标签名编辑；非法 XML 回退文本并可用 Ctrl+R 重解析。
async test "body tree editor edits xml tag and falls back on invalid xml" {
  let state = tree_editor_state_with_body(
    "<user><name>alice</name></user>", "xml", "",
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.body_mode, BodyMode::Xml)
  editor.active = EditField::BodyTree
  editor.tree_set_selected(XmlElementRow("$/0"))
  let tree = editor.body_tree.unwrap()
  assert_eq(tree.cell, TagCell)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  let buf = editor.tree_editing_buffer().unwrap()
  buf.set_text("person")
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.body.text().contains("<person>"))
  assert_true(editor.body.text().contains("</person>"))
  // 非法文本回退到 Body 文本编辑，修好后 Ctrl+R 回树
  editor.body.set_text("<broken")
  editor.body_mode = BodyMode::Xml
  editor.body_tree = None
  editor.body_tree_error = Some("invalid XML")
  editor.active = EditField::Body
  assert_false(editor.tree_reparse())
  editor.body.set_text("<fixed/>")
  assert_true(editor.tree_reparse())
  assert_eq(editor.active, EditField::BodyTree)
  assert_true(editor.body_tree is Some(_))
}

///|
/// BodyConfig 映射：raw + json/xml 提升为显式模式，其它语言留在 raw；空正文保留类型。
async test "body config maps json/xml raw languages to explicit modes" {
  let json_body = @collection.Body::make(
    "raw",
    raw="{\"a\": 1}",
    raw_language="JSON",
  )
  let json_cfg = BodyConfig::from_collection(Some(json_body))
  assert_eq(json_cfg.mode, BodyMode::Json)
  assert_eq(json_cfg.content_type(), Some("application/json"))
  assert_eq(json_cfg.to_collection_body().unwrap().raw_language, Some("json"))
  let xml_cfg = BodyConfig::from_collection(
    Some(@collection.Body::make("raw", raw="<a/>", raw_language="xml")),
  )
  assert_eq(xml_cfg.mode, BodyMode::Xml)
  assert_eq(xml_cfg.content_type(), Some("application/xml"))
  let html_cfg = BodyConfig::from_collection(
    Some(@collection.Body::make("raw", raw="<p>", raw_language="html")),
  )
  assert_eq(html_cfg.mode, BodyMode::Raw)
  assert_eq(html_cfg.content_type(), Some("text/html"))
  let empty_json = BodyConfig::none()
  let explicit = { ..empty_json, mode: BodyMode::Json, }
  assert_true(explicit.content_type() == Some("application/json"))
  assert_true(explicit.to_collection_body() is Some(_))
}

///|
/// 浏览态 JSON 树：点 value 直接进编辑态编辑值，点 type 徽标开类型菜单并可用鼠标切换。
async test "browse json value click edits value and type badge opens kind menu" {
  let state = tree_editor_state_with_body("{\"name\": \"alice\"}", "json", "")
  state.editor = None
  state.request_tab = Some(RequestTab::Body)
  let preview_layout = Layout::compute(
    80,
    24,
    request_rows_hint=Some(state.request_view_lines().length()),
  )
  state.last_layout = Some(preview_layout)
  let pane = preview_layout.pane(PaneId::Request).unwrap()
  // 浏览态 body 内容：第 0 行 `[json]` 徽标，第 1 行根对象，第 2 行 `name` 值
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 2 + 2 + 1,
        1 + pane.inner_left() + 24,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Body))
  assert_eq(editor.active, EditField::BodyTree)
  assert_false(editor.body_tree.unwrap().kind_menu_open)
  assert_true(editor.body_tree.unwrap().selected == JsonNodeRow("$/0"))
  assert_true(editor.tree_editing_active())
  let value_buf = editor.tree_editing_buffer().unwrap()
  assert_eq(value_buf.text(), "alice")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(editor.tree_editing_active())
  // 点 type 徽标 → 开类型菜单
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 2 + 2 + 1,
        1 + pane.inner_left() + 17,
      ),
      state,
    ),
  )
  assert_true(editor.body_tree.unwrap().kind_menu_open)
  // 模拟下一帧重绘：布局按编辑态行数重算，菜单锚定选中行
  let layout = Layout::compute(
    80,
    24,
    editing=true,
  )
  state.last_layout = Some(layout)
  let rect = kind_dropdown_rect(layout, editor).unwrap()
  let mut number_index = 0
  for i, label in json_kind_options() {
    if label == "number" {
      number_index = i
    }
  }
  ignore(
    handle_mouse(
      @input.MouseEvent::MouseEvent(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        rect.top + 1 + number_index + 1,
        rect.left + 3,
      ),
      state,
    ),
  )
  assert_false(editor.body_tree.unwrap().kind_menu_open)
  assert_true(editor.body.text().contains("\"name\": 0"))
}

///|
test "parse_json_tree rejects excessive nesting depth without stack overflow" {
  let deep = "[".repeat(150) + "]".repeat(150)
  match parse_json_tree(deep) {
    Err(msg) => assert_true(msg.contains("nesting too deep"))
    Ok(_) => fail("expected nesting depth error")
  }
}
