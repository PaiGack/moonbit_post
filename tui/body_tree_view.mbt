///|
/// JSON / XML 树编辑器的行渲染（纯函数）：给 `editor_lines` 输出 DetailLine，
/// 同时给鼠标命中 / caret 行提供同一份可见行列表。

///|
fn tree_edit_for(
  tree : BodyTreeState,
  target : TreeRowTarget,
  cell : BodyTreeCell,
) -> BodyTreeInlineEdit? {
  match tree.editing {
    Some(edit) if edit.target == target && edit.cell == cell => Some(edit)
    _ => None
  }
}

///|
/// 给 `BodyTreeState` 用的内联编辑匹配。
pub fn BodyTreeState::active_cell_match(
  self : BodyTreeState,
  target : TreeRowTarget,
  cell : BodyTreeCell,
) -> BodyTreeInlineEdit? {
  tree_edit_for(self, target, cell)
}

///|
fn tree_mark(selected : Bool, focused : Bool) -> String {
  if selected && focused {
    "> "
  } else {
    "  "
  }
}

///|
fn selected_cell_style(selected : Bool, active : Bool, normal : Style) -> Style {
  if selected && active {
    style_cursor
  } else {
    normal
  }
}

///|
fn push_json_key_spans(
  spans : Array[Span],
  tree : BodyTreeState,
  target : TreeRowTarget,
  key : String,
  selected : Bool,
) -> Unit {
  spans.push(Span::new("\"", style_dim))
  match tree.active_cell_match(target, KeyCell) {
    Some(edit) =>
      append_caret_spans(
        spans,
        edit.buffer.text(),
        edit.buffer.caret,
        style_key,
      )
    None => {
      let key_style = selected_cell_style(
        selected,
        tree.cell == KeyCell,
        style_key,
      )
      spans.push(Span::new(json_escape_string(key), key_style))
    }
  }
  spans.push(Span::new("\": ", style_dim))
}

///|
fn json_node_preview(node : JsonNode, collapsed : Bool) -> (String, Style) {
  match node {
    StringNode(text) => ("\"" + json_escape_string(text) + "\"", style_string)
    NumberNode(text) => (text, style_number)
    BoolNode(value) => (if value { "true" } else { "false" }, style_bool)
    NullNode => ("null", style_bool)
    VarNode(token) => (token, style_warn)
    ObjectNode(entries) =>
      if entries.is_empty() {
        ("{}", style_default)
      } else if collapsed {
        ("{ ... }", style_dim)
      } else {
        ("{", style_dim)
      }
    ArrayNode(items) =>
      if items.is_empty() {
        ("[]", style_default)
      } else if collapsed {
        ("[ ... ]", style_dim)
      } else {
        ("[", style_dim)
      }
  }
}

///|
fn render_json_tree_row(
  tree : BodyTreeState,
  row : BodyTreeRowInfo,
  focused : Bool,
) -> DetailLine {
  let spans : Array[Span] = []
  let selected = focused && tree.selected == row.target
  spans.push(Span::new(tree_mark(selected, focused), style_title))
  if row.depth > 0 {
    spans.push(Span::new(spaces(row.depth * 2), style_default))
  }
  match row.target {
    JsonNodeRow(path) =>
      match tree.data {
        JsonTree(Some(root)) =>
          match json_key_and_node(root, path) {
            Some((key_opt, node)) => {
              if row.foldable {
                let mark = if row.collapsed { "+ " } else { "- " }
                spans.push(Span::new(mark, style_dim))
              } else {
                spans.push(Span::new("  ", style_default))
              }
              match key_opt {
                Some(key) =>
                  push_json_key_spans(spans, tree, row.target, key, selected)
                None => ()
              }
              let kind = node.kind()
              spans.push(Span::new("[", style_title))
              let kind_style = selected_cell_style(
                selected,
                tree.cell == KindCell,
                style_active,
              )
              spans.push(Span::new(kind.label(), kind_style))
              spans.push(Span::new("]", style_title))
              match node {
                StringNode(_) | NumberNode(_) | VarNode(_) | BoolNode(_) => {
                  spans.push(Span::new(" ", style_default))
                  let (text, style) = json_node_preview(node, row.collapsed)
                  match tree.active_cell_match(row.target, ValueCell) {
                    Some(edit) =>
                      if node is StringNode(_) {
                        spans.push(Span::new("\"", style_dim))
                        append_caret_spans(
                          spans,
                          edit.buffer.text(),
                          edit.buffer.caret,
                          style_string,
                        )
                        spans.push(Span::new("\"", style_dim))
                      } else {
                        append_caret_spans(
                          spans,
                          edit.buffer.text(),
                          edit.buffer.caret,
                          style,
                        )
                      }
                    None => {
                      let value_style = selected_cell_style(
                        selected,
                        tree.cell == ValueCell,
                        style,
                      )
                      spans.push(Span::new(text, value_style))
                    }
                  }
                }
                ObjectNode(_) | ArrayNode(_) | NullNode => ()
              }
            }
            None => spans.push(Span::new("(node not found)", style_dim))
          }
        _ => spans.push(Span::new("(empty)", style_dim))
      }
    JsonAddMemberRow(_) => {
      let style = selected_cell_style(selected, true, style_dim)
      spans.push(Span::new("+ add member", style))
    }
    JsonAddItemRow(_) => {
      let style = selected_cell_style(selected, true, style_dim)
      spans.push(Span::new("+ add item", style))
    }
    _ => spans.push(Span::new("", style_default))
  }
  DetailLine::new(spans, None)
}

