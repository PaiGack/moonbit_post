///|
/// 工作区权威树的节点与 v2 JSON 编解码。
///
/// 文件夹节点：`{ "kind": "folder", "id": "dir-…", "name": "…", "children": [...] }`；
/// 请求节点：`{ "kind": "request", "request_id": "req-…" }`。节点都可带未知字段
/// 进 `extra` 原样写回。

///|
pub struct WorkspaceNode {
  /// 文件夹为 `dir-…`；请求节点与 `request_id` 相同
  id : String
  /// 文件夹名字（请求节点为空串，名字以请求文件为准）
  name : String
  /// `Some` 表示请求叶子
  request_id : String?
  /// 文件夹子节点；请求节点为空数组
  children : Array[WorkspaceNode]
  extra : Map[String, Json]
}

///|
pub fn WorkspaceNode::folder(
  id : String,
  name : String,
  children : Array[WorkspaceNode],
) -> WorkspaceNode {
  { id, name, request_id: None, children, extra: Map([]), }
}

///|
pub fn WorkspaceNode::request(request_id : String) -> WorkspaceNode {
  {
    id: request_id,
    name: "",
    request_id: Some(request_id),
    children: [],
    extra: Map([]),
  }
}

///|
pub fn WorkspaceNode::is_folder(self : WorkspaceNode) -> Bool {
  self.request_id is None
}

///|
pub fn WorkspaceNode::is_request(self : WorkspaceNode) -> Bool {
  self.request_id is Some(_)
}

///|
/// 节点 id：文件夹是 `dir-` id，请求是请求 id。
pub fn WorkspaceNode::node_id(self : WorkspaceNode) -> String {
  match self.request_id {
    Some(id) => id
    None => self.id
  }
}

///|
pub fn WorkspaceNode::with_extra(
  self : WorkspaceNode,
  key : String,
  value : Json,
) -> WorkspaceNode {
  let extra : Map[String, Json] = Map([])
  for k, v in self.extra {
    extra.set(k, v)
  }
  extra.set(key, value)
  { ..self, extra, }
}

///|
pub fn WorkspaceNode::to_json(self : WorkspaceNode) -> Json {
  let m : Map[String, Json] = Map([])
  match self.request_id {
    Some(id) => {
      m.set("kind", Json::string("request"))
      m.set("request_id", Json::string(id))
    }
    None => {
      m.set("kind", Json::string("folder"))
      m.set("id", Json::string(self.id))
      m.set("name", Json::string(self.name))
      m.set("children", Json::array(self.children.map(fn(n) { n.to_json() })))
    }
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
fn decode_node(
  json : Json,
  depth : Int32,
  counter : Array[Int32],
  seen : Map[String, Unit],
  path : String,
) -> WorkspaceNode raise WorkspaceError {
  if depth > max_tree_depth {
    raise TooDeep(
      path~,
      message="workspace tree depth exceeds " + max_tree_depth.to_string(),
    )
  }
  counter[0] = counter[0] + 1
  if counter[0] > max_tree_nodes {
    raise LimitExceeded(
      path~,
      message="workspace tree node count exceeds " + max_tree_nodes.to_string(),
    )
  }
  let m = strict_object(json, path)
  let kind = match strict_text_field(m, "kind", path) {
    Some(kind) => kind
    None => raise InvalidJson(path~, message="node is missing `kind`")
  }
  match kind {
    "folder" => {
      let id = match strict_text_field(m, "id", path) {
        Some(id) => id
        None => raise InvalidJson(path~, message="folder node is missing `id`")
      }
      if !is_dir_id(id) {
        raise InvalidId(id~)
      }
      if seen.contains(id) {
        raise InvalidJson(path~, message="duplicate node id: " + id)
      }
      seen.set(id, ())
      let name = match strict_text_field(m, "name", path) {
        Some(name) => name
        None =>
          raise InvalidJson(path~, message="folder node is missing `name`")
      }
      check_name_limit(name, path, "folder name")
      let children : Array[WorkspaceNode] = []
      match strict_array_field(m, "children", path) {
        Some(items) =>
          for child in items {
            children.push(decode_node(child, depth + 1, counter, seen, path))
          }
        None => ()
      }
      {
        id,
        name,
        request_id: None,
        children,
        extra: unknown_of(m, ["kind", "id", "name", "children"]),
      }
    }
    "request" => {
      let request_id = match strict_text_field(m, "request_id", path) {
        Some(id) => id
        None =>
          raise InvalidJson(
            path~,
            message="request node is missing `request_id`",
          )
      }
      if !is_valid_id(request_id) || request_id.has_prefix("dir-") {
        raise InvalidId(id=request_id)
      }
      if seen.contains(request_id) {
        raise InvalidJson(path~, message="duplicate node id: " + request_id)
      }
      seen.set(request_id, ())
      {
        id: request_id,
        name: "",
        request_id: Some(request_id),
        children: [],
        extra: unknown_of(m, ["kind", "request_id"]),
      }
    }
    other => raise InvalidJson(path~, message="unknown node `kind`: " + other)
  }
}

///|
fn decode_tree(
  items : Array[Json],
  path : String,
) -> Array[WorkspaceNode] raise WorkspaceError {
  let counter = [0]
  let seen : Map[String, Unit] = Map([])
  let out : Array[WorkspaceNode] = []
  for item in items {
    out.push(decode_node(item, 1, counter, seen, path))
  }
  out
}

///|
/// 校验一棵树的深度 / 节点数 / id 唯一性（构造与写盘前调用）。
pub fn validate_tree(
  nodes : Array[WorkspaceNode],
  path : String,
) -> Unit raise WorkspaceError {
  fn walk(
    items : Array[WorkspaceNode],
    depth : Int32,
    counter : Array[Int32],
    seen : Map[String, Unit],
  ) -> Unit raise WorkspaceError {
    if depth > max_tree_depth {
      raise TooDeep(
        path~,
        message="workspace tree depth exceeds " + max_tree_depth.to_string(),
      )
    }
    for node in items {
      counter[0] = counter[0] + 1
      if counter[0] > max_tree_nodes {
        raise LimitExceeded(
          path~,
          message="workspace tree node count exceeds " +
            max_tree_nodes.to_string(),
        )
      }
      let id = node.node_id()
      if !is_valid_id(id) ||
        (node.is_folder() && !is_dir_id(id)) ||
        (node.is_request() && id.has_prefix("dir-")) {
        raise InvalidId(id~)
      }
      if seen.contains(id) {
        raise InvalidJson(path~, message="duplicate node id: " + id)
      }
      seen.set(id, ())
      if node.is_folder() {
        check_name_limit(node.name, path, "folder name")
        walk(node.children, depth + 1, counter, seen)
      }
    }
  }
  walk(nodes, 1, [0], Map([]))
}

///|
/// 收集子树里的所有节点 id（含自身），用于删除 / 移动环检测。
pub fn collect_subtree_ids(node : WorkspaceNode, out : Array[String]) -> Unit {
  out.push(node.node_id())
  if node.is_folder() {
    for child in node.children {
      collect_subtree_ids(child, out)
    }
  }
}
