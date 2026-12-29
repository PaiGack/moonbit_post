///|
/// JSON / XML 请求体的树编辑状态与操作（纯状态机，不碰终端）。
///
/// 编辑态里树是真相；每次结构 / 文本提交后调用 `sync_body_from_tree`
/// 把规范文本写回 `EditorState.body`，保存 / 发送 / 快照都读同一份正文。

///|
/// 树行内可编辑格。
#derive(Eq, Debug)
pub(all) enum BodyTreeCell {
  KeyCell
  KindCell
  ValueCell
  TagCell
  AttrNameCell
  AttrValueCell
  TextCell
}

///|
/// 树上的可见行目标（选中、折叠、鼠标命中共用）。
#derive(Eq, Debug)
pub(all) enum TreeRowTarget {
  JsonNodeRow(String)
  JsonAddMemberRow(String)
  JsonAddItemRow(String)
  XmlElementRow(String)
  XmlAttrRow(String, Int32)
  XmlTextRow(String)
  XmlReadOnlyRow(String)
  XmlAddChildRow(String)
  XmlAddAttrRow(String)
  EmptyRootRow
}

///|
/// 可见行信息（渲染、上下移动共用）。
#derive(Eq, Debug)
pub(all) struct BodyTreeRowInfo {
  target : TreeRowTarget
  depth : Int32
  foldable : Bool
  collapsed : Bool
}

///|
/// 单元格内联编辑草稿。
#derive(Eq, Debug)
pub(all) struct BodyTreeInlineEdit {
  target : TreeRowTarget
  cell : BodyTreeCell
  buffer : TextBuffer
}

///|
/// 编辑态树状态。
#derive(Eq, Debug)
pub(all) struct BodyTreeState {
  mut format : BodyTreeFormat
  mut data : BodyTreeData
  mut selected : TreeRowTarget
  mut cell : BodyTreeCell
  mut folds : Array[String]
  mut editing : BodyTreeInlineEdit?
  mut kind_menu_open : Bool
  mut kind_menu_index : Int32
  mut message : String?
  mut message_error : Bool
}

///|
fn json_key_and_node(root : JsonNode, path : String) -> (String?, JsonNode)? {
  if path == "$" || path == "" {
    return Some((None, root))
  }
  let parent_path = match tree_parent_path(path) {
    Some(p) => p
    None => return None
  }
  let index = match tree_last_index(path) {
    Some(i) => i
    None => return None
  }
  match json_node_at(root, parent_path) {
    Some(ObjectNode(entries)) =>
      if index >= 0 && index < entries.length() {
        Some((Some(entries[index].0), entries[index].1))
      } else {
        None
      }
    Some(ArrayNode(items)) =>
      if index >= 0 && index < items.length() {
        Some((None, items[index]))
      } else {
        None
      }
    _ => None
  }
}

///|
fn collect_json_rows(
  out : Array[BodyTreeRowInfo],
  node : JsonNode,
  path : String,
  depth : Int32,
  folds : Array[String],
) -> Unit {
  let foldable = match node {
    ObjectNode(entries) => !entries.is_empty()
    ArrayNode(items) => !items.is_empty()
    _ => false
  }
  let collapsed = foldable && folds.contains(path)
  out.push({ target: JsonNodeRow(path), depth, foldable, collapsed, })
  if folded_offset(collapsed) {
    return
  }
  match node {
    ObjectNode(entries) => {
      for i, entry in entries {
        collect_json_rows(
          out,
          entry.1,
          tree_child_path(path, i),
          depth + 1,
          folds,
        )
      }
      out.push({
        target: JsonAddMemberRow(path),
        depth: depth + 1,
        foldable: false,
        collapsed: false,
      })
    }
    ArrayNode(items) => {
      for i, item in items {
        collect_json_rows(out, item, tree_child_path(path, i), depth + 1, folds)
      }
      out.push({
        target: JsonAddItemRow(path),
        depth: depth + 1,
        foldable: false,
        collapsed: false,
      })
    }
    _ => ()
  }
}

