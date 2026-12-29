///|
/// `EditorState` 与 JSON/XML 树编辑器的衔接：初始化、模式切换、同步正文、
/// 以及按键调用的高层操作。

///|
pub fn EditorState::tree_format_for_mode(self : EditorState) -> BodyTreeFormat? {
  match self.body_mode {
    Json => Some(JsonFormat)
    Xml => Some(XmlFormat)
    _ => None
  }
}

///|
/// 按当前 body_mode 初始化树：合法正文建树，空正文建空态，非法正文设置错误并回退文本。
pub fn EditorState::init_body_tree_for_mode(self : EditorState) -> Unit {
  match self.tree_format_for_mode() {
    None => {
      self.body_tree = None
      self.body_tree_error = None
    }
    Some(format) =>
      match BodyTreeState::from_text(format, self.body.text()) {
        Ok(state) => {
          self.body_tree = Some(state)
          self.body_tree_error = None
        }
        Err(message) => {
          self.body_tree = None
          self.body_tree_error = Some(message)
        }
      }
  }
}

///|
/// 把树序列化后的规范文本写回 `body` 文本缓冲。
pub fn EditorState::sync_body_from_tree(self : EditorState) -> Unit {
  match self.body_tree {
    Some(tree) => self.body.set_text(serialize_body_tree(tree.data))
    None => ()
  }
}

///|
/// 切换 body 模式（下拉 / `←→` / cycle 共用）：
/// 旧的树先同步正文，再按新模式重建或清理。
pub fn EditorState::switch_body_mode(
  self : EditorState,
  new_mode : BodyMode,
) -> Unit {
  if self.body_mode == new_mode {
    return
  }
  if self.body_tree is Some(_) {
    self.sync_body_from_tree()
  }
  self.body_mode = new_mode
  self.body_tree = None
  self.body_tree_error = None
  self.body_raw_language = match new_mode {
    Json | Xml => None
    _ => self.body_raw_language
  }
  match new_mode {
    Json | Xml => self.init_body_tree_for_mode()
    _ => ()
  }
}

///|
/// 按当前模式返回进入 body 内容区的焦点字段：
/// json/xml 树可用用 `BodyTree`，非法回退或 raw 用 `Body`。
pub fn EditorState::body_content_field(self : EditorState) -> EditField {
  match self.body_mode {
    Json | Xml =>
      match self.body_tree {
        Some(_) => EditField::BodyTree
        None => EditField::Body
      }
    File => EditField::BodyFile
    UrlEncoded | FormData => EditField::FormKey
    GraphQL => EditField::GraphQLQuery
    Raw | None => EditField::Body
  }
}

///|
pub fn EditorState::tree_editing_active(self : EditorState) -> Bool {
  match self.body_tree {
    Some(tree) => tree.editing_active()
    None => false
  }
}

///|
pub fn EditorState::tree_editing_buffer(self : EditorState) -> TextBuffer? {
  match self.body_tree {
    Some(tree) => tree.editing_buffer()
    None => None
  }
}

///|
pub fn EditorState::tree_move_row(self : EditorState, delta : Int32) -> Unit {
  match self.body_tree {
    Some(tree) => tree.move_row(delta)
    None => ()
  }
}

///|
pub fn EditorState::tree_cycle_cell(self : EditorState, delta : Int32) -> Unit {
  match self.body_tree {
    Some(tree) => tree.cycle_cell(delta)
    None => ()
  }
}

///|
pub fn EditorState::tree_toggle_fold(self : EditorState) -> Unit {
  match self.body_tree {
    Some(tree) => tree.toggle_fold_selected()
    None => ()
  }
}

///|
pub fn EditorState::tree_set_selected(
  self : EditorState,
  target : TreeRowTarget,
) -> Unit {
  match self.body_tree {
    Some(tree) => tree.set_selected(target)
    None => ()
  }
}