///|
fn render_xml_tree_row(
  tree : BodyTreeState,
  row : BodyTreeRowInfo,
  focused : Bool,
) -> DetailLine {
  let spans : Array[Span] = []
  let selected = focused && tree.selected == row.target
  spans.push(Span::new(tree_mark(selected, focused), style_title))
  if row.depth > 0 {
    spans.push(Span::new(spaces(row.depth * 2), style_default))
  }
  match tree.data {
    XmlTree(Some(doc)) =>
      match row.target {
        XmlElementRow(path) =>
          match xml_node_at(doc.root, path) {
            Some(ElementNode(name, _, _)) => {
              if row.foldable {
                let mark = if row.collapsed { "+ " } else { "- " }
                spans.push(Span::new(mark, style_dim))
              } else {
                spans.push(Span::new("  ", style_default))
              }
              spans.push(Span::new("<", style_default))
              match tree.active_cell_match(row.target, TagCell) {
                Some(edit) =>
                  append_caret_spans(
                    spans,
                    edit.buffer.text(),
                    edit.buffer.caret,
                    style_key,
                  )
                None => {
                  let tag_style = selected_cell_style(
                    selected,
                    tree.cell == TagCell,
                    style_key,
                  )
                  spans.push(Span::new(name, tag_style))
                }
              }
              if row.foldable {
                if row.collapsed {
                  spans.push(Span::new("> ... </", style_dim))
                  spans.push(Span::new(name, style_key))
                  spans.push(Span::new(">", style_dim))
                } else {
                  spans.push(Span::new(">", style_default))
                }
              } else {
                spans.push(Span::new("/>", style_default))
              }
            }
            _ => spans.push(Span::new("(element not found)", style_dim))
          }
        XmlAttrRow(elem_path, attr_index) =>
          match xml_node_at(doc.root, elem_path) {
            Some(ElementNode(_, attrs, _)) =>
              if attr_index >= 0 && attr_index < attrs.length() {
                let (name, value) = attrs[attr_index]
                spans.push(Span::new("@", style_dim))
                match tree.active_cell_match(row.target, AttrNameCell) {
                  Some(edit) =>
                    append_caret_spans(
                      spans,
                      edit.buffer.text(),
                      edit.buffer.caret,
                      style_key,
                    )
                  None => {
                    let name_style = selected_cell_style(
                      selected,
                      tree.cell == AttrNameCell,
                      style_key,
                    )
                    spans.push(Span::new(name, name_style))
                  }
                }
                spans.push(Span::new(" = \"", style_dim))
                match tree.active_cell_match(row.target, AttrValueCell) {
                  Some(edit) =>
                    append_caret_spans(
                      spans,
                      edit.buffer.text(),
                      edit.buffer.caret,
                      style_string,
                    )
                  None => {
                    let value_style = selected_cell_style(
                      selected,
                      tree.cell == AttrValueCell,
                      style_string,
                    )
                    spans.push(Span::new(value, value_style))
                  }
                }
                spans.push(Span::new("\"", style_dim))
              } else {
                spans.push(Span::new("(attribute not found)", style_dim))
              }
            _ => spans.push(Span::new("(element not found)", style_dim))
          }
        XmlTextRow(path) =>
          match xml_node_at(doc.root, path) {
            Some(TextNode(text)) => {
              spans.push(Span::new("#text: ", style_dim))
              match tree.active_cell_match(row.target, TextCell) {
                Some(edit) =>
                  append_caret_spans(
                    spans,
                    edit.buffer.text(),
                    edit.buffer.caret,
                    style_string,
                  )
                None => {
                  let text_style = selected_cell_style(
                    selected,
                    tree.cell == TextCell,
                    style_default,
                  )
                  spans.push(Span::new(text, text_style))
                }
              }
            }
            _ => spans.push(Span::new("(text not found)", style_dim))
          }
        XmlReadOnlyRow(path) =>
          match xml_node_at(doc.root, path) {
            Some(CommentNode(comment)) => {
              let text = "<!-- " + comment.trim().to_owned() + " -->"
              spans.push(Span::new(text, style_dim))
            }
            Some(CDataNode(cdata)) =>
              spans.push(Span::new("<![CDATA[" + cdata + "]]>", style_dim))
            Some(PINode(pi)) => {
              let pi_text = pi.trim().to_owned()
              spans.push(Span::new("<" + pi_text + "?>", style_dim))
            }
            Some(RefNode(ref_name)) =>
              spans.push(Span::new(ref_name, style_dim))
            _ => spans.push(Span::new("(read-only)", style_dim))
          }
        XmlAddChildRow(_) => {
          let style = selected_cell_style(selected, true, style_dim)
          spans.push(Span::new("+ add child", style))
        }
        XmlAddAttrRow(_) => {
          let style = selected_cell_style(selected, true, style_dim)
          spans.push(Span::new("+ add attribute", style))
        }
        _ => spans.push(Span::new("", style_default))
      }
    _ =>
      match row.target {
        EmptyRootRow =>
          spans.push(Span::new("(empty) press a / Enter to add", style_dim))
        _ => ()
      }
  }
  DetailLine::new(spans, None)
}