///|
fn folded_offset(collapsed : Bool) -> Bool {
  collapsed
}

///|
fn collect_xml_rows(
  out : Array[BodyTreeRowInfo],
  node : XmlNode,
  path : String,
  depth : Int32,
  folds : Array[String],
) -> Unit {
  match node {
    ElementNode(_, attrs, children) => {
      let foldable = !attrs.is_empty() || !children.is_empty()
      let collapsed = foldable && folds.contains(path)
      out.push({ target: XmlElementRow(path), depth, foldable, collapsed, })
      if collapsed {
        return
      }
      for i, _attr in attrs {
        out.push({
          target: XmlAttrRow(path, i),
          depth: depth + 1,
          foldable: false,
          collapsed: false,
        })
      }
      for i, child in children {
        let child_path = tree_child_path(path, i)
        match child {
          ElementNode(_, _, _) =>
            collect_xml_rows(out, child, child_path, depth + 1, folds)
          TextNode(_) =>
            out.push({
              target: XmlTextRow(child_path),
              depth: depth + 1,
              foldable: false,
              collapsed: false,
            })
          _ =>
            out.push({
              target: XmlReadOnlyRow(child_path),
              depth: depth + 1,
              foldable: false,
              collapsed: false,
            })
        }
      }
      out.push({
        target: XmlAddChildRow(path),
        depth: depth + 1,
        foldable: false,
        collapsed: false,
      })
      out.push({
        target: XmlAddAttrRow(path),
        depth: depth + 1,
        foldable: false,
        collapsed: false,
      })
    }
    _ => ()
  }
}

///|
/// 当前可见行（含动作行）列表。
pub fn BodyTreeState::rows(self : BodyTreeState) -> Array[BodyTreeRowInfo] {
  let out : Array[BodyTreeRowInfo] = []
  match self.data {
    JsonTree(Some(root)) => collect_json_rows(out, root, "$", 0, self.folds)
    JsonTree(None) => ()
    XmlTree(Some(doc)) => collect_xml_rows(out, doc.root, "$", 0, self.folds)
    XmlTree(None) => ()
  }
  if out.is_empty() {
    out.push({
      target: EmptyRootRow,
      depth: 0,
      foldable: false,
      collapsed: false,
    })
  }
  out
}

///|
pub fn BodyTreeState::is_empty_body(self : BodyTreeState) -> Bool {
  match self.data {
    JsonTree(None) | XmlTree(None) => true
    _ => false
  }
}

///|
fn row_index_of(
  rows : Array[BodyTreeRowInfo],
  target : TreeRowTarget,
) -> Int32? {
  for i, row in rows {
    if row.target == target {
      return Some(i)
    }
  }
  None
}

///|
fn row_info_of(
  rows : Array[BodyTreeRowInfo],
  target : TreeRowTarget,
) -> BodyTreeRowInfo? {
  match row_index_of(rows, target) {
    Some(i) => Some(rows[i])
    None => None
  }
}

///|
fn row_fold_path(target : TreeRowTarget) -> String? {
  match target {
    JsonNodeRow(path) => Some(path)
    XmlElementRow(path) => Some(path)
    _ => None
  }
}

///|
/// 某行可用的可编辑格（顺序：左 → 右）。
pub fn BodyTreeState::cells_for(
  self : BodyTreeState,
  target : TreeRowTarget,
) -> Array[BodyTreeCell] {
  let cells : Array[BodyTreeCell] = []
  match target {
    JsonNodeRow(path) =>
      match self.data {
        JsonTree(Some(root)) =>
          match json_key_and_node(root, path) {
            Some((key_opt, node)) => {
              match key_opt {
                Some(_) => cells.push(KeyCell)
                None => ()
              }
              cells.push(KindCell)
              match node {
                StringNode(_) | NumberNode(_) | BoolNode(_) | VarNode(_) =>
                  cells.push(ValueCell)
                _ => ()
              }
            }
            None => ()
          }
        _ => ()
      }
    XmlElementRow(_) => cells.push(TagCell)
    XmlAttrRow(_, _) => {
      cells.push(AttrNameCell)
      cells.push(AttrValueCell)
    }
    XmlTextRow(_) => cells.push(TextCell)
    JsonAddMemberRow(_)
    | JsonAddItemRow(_)
    | XmlReadOnlyRow(_)
    | XmlAddChildRow(_)
    | XmlAddAttrRow(_)
    | EmptyRootRow => ()
  }
  cells
}

