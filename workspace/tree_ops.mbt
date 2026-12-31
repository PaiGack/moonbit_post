///|
/// 工作区树的显式操作：新建文件夹、重命名、移动（含环检测）、删除（含
/// 源绑定 tombstone）与新增请求节点。

///|
fn find_node_in(nodes : Array[WorkspaceNode], id : String) -> WorkspaceNode? {
  for node in nodes {
    if node.node_id() == id {
      return Some(node)
    }
    if node.is_folder() {
      match find_node_in(node.children, id) {
        Some(found) => return Some(found)
        None => ()
      }
    }
  }
  None
}

///|
/// 按节点 id 找节点（文件夹用 `dir-` id，请求用请求 id）。
pub fn Workspace::find_node(self : Workspace, id : String) -> WorkspaceNode? {
  find_node_in(self.tree, id)
}

///|
fn contains_node_id(nodes : Array[WorkspaceNode], id : String) -> Bool {
  for node in nodes {
    if node.node_id() == id ||
      (node.is_folder() && contains_node_id(node.children, id)) {
      return true
    }
  }
  false
}

///|
fn insert_child_under(
  nodes : Array[WorkspaceNode],
  parent_id : String,
  child : WorkspaceNode,
) -> Array[WorkspaceNode]? {
  let out : Array[WorkspaceNode] = []
  let mut found = false
  for node in nodes {
    if node.is_folder() && node.id == parent_id {
      let children = node.children.copy()
      children.push(child)
      out.push({ ..node, children, })
      found = true
    } else if node.is_folder() {
      match insert_child_under(node.children, parent_id, child) {
        Some(children) => {
          out.push({ ..node, children, })
          found = true
        }
        None => out.push(node)
      }
    } else {
      out.push(node)
    }
  }
  if found {
    Some(out)
  } else {
    None
  }
}

///|
fn detach_node_in(
  nodes : Array[WorkspaceNode],
  id : String,
) -> (Array[WorkspaceNode], WorkspaceNode?) {
  let out : Array[WorkspaceNode] = []
  let removed : Array[WorkspaceNode?] = [None]
  for node in nodes {
    if node.node_id() == id {
      removed[0] = Some(node)
    } else if node.is_folder() {
      let (children, taken) = detach_node_in(node.children, id)
      if taken is Some(_) {
        removed[0] = taken
      }
      out.push({ ..node, children, })
    } else {
      out.push(node)
    }
  }
  (out, removed[0])
}

///|
fn collect_request_ids(node : WorkspaceNode, out : Array[String]) -> Unit {
  match node.request_id {
    Some(id) => out.push(id)
    None =>
      for child in node.children {
        collect_request_ids(child, out)
      }
  }
}

///|
fn tombstone_source_bindings(
  source : SourceRef,
  removed_ids : Map[String, Unit],
) -> SourceRef {
  let bindings : Array[SourceBinding] = []
  let tomb : Map[String, Unit] = Map([])
  for key in source.removed {
    tomb.set(key, ())
  }
  for binding in source.bindings {
    if removed_ids.contains(binding.node_id) {
      tomb.set(binding.key, ())
    } else {
      bindings.push(binding)
    }
  }
  let removed : Array[String] = []
  for key in source.removed {
    removed.push(key)
  }
  for binding in source.bindings {
    if removed_ids.contains(binding.node_id) && !removed.contains(binding.key) {
      removed.push(binding.key)
    }
  }
  { ..source, bindings, removed, }
}

///|
/// 删除节点（文件夹会连同整个子树）；返回更新后的工作区与被删的请求 id 列表
/// （调用方应在保存 workspace 之后再删除这些请求文件）。源绑定被摘掉并记入
/// tombstone，重导不会复活被删项。
pub fn Workspace::remove_node(
  self : Workspace,
  id : String,
) -> (Workspace, Array[String]) {
  let (tree, taken) = detach_node_in(self.tree, id)
  match taken {
    None => (self, [])
    Some(node) => {
      let request_ids : Array[String] = []
      collect_request_ids(node, request_ids)
      let removed_ids : Map[String, Unit] = Map([])
      let all_ids : Array[String] = []
      collect_subtree_ids(node, all_ids)
      for node_id in all_ids {
        removed_ids.set(node_id, ())
      }
      let sources = self.sources.map(fn(s) {
        tombstone_source_bindings(s, removed_ids)
      })
      ({ ..self, tree, sources, }, request_ids)
    }
  }
}