///|
/// Enter / Space 的树内激活：
/// - 动作行 / 空态：创建节点并同步正文；
/// - JSON kind 格：打开类型菜单；
/// - JSON boolean 值格：切换 true/false；
/// - 文本格：进入内联编辑。
pub fn EditorState::tree_activate(self : EditorState) -> Bool {
  match self.body_tree {
    None => false
    Some(tree) => {
      if tree.kind_menu_open {
        ignore(tree.apply_kind_index(tree.kind_menu_index))
        self.sync_body_from_tree()
        return false
      }
      if tree.on_json_bool_value() {
        let changed = tree.toggle_bool_selected()
        if changed {
          self.sync_body_from_tree()
        }
        return changed
      }
      if tree.activate_selected() {
        self.sync_body_from_tree()
        return true
      }
      if tree.on_json_kind_cell() {
        tree.open_kind_menu()
        return false
      }
      ignore(tree.begin_edit())
      false
    }
  }
}

///|
/// 提交当前内联编辑并同步正文；校验失败留在编辑态并返回 `false`。
pub fn EditorState::tree_commit_edit(self : EditorState) -> Bool {
  match self.body_tree {
    None => true
    Some(tree) =>
      if tree.commit_edit() {
        self.sync_body_from_tree()
        true
      } else {
        false
      }
  }
}

///|
pub fn EditorState::tree_cancel_edit(self : EditorState) -> Unit {
  match self.body_tree {
    Some(tree) => tree.cancel_edit()
    None => ()
  }
}

///|
/// `Ctrl+D` 删除当前树节点 / 属性。
pub fn EditorState::tree_delete(self : EditorState) -> Bool {
  match self.body_tree {
    Some(tree) =>
      if tree.delete_selected() {
        self.sync_body_from_tree()
        true
      } else {
        false
      }
    None => false
  }
}

///|
/// `a` 快捷新增节点 / 属性。
pub fn EditorState::tree_add(self : EditorState) -> Bool {
  match self.body_tree {
    Some(tree) =>
      if tree.add_shortcut() {
        self.sync_body_from_tree()
        true
      } else {
        false
      }
    None => false
  }
}

///|
pub fn EditorState::tree_move_kind_menu(
  self : EditorState,
  delta : Int32,
) -> Unit {
  match self.body_tree {
    Some(tree) => tree.move_kind_menu(delta)
    None => ()
  }
}

///|
pub fn EditorState::tree_close_kind_menu(self : EditorState) -> Unit {
  match self.body_tree {
    Some(tree) => tree.close_kind_menu()
    None => ()
  }
}

///|
pub fn EditorState::tree_select_kind_index(
  self : EditorState,
  index : Int32,
) -> Bool {
  match self.body_tree {
    Some(tree) =>
      if tree.apply_kind_index(index) {
        self.sync_body_from_tree()
        true
      } else {
        false
      }
    None => false
  }
}

///|
/// 重新解析当前正文（文本回退修好后 `Ctrl+R` 回树 / 或强制重建树）。
pub fn EditorState::tree_reparse(self : EditorState) -> Bool {
  match self.tree_format_for_mode() {
    None => false
    Some(_) => {
      self.body_tree = None
      self.init_body_tree_for_mode()
      match self.body_tree {
        Some(_) => {
          self.active = EditField::BodyTree
          true
        }
        None => {
          self.active = EditField::Body
          false
        }
      }
    }
  }
}

///|
/// 保存 / 发送前的提交校验：内联编辑必须合法；失败返回 `false`。
pub fn EditorState::prepare_tree_commit(self : EditorState) -> Bool {
  match self.body_tree {
    Some(tree) => {
      if tree.kind_menu_open {
        tree.close_kind_menu()
      }
      if tree.editing_active() {
        self.tree_commit_edit()
      } else {
        true
      }
    }
    None => true
  }
}

///|
/// 当前树错误文案（用于保存被阻止时的状态行提示）。
pub fn EditorState::tree_error_message(self : EditorState) -> String? {
  match self.body_tree {
    Some(tree) =>
      match tree.message {
        Some(message) => Some(message)
        None => self.body_tree_error
      }
    None => self.body_tree_error
  }
}