///|
pub fn BodyTreeState::default_cell_for(
  self : BodyTreeState,
  target : TreeRowTarget,
) -> BodyTreeCell {
  let cells = self.cells_for(target)
  if cells.contains(ValueCell) {
    return ValueCell
  }
  if cells.contains(KindCell) {
    return KindCell
  }
  if cells.contains(AttrValueCell) {
    return AttrValueCell
  }
  if cells.contains(TextCell) {
    return TextCell
  }
  if cells.contains(TagCell) {
    return TagCell
  }
  if cells.contains(KeyCell) {
    return KeyCell
  }
  if !cells.is_empty() {
    return cells[0]
  }
  ValueCell
}

///|
/// 重置选中：尽量保留原 target，找不到就选第一行。
pub fn BodyTreeState::normalize_selection(self : BodyTreeState) -> Unit {
  let rows = self.rows()
  if row_index_of(rows, self.selected) is None {
    self.selected = if rows.is_empty() { EmptyRootRow } else { rows[0].target }
  }
  let cells = self.cells_for(self.selected)
  if !cells.is_empty() && !cells.contains(self.cell) {
    self.cell = self.default_cell_for(self.selected)
  }
}

///|
pub fn BodyTreeState::move_row(self : BodyTreeState, delta : Int32) -> Unit {
  let rows = self.rows()
  if rows.is_empty() {
    return
  }
  let current = match row_index_of(rows, self.selected) {
    Some(i) => i
    None => 0
  }
  let next = clamp(current + delta, 0, rows.length() - 1)
  let target = rows[next].target
  if target != self.selected {
    self.selected = target
    self.cell = self.default_cell_for(target)
  }
  self.editing = None
  self.kind_menu_open = false
  self.message = None
  self.message_error = false
}

///|
pub fn BodyTreeState::set_selected(
  self : BodyTreeState,
  target : TreeRowTarget,
) -> Unit {
  let rows = self.rows()
  if row_index_of(rows, target) is Some(_) {
    self.selected = target
    self.cell = self.default_cell_for(target)
    self.editing = None
    self.kind_menu_open = false
  }
}

///|
pub fn BodyTreeState::set_cell(
  self : BodyTreeState,
  cell : BodyTreeCell,
) -> Unit {
  let cells = self.cells_for(self.selected)
  if cells.contains(cell) {
    self.cell = cell
    self.editing = None
  }
}

///|
pub fn BodyTreeState::cycle_cell(self : BodyTreeState, delta : Int32) -> Unit {
  let cells = self.cells_for(self.selected)
  if cells.is_empty() {
    return
  }
  let mut index = 0
  for i, c in cells {
    if c == self.cell {
      index = i
    }
  }
  let n = cells.length()
  let next = ((index + delta) % n + n) % n
  self.cell = cells[next]
  self.editing = None
}

///|
pub fn BodyTreeState::selected_row(self : BodyTreeState) -> BodyTreeRowInfo? {
  row_info_of(self.rows(), self.selected)
}

///|
pub fn BodyTreeState::toggle_fold_selected(self : BodyTreeState) -> Unit {
  match self.selected_row() {
    Some(row) if row.foldable =>
      match row_fold_path(row.target) {
        Some(path) => self.toggle_fold_path(path)
        None => ()
      }
    _ => ()
  }
}