///|
/// 兼容旧入口：摘掉一条请求（文件夹保留，除非它是空文件夹自身被删）。
pub fn Workspace::without_request_id(
  self : Workspace,
  id : String,
) -> Workspace {
  self.remove_node(id).0
}

///|
/// 在 `parent_id` 文件夹下追加一个请求节点（`None` = 顶层）。请求 id 必须
/// 已存在请求文件、且不与现有节点重复。
pub fn Workspace::insert_request(
  self : Workspace,
  request_id : String,
  parent_id : String?,
) -> Workspace raise WorkspaceError {
  if !is_valid_id(request_id) || request_id.has_prefix("dir-") {
    raise InvalidId(id=request_id)
  }
  if contains_node_id(self.tree, request_id) {
    raise InvalidTree(
      path="workspace.json",
      message="duplicate node id: " + request_id,
    )
  }
  let node = WorkspaceNode::request(request_id)
  let tree = match parent_id {
    None => {
      let next = self.tree.copy()
      next.push(node)
      next
    }
    Some(parent_id) =>
      match insert_child_under(self.tree, parent_id, node) {
        Some(tree) => tree
        None =>
          raise InvalidTree(
            path="workspace.json",
            message="folder not found: " + parent_id,
          )
      }
  }
  validate_tree(tree, "workspace.json")
  { ..self, tree, }
}

///|
/// 新建空文件夹（`parent_id == None` 为顶层），返回追加后的工作区。
pub fn Workspace::create_folder(
  self : Workspace,
  parent_id : String?,
  name : String,
) -> Workspace raise WorkspaceError {
  check_name_limit(name, "workspace.json", "folder name")
  let mut id = new_dir_id()
  while contains_node_id(self.tree, id) {
    id = new_dir_id()
  }
  let node = WorkspaceNode::folder(id, name, [])
  let tree = match parent_id {
    None => {
      let next = self.tree.copy()
      next.push(node)
      next
    }
    Some(parent_id) =>
      match insert_child_under(self.tree, parent_id, node) {
        Some(tree) => tree
        None =>
          raise InvalidTree(
            path="workspace.json",
            message="folder not found: " + parent_id,
          )
      }
  }
  validate_tree(tree, "workspace.json")
  { ..self, tree, }
}

///|
fn rename_folder_in(
  nodes : Array[WorkspaceNode],
  id : String,
  name : String,
  found : Array[Bool],
) -> Array[WorkspaceNode] {
  let out : Array[WorkspaceNode] = []
  for node in nodes {
    if node.is_folder() && node.id == id {
      found[0] = true
      out.push({ ..node, name, })
    } else if node.is_folder() {
      out.push({
        ..node,
        children: rename_folder_in(node.children, id, name, found),
      })
    } else {
      out.push(node)
    }
  }
  out
}

///|
/// 重命名文件夹（名字为不透明字符串）。
pub fn Workspace::rename_folder(
  self : Workspace,
  id : String,
  name : String,
) -> Workspace raise WorkspaceError {
  check_name_limit(name, "workspace.json", "folder name")
  let found = [false]
  let tree = rename_folder_in(self.tree, id, name, found)
  if !found[0] {
    raise InvalidTree(path="workspace.json", message="folder not found: " + id)
  }
  { ..self, tree, }
}

///|
/// 移动节点（文件夹或请求）到 `new_parent_id`（`None` = 顶层），追加到目标
/// 文件夹末尾。文件夹不能移入自身或后代。
pub fn Workspace::move_node(
  self : Workspace,
  id : String,
  new_parent_id : String?,
) -> Workspace raise WorkspaceError {
  let (without, taken) = detach_node_in(self.tree, id)
  let node = match taken {
    Some(node) => node
    None =>
      raise InvalidTree(path="workspace.json", message="node not found: " + id)
  }
  let tree = match new_parent_id {
    None => {
      let next = without.copy()
      next.push(node)
      next
    }
    Some(parent_id) => {
      if parent_id == id ||
        (node.is_folder() && contains_node_id(node.children, parent_id)) {
        raise InvalidTree(
          path="workspace.json",
          message="cannot move folder into itself or its descendant",
        )
      }
      match insert_child_under(without, parent_id, node) {
        Some(tree) => tree
        None =>
          raise InvalidTree(
            path="workspace.json",
            message="folder not found: " + parent_id,
          )
      }
    }
  }
  validate_tree(tree, "workspace.json")
  { ..self, tree, }
}