///|
/// 编辑态 JSON / XML 树内容行（不含模式徽标行，供 `editor_lines` 追加）。
pub fn editor_tree_lines(
  editor : EditorState,
  focused : Bool,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  match editor.body_tree {
    None => ()
    Some(tree) => {
      let rows = tree.rows()
      for row in rows {
        match tree.data {
          JsonTree(_) => lines.push(render_json_tree_row(tree, row, focused))
          XmlTree(_) => lines.push(render_xml_tree_row(tree, row, focused))
        }
      }
      match tree.message {
        Some(message) => {
          let style = if tree.message_error { style_warn } else { style_dim }
          lines.push(DetailLine::plain("  ! " + message, style))
        }
        None => ()
      }
    }
  }
  lines
}

///|

///|
/// 浏览态 Json/Xml 只读树预览：返回「行 + 每行对应的树目标」，
/// 折叠状态从 `folds` 的 `req:` 前缀路径同步。
pub fn body_tree_preview_lines(
  format : BodyTreeFormat,
  text : String,
  folds : Map[String, Unit],
) -> (Array[DetailLine], Array[TreeRowTarget]) {
  match BodyTreeState::from_text(format, text) {
    Ok(tree) => {
      for path, _ in folds {
        if path.has_prefix("req:") {
          let stripped = path[4:].to_owned()
          if !tree.folds.contains(stripped) {
            tree.folds.push(stripped)
          }
        }
      }
      let lines : Array[DetailLine] = []
      let targets : Array[TreeRowTarget] = []
      let rows = tree.rows()
      for row in rows {
        match row.target {
          JsonAddMemberRow(_)
          | JsonAddItemRow(_)
          | XmlAddChildRow(_)
          | XmlAddAttrRow(_)
          | EmptyRootRow => continue
          _ => ()
        }
        targets.push(row.target)
        let line = match tree.data {
          JsonTree(_) => render_json_tree_row(tree, row, false)
          XmlTree(_) => render_xml_tree_row(tree, row, false)
        }
        let fold_path = match (row.target, row.foldable) {
          (JsonNodeRow(path), true) => Some("req:" + path)
          (XmlElementRow(path), true) => Some("req:" + path)
          _ => None
        }
        lines.push(DetailLine::new(line.spans, fold_path))
      }
      (lines, targets)
    }
    Err(_) => ([], [])
  }
}