///|
pub fn BodyTreeState::toggle_fold_path(
  self : BodyTreeState,
  path : String,
) -> Unit {
  if self.folds.contains(path) {
    let out : Array[String] = []
    for p in self.folds {
      if p != path {
        out.push(p)
      }
    }
    self.folds = out
  } else {
    self.folds.push(path)
  }
  self.normalize_selection()
}

///|
/// 当前选中格可编辑的文本（不可编辑返回 `None`）。
pub fn BodyTreeState::cell_text(
  self : BodyTreeState,
  target : TreeRowTarget,
  cell : BodyTreeCell,
) -> String? {
  match target {
    JsonNodeRow(path) =>
      match self.data {
        JsonTree(Some(root)) =>
          match json_key_and_node(root, path) {
            Some((key_opt, node)) =>
              match cell {
                KeyCell => key_opt
                ValueCell =>
                  match node {
                    StringNode(text) | NumberNode(text) | VarNode(text) =>
                      Some(text)
                    BoolNode(value) =>
                      Some(if value { "true" } else { "false" })
                    _ => None
                  }
                _ => None
              }
            None => None
          }
        _ => None
      }
    XmlElementRow(path) =>
      match self.data {
        XmlTree(Some(doc)) =>
          match xml_node_at(doc.root, path) {
            Some(ElementNode(name, _, _)) =>
              match cell {
                TagCell => Some(name)
                _ => None
              }
            _ => None
          }
        _ => None
      }
    XmlAttrRow(elem_path, attr_index) =>
      match self.data {
        XmlTree(Some(doc)) =>
          match xml_node_at(doc.root, elem_path) {
            Some(ElementNode(_, attrs, _)) =>
              if attr_index >= 0 && attr_index < attrs.length() {
                match cell {
                  AttrNameCell => Some(attrs[attr_index].0)
                  AttrValueCell => Some(attrs[attr_index].1)
                  _ => None
                }
              } else {
                None
              }
            _ => None
          }
        _ => None
      }
    XmlTextRow(path) =>
      match self.data {
        XmlTree(Some(doc)) =>
          match xml_node_at(doc.root, path) {
            Some(TextNode(text)) =>
              match cell {
                TextCell => Some(text)
                _ => None
              }
            _ => None
          }
        _ => None
      }
    _ => None
  }
}

///|
/// 当前选中的 JSON 节点（用于类型菜单 / boolean 切换）。
pub fn BodyTreeState::selected_json_node(self : BodyTreeState) -> JsonNode? {
  match (self.selected, self.data) {
    (JsonNodeRow(path), JsonTree(Some(root))) => json_node_at(root, path)
    _ => None
  }
}

///|
pub fn BodyTreeState::selected_json_kind(self : BodyTreeState) -> JsonKind? {
  match self.selected_json_node() {
    Some(node) => Some(node.kind())
    None => None
  }
}

///|
/// 当前选中的是 JSON 节点行的 KindCell。
pub fn BodyTreeState::on_json_kind_cell(self : BodyTreeState) -> Bool {
  match self.selected {
    JsonNodeRow(_) => self.cell == KindCell
    _ => false
  }
}

///|
/// 当前选中的是 JSON boolean 的 ValueCell 或者是 action / empty 行。
pub fn BodyTreeState::on_json_bool_value(self : BodyTreeState) -> Bool {
  match (self.selected, self.cell, self.selected_json_node()) {
    (JsonNodeRow(_), ValueCell, Some(BoolNode(_))) => true
    _ => false
  }
}

///|
pub fn BodyTreeState::begin_edit(self : BodyTreeState) -> Bool {
  match self.cell_text(self.selected, self.cell) {
    Some(text) => {
      self.editing = Some({
        target: self.selected,
        cell: self.cell,
        buffer: TextBuffer::from_string(text),
      })
      self.message = None
      self.message_error = false
      true
    }
    None => false
  }
}

///|
pub fn BodyTreeState::cancel_edit(self : BodyTreeState) -> Unit {
  self.editing = None
  self.message = None
  self.message_error = false
}

///|
pub fn BodyTreeState::editing_buffer(self : BodyTreeState) -> TextBuffer? {
  match self.editing {
    Some(edit) => Some(edit.buffer)
    None => None
  }
}

///|
pub fn BodyTreeState::editing_active(self : BodyTreeState) -> Bool {
  self.editing is Some(_)
}

///|
fn replace_json_key(
  root : JsonNode,
  path : String,
  new_key : String,
) -> JsonNode {
  let parent_path = match tree_parent_path(path) {
    Some(p) => p
    None => return root
  }
  let index = match tree_last_index(path) {
    Some(i) => i
    None => return root
  }
  match json_node_at(root, parent_path) {
    Some(ObjectNode(entries)) => {
      let out : Array[(String, JsonNode)] = []
      for i, entry in entries {
        if i == index {
          out.push((new_key, entry.1))
        } else {
          out.push(entry)
        }
      }
      json_replace_at(root, parent_path, ObjectNode(out))
    }
    _ => root
  }
}

///|
/// 把单元格文本应用到树；合法更新 data 并返回 `None`，非法返回错误文案且不改树。
pub fn BodyTreeState::apply_cell_text(
  self : BodyTreeState,
  target : TreeRowTarget,
  cell : BodyTreeCell,
  text : String,
) -> String? {
  match (target, cell, self.data) {
    (JsonNodeRow(path), KeyCell, JsonTree(Some(root))) => {
      let new_root = replace_json_key(root, path, text)
      self.data = JsonTree(Some(new_root))
      None
    }
    (JsonNodeRow(path), ValueCell, JsonTree(Some(root))) =>
      match json_node_at(root, path) {
        Some(node) => {
          let kind = node.kind()
          match validate_json_cell(kind, text) {
            Some(error) => Some(error)
            None => {
              let replacement = match kind {
                StringKind => StringNode(text)
                NumberKind => NumberNode(text.trim().to_owned())
                VarKind => VarNode(text.trim().to_owned())
                _ => return Some("value is not editable")
              }
              self.data = JsonTree(
                Some(json_replace_at(root, path, replacement)),
              )
              None
            }
          }
        }
        None => Some("node not found")
      }
    (XmlElementRow(path), TagCell, XmlTree(Some(doc))) =>
      if !is_valid_xml_name(text) {
        Some("invalid tag name")
      } else {
        match xml_node_at(doc.root, path) {
          Some(ElementNode(_, attrs, children)) => {
            self.data = XmlTree(
              Some(
                xml_replace_at(doc, path, ElementNode(text, attrs, children)),
              ),
            )
            None
          }
          _ => Some("node not found")
        }
      }
    (XmlAttrRow(elem_path, attr_index), AttrNameCell, XmlTree(Some(doc))) =>
      if !is_valid_xml_name(text) {
        Some("invalid attribute name")
      } else {
        match xml_node_at(doc.root, elem_path) {
          Some(ElementNode(_, attrs, _)) =>
            if attr_index < 0 || attr_index >= attrs.length() {
              Some("attribute not found")
            } else if xml_has_attr(attrs, text, ignore_index=attr_index) {
              Some("duplicate attribute")
            } else {
              self.data = XmlTree(
                Some(xml_set_attr_name(doc, elem_path, attr_index, text)),
              )
              None
            }
          _ => Some("element not found")
        }
      }
    (XmlAttrRow(elem_path, attr_index), AttrValueCell, XmlTree(Some(doc))) => {
      self.data = XmlTree(
        Some(xml_set_attr_value(doc, elem_path, attr_index, text)),
      )
      None
    }
    (XmlTextRow(path), TextCell, XmlTree(Some(doc))) => {
      self.data = XmlTree(Some(xml_replace_at(doc, path, TextNode(text))))
      None
    }
    _ => Some("cell is not editable")
  }
}