///|
/// 编辑态 `BodyTree` 当前选中行在 `editor_lines` 里的行号（从 0 起）。
pub fn editor_tree_caret_line(editor : EditorState) -> Int32 {
  match editor.body_tree {
    None => 3
    Some(tree) => {
      let rows = tree.rows()
      let mut index = 0
      for i, row in rows {
        if row.target == tree.selected {
          index = i
          break
        }
      }
      3 + index
    }
  }
}

///|
/// 编辑态正文区第 `content_row` 行（0 = 模式徽标）对应的树目标。
pub fn editor_tree_target_at_content_row(
  editor : EditorState,
  content_row : Int32,
) -> TreeRowTarget? {
  if content_row <= 0 {
    return None
  }
  match editor.body_tree {
    None => None
    Some(tree) => {
      let rows = tree.rows()
      let index = content_row - 1
      if index >= 0 && index < rows.length() {
        Some(rows[index].target)
      } else {
        None
      }
    }
  }
}

///|
/// 按面板内列偏移反算树行上点中的编辑格（鼠标点击用，与渲染布局同口径）。
pub fn editor_tree_cell_at_col(
  editor : EditorState,
  target : TreeRowTarget,
  col_in_pane : Int32,
) -> BodyTreeCell? {
  let tree = match editor.body_tree {
    Some(tree) => tree
    None => return None
  }
  let row_depth = match row_info_of(tree.rows(), target) {
    Some(info) => info.depth
    None =>
      match target {
        JsonNodeRow(path) | XmlElementRow(path) | XmlTextRow(path) =>
          tree_path_segments(path).length()
        XmlAttrRow(path, _) => tree_path_segments(path).length() + 1
        _ => 0
      }
  }
  let mark_w = 2
  let indent_w = row_depth * 2
  let fold_w = match target {
    JsonNodeRow(_) | XmlElementRow(_) => 2
    _ => 0
  }
  let mut x = mark_w + indent_w + fold_w
  match (target, tree.data) {
    (JsonNodeRow(path), JsonTree(Some(root))) =>
      match json_key_and_node(root, path) {
        Some((key_opt, node)) => {
          let cells = tree.cells_for(target)
          match key_opt {
            Some(key) => {
              let key_w = display_width(json_escape_string(key)) + 4
              if col_in_pane < x + key_w && cells.contains(KeyCell) {
                return Some(KeyCell)
              }
              x = x + key_w
            }
            None => ()
          }
          let kind_w = display_width("[" + node.kind().label() + "]")
          if col_in_pane >= x && col_in_pane < x + kind_w {
            return Some(KindCell)
          }
          x = x + kind_w
          if col_in_pane >= x + 1 && cells.contains(ValueCell) {
            return Some(ValueCell)
          }
          None
        }
        None => None
      }
    (XmlElementRow(path), XmlTree(Some(doc))) =>
      match xml_node_at(doc.root, path) {
        Some(ElementNode(name, _, _)) => {
          let tag_w = display_width(name)
          if col_in_pane >= x + 1 && col_in_pane < x + 1 + tag_w {
            Some(TagCell)
          } else {
            None
          }
        }
        _ => None
      }
    (XmlAttrRow(elem_path, attr_index), XmlTree(Some(doc))) =>
      match xml_node_at(doc.root, elem_path) {
        Some(ElementNode(_, attrs, _)) =>
          if attr_index >= 0 && attr_index < attrs.length() {
            let (name, value) = attrs[attr_index]
            let name_start = x + 1
            let name_w = display_width(name)
            if col_in_pane >= name_start && col_in_pane < name_start + name_w {
              return Some(AttrNameCell)
            }
            let value_start = name_start + name_w + 4
            if col_in_pane >= value_start &&
              col_in_pane < value_start + display_width(value) {
              return Some(AttrValueCell)
            }
            None
          } else {
            None
          }
        _ => None
      }
    (XmlTextRow(_), XmlTree(Some(_))) =>
      if col_in_pane >= x + 7 {
        Some(TextCell)
      } else {
        None
      }
    _ => None
  }
}