///|
/// 提交当前内联编辑：合法则写入树并清掉草稿，返回是否成功。
/// 调用方在成功后负责同步正文。
pub fn BodyTreeState::commit_edit(self : BodyTreeState) -> Bool {
  match self.editing {
    None => true
    Some(edit) => {
      let text = edit.buffer.text()
      match self.apply_cell_text(edit.target, edit.cell, text) {
        Some(error) => {
          self.message = Some(error)
          self.message_error = true
          false
        }
        None => {
          self.editing = None
          self.message = None
          self.message_error = false
          self.selected = edit.target
          self.cell = edit.cell
          true
        }
      }
    }
  }
}

///|
pub fn BodyTreeState::toggle_bool_selected(self : BodyTreeState) -> Bool {
  match (self.selected, self.data) {
    (JsonNodeRow(path), JsonTree(Some(root))) =>
      match json_node_at(root, path) {
        Some(BoolNode(value)) => {
          self.data = JsonTree(
            Some(json_replace_at(root, path, BoolNode(!value))),
          )
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
pub fn BodyTreeState::open_kind_menu(self : BodyTreeState) -> Unit {
  if self.on_json_kind_cell() {
    let options = json_kind_options()
    let current = match self.selected_json_kind() {
      Some(kind) => kind.label()
      None => "string"
    }
    for i, option in options {
      if option == current {
        self.kind_menu_index = i
        break
      }
    }
    self.kind_menu_open = true
    self.editing = None
    self.message = None
  }
}

///|
pub fn BodyTreeState::close_kind_menu(self : BodyTreeState) -> Unit {
  self.kind_menu_open = false
}

///|
pub fn BodyTreeState::move_kind_menu(
  self : BodyTreeState,
  delta : Int32,
) -> Unit {
  let n = json_kind_options().length()
  self.kind_menu_index = ((self.kind_menu_index + delta) % n + n) % n
}

///|
pub fn BodyTreeState::apply_kind_index(
  self : BodyTreeState,
  index : Int32,
) -> Bool {
  let options = json_kind_options()
  let kind = if index >= 0 && index < options.length() {
    JsonKind::from_label(options[index])
  } else {
    StringKind
  }
  self.kind_menu_open = false
  match (self.selected, self.data) {
    (JsonNodeRow(path), JsonTree(Some(root))) =>
      match json_node_at(root, path) {
        Some(node) => {
          let converted = json_convert_node(node, kind)
          self.data = JsonTree(Some(json_replace_at(root, path, converted)))
          self.cell = KindCell
          self.editing = None
          self.message = None
          true
        }
        None => false
      }
    _ => false
  }
}

///|
fn json_add_member_here(self : BodyTreeState, path : String) -> Bool {
  match self.data {
    JsonTree(Some(root)) =>
      match json_node_at(root, path) {
        Some(ObjectNode(entries)) => {
          let key = json_unique_key(ObjectNode(entries), "new_key")
          let new_root = json_add_child_at(
            root,
            path,
            Some(key),
            StringNode(""),
          )
          self.data = JsonTree(Some(new_root))
          let child_path = tree_child_path(path, entries.length())
          self.selected = JsonNodeRow(child_path)
          self.cell = KeyCell
          self.editing = None
          self.message = None
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
fn json_add_item_here(self : BodyTreeState, path : String) -> Bool {
  match self.data {
    JsonTree(Some(root)) =>
      match json_node_at(root, path) {
        Some(ArrayNode(items)) => {
          let new_root = json_add_child_at(root, path, None, StringNode(""))
          self.data = JsonTree(Some(new_root))
          let child_path = tree_child_path(path, items.length())
          self.selected = JsonNodeRow(child_path)
          self.cell = ValueCell
          self.editing = None
          self.message = None
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
fn xml_add_child_here(self : BodyTreeState, elem_path : String) -> Bool {
  match self.data {
    XmlTree(Some(doc)) =>
      match xml_node_at(doc.root, elem_path) {
        Some(ElementNode(_, _, children)) => {
          let new_doc = xml_add_child_at(
            doc,
            elem_path,
            ElementNode("new_element", [], []),
          )
          self.data = XmlTree(Some(new_doc))
          self.selected = XmlElementRow(
            tree_child_path(elem_path, children.length()),
          )
          self.cell = TagCell
          self.editing = None
          self.message = None
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
fn xml_add_attr_here(self : BodyTreeState, elem_path : String) -> Bool {
  match self.data {
    XmlTree(Some(doc)) =>
      match xml_node_at(doc.root, elem_path) {
        Some(ElementNode(_, attrs, _)) => {
          let new_doc = xml_add_attr_at(doc, elem_path, "name", "")
          self.data = XmlTree(Some(new_doc))
          self.selected = XmlAttrRow(elem_path, attrs.length())
          self.cell = AttrNameCell
          self.editing = None
          self.message = None
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
/// 执行当前动作行 / 空态创建根；返回是否改动了树。
pub fn BodyTreeState::activate_selected(self : BodyTreeState) -> Bool {
  match self.selected {
    EmptyRootRow =>
      match self.format {
        JsonFormat => {
          self.data = JsonTree(Some(ObjectNode([])))
          self.selected = JsonNodeRow("$")
          self.cell = KindCell
          self.editing = None
          self.message = None
          true
        }
        XmlFormat => {
          self.data = XmlTree(
            Some({ prolog: None, dtd: None, root: ElementNode("root", [], []), }),
          )
          self.selected = XmlElementRow("$")
          self.cell = TagCell
          self.editing = None
          self.message = None
          true
        }
      }
    JsonAddMemberRow(path) => json_add_member_here(self, path)
    JsonAddItemRow(path) => json_add_item_here(self, path)
    XmlAddChildRow(path) => xml_add_child_here(self, path)
    XmlAddAttrRow(path) => xml_add_attr_here(self, path)
    _ => false
  }
}

///|
/// `a` 快捷新增：容器/元素上加子节点；标量上给父容器加兄弟。
pub fn BodyTreeState::add_shortcut(self : BodyTreeState) -> Bool {
  match self.selected {
    EmptyRootRow
    | JsonAddMemberRow(_)
    | JsonAddItemRow(_)
    | XmlAddChildRow(_)
    | XmlAddAttrRow(_) => self.activate_selected()
    JsonNodeRow(path) =>
      match self.data {
        JsonTree(Some(root)) =>
          match json_node_at(root, path) {
            Some(ObjectNode(_)) => json_add_member_here(self, path)
            Some(ArrayNode(_)) => json_add_item_here(self, path)
            _ =>
              match tree_parent_path(path) {
                Some(parent) =>
                  match json_node_at(root, parent) {
                    Some(ObjectNode(_)) => json_add_member_here(self, parent)
                    Some(ArrayNode(_)) => json_add_item_here(self, parent)
                    _ => false
                  }
                None => false
              }
          }
        _ => false
      }
    XmlElementRow(path) =>
      if xml_add_child_here(self, path) {
        true
      } else {
        false
      }
    XmlAttrRow(elem_path, _) => xml_add_child_here(self, elem_path)
    XmlTextRow(path) | XmlReadOnlyRow(path) =>
      match tree_parent_path(path) {
        Some(parent) => xml_add_child_here(self, parent)
        None => false
      }
  }
}

///|
/// `Ctrl+D` 删除当前节点 / 属性 / 文本行；根节点与动作行不可删。
pub fn BodyTreeState::delete_selected(self : BodyTreeState) -> Bool {
  match self.selected {
    JsonNodeRow(path) =>
      if path == "$" || path == "" {
        self.message = Some("root node cannot be deleted")
        self.message_error = true
        false
      } else {
        match self.data {
          JsonTree(Some(root)) => {
            let new_root = json_delete_at(root, path)
            self.data = JsonTree(Some(new_root))
            let parent = tree_parent_path(path).unwrap_or("$")
            self.selected = JsonNodeRow(parent)
            self.cell = self.default_cell_for(self.selected)
            self.editing = None
            self.message = None
            self.message_error = false
            true
          }
          _ => false
        }
      }
    XmlElementRow(path) =>
      if path == "$" || path == "" {
        self.message = Some("root element cannot be deleted")
        self.message_error = true
        false
      } else {
        match self.data {
          XmlTree(Some(doc)) => {
            let new_doc = xml_delete_at(doc, path)
            self.data = XmlTree(Some(new_doc))
            let parent = tree_parent_path(path).unwrap_or("$")
            self.selected = XmlElementRow(parent)
            self.cell = TagCell
            self.editing = None
            self.message = None
            self.message_error = false
            true
          }
          _ => false
        }
      }
    XmlAttrRow(elem_path, attr_index) =>
      match self.data {
        XmlTree(Some(doc)) => {
          let new_doc = xml_delete_attr_at(doc, elem_path, attr_index)
          self.data = XmlTree(Some(new_doc))
          self.selected = XmlElementRow(elem_path)
          self.cell = TagCell
          self.editing = None
          self.message = None
          self.message_error = false
          true
        }
        _ => false
      }
    XmlTextRow(path) | XmlReadOnlyRow(path) =>
      match self.data {
        XmlTree(Some(doc)) => {
          let new_doc = xml_delete_at(doc, path)
          self.data = XmlTree(Some(new_doc))
          let parent = tree_parent_path(path).unwrap_or("$")
          self.selected = XmlElementRow(parent)
          self.cell = TagCell
          self.editing = None
          self.message = None
          self.message_error = false
          true
        }
        _ => false
      }
    _ => {
      self.message = Some("nothing to delete")
      self.message_error = false
      false
    }
  }
}

///|
/// 把树序列化成正文文本；空态返回空串。
pub fn serialize_body_tree(data : BodyTreeData) -> String {
  match data {
    JsonTree(root) =>
      match root {
        Some(node) => serialize_json_tree(node)
        None => ""
      }
    XmlTree(doc) =>
      match doc {
        Some(value) => serialize_xml_tree(value)
        None => ""
      }
  }
}

///|
/// 初始化空态树状态（空正文 / 选择 json/xml 时用）。
pub fn BodyTreeState::empty(format : BodyTreeFormat) -> BodyTreeState {
  let data = match format {
    JsonFormat => JsonTree(None)
    XmlFormat => XmlTree(None)
  }
  {
    format,
    data,
    selected: EmptyRootRow,
    cell: ValueCell,
    folds: [],
    editing: None,
    kind_menu_open: false,
    kind_menu_index: 0,
    message: None,
    message_error: false,
  }
}

///|
/// 从合法根节点建树状态。
pub fn BodyTreeState::from_data(
  format : BodyTreeFormat,
  data : BodyTreeData,
) -> BodyTreeState {
  let selected = match format {
    JsonFormat => JsonNodeRow("$")
    XmlFormat => XmlElementRow("$")
  }
  let state = {
    format,
    data,
    selected,
    cell: ValueCell,
    folds: [],
    editing: None,
    kind_menu_open: false,
    kind_menu_index: 0,
    message: None,
    message_error: false,
  }
  state.cell = state.default_cell_for(selected)
  state
}

///|
/// 从正文创建树状态：空文本建空态，非法文本返回 `Err`。
pub fn BodyTreeState::from_text(
  format : BodyTreeFormat,
  text : String,
) -> Result[BodyTreeState, String] {
  if text.trim().is_empty() {
    return Ok(BodyTreeState::empty(format))
  }
  if text.length() > 262144 {
    return Err("body too large for tree editor")
  }
  match format {
    JsonFormat =>
      match parse_json_tree(text) {
        Ok(root) => Ok(BodyTreeState::from_data(format, JsonTree(Some(root))))
        Err(message) => Err(message)
      }
    XmlFormat =>
      match parse_xml_tree(text) {
        Ok(doc) => Ok(BodyTreeState::from_data(format, XmlTree(Some(doc))))
        Err(message) => Err(message)
      }
  }
}
