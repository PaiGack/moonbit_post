///|
/// `<ws>/.mpost/workspace.json` 的结构定版。
///
/// ```json
/// {
///   "version": 1,
///   "name": "my workspace",
///   "variables": [{ "key": "baseUrl", "value": "http://localhost:8080" }],
///   "sources": [
///     { "source": "api/postman_collection.json", "hash": "…", "imported_at": 1766…, "ids": ["…"] }
///   ],
///   "active_env": "dev"
/// }
/// ```
///
/// 未知字段进 `extra` 原样保留（对齐 `collection` 的路子）；字段顺序固定。

///|
/// 当前 `workspace.json` 的版本号。读到的 `version` 不等于它 → `UnsupportedVersion`。
pub let version_current : Int32 = 2

///|
/// 旧版（v1）工作区的版本号，仅供读取迁移。
pub let version_legacy : Int32 = 1

///|
/// 一个导入源的缓存引用：源路径、原文 hash、导入时间（毫秒时间戳）、
/// 来源项到工作区树节点的绑定，以及用户删除项的 tombstone 键。
pub struct SourceRef {
  source : String
  hash : String
  imported_at : Int64
  bindings : Array[SourceBinding]
  removed : Array[String]
  extra : Map[String, Json]
}

///|
pub fn SourceRef::new(
  source : String,
  hash : String,
  imported_at : Int64,
  bindings : Array[SourceBinding],
) -> SourceRef {
  { source, hash, imported_at, bindings, removed: [], extra: Map([]), }
}

///|
pub fn SourceRef::to_json(self : SourceRef) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("source", Json::string(self.source))
  m.set("hash", Json::string(self.hash))
  m.set("imported_at", Json::number(self.imported_at.to_double()))
  m.set(
    "bindings",
    Json::array(
      self.bindings.map(fn(b) {
        Json::object(
          Map([
            ("key", Json::string(b.key)),
            ("node_id", Json::string(b.node_id)),
          ]),
        )
      }),
    ),
  )
  if !self.removed.is_empty() {
    m.set("removed", Json::array(self.removed.map(Json::string)))
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
/// 宽容版解析（旧调用方 / 测试）：结构不对给空引用；工作区权威文件走严格
/// `decode_source_ref`。
pub fn SourceRef::from_json(json : Json) -> SourceRef {
  try decode_source_ref(json, "<source>", 0) catch {
    _ =>
      {
        source: "",
        hash: "",
        imported_at: 0L,
        bindings: [],
        removed: [],
        extra: Map([]),
      }
  } noraise {
    parsed => parsed
  }
}

///|
/// 整份 `workspace.json`。`name` 为空时算匿名工作区（新建的空工作区就是这种）。
pub struct Workspace {
  version : Int32
  name : String
  variables : Array[@collection.Variable]
  sources : Array[SourceRef]
  /// 激活的环境名（`env/<name>.json`）；`None` 表示没有激活环境
  active_env : String?
  /// 请求默认限制（`settings` 段，全字段可选）
  settings : WorkspaceSettings
  /// 工作区权威树（顺序即显示顺序）
  tree : Array[WorkspaceNode]
  extra : Map[String, Json]
  /// 与磁盘文件同步的临时状态（不序列化）：加载时文件 hash，保存后更新
  sync_state : Map[String, String]
}

///|
pub fn Workspace::new(name : String) -> Workspace {
  {
    version: version_current,
    name,
    variables: [],
    sources: [],
    active_env: None,
    settings: WorkspaceSettings::empty(),
    tree: [],
    extra: Map([]),
    sync_state: Map([]),
  }
}

///|
pub fn Workspace::to_json(self : Workspace) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("version", Json::number(self.version.to_double()))
  m.set("name", Json::string(self.name))
  m.set("variables", Json::array(self.variables.map(fn(v) { v.to_json() })))
  m.set("sources", Json::array(self.sources.map(fn(s) { s.to_json() })))
  m.set("tree", Json::array(self.tree.map(fn(n) { n.to_json() })))
  match self.active_env {
    Some(name) => m.set("active_env", Json::string(name))
    None => ()
  }
  let settings_json = self.settings.to_json()
  match settings_json {
    Object(sm) if !sm.is_empty() => m.set("settings", settings_json)
    _ => ()
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
/// JSON → `Workspace`（仅接受 v2；v1 由 `load_workspace` 走迁移）。
/// `version` 缺失或不是本层认识的版本会抛错 —— 版本是硬门槛。
pub fn Workspace::from_json(
  json : Json,
  path : String,
) -> Workspace raise WorkspaceError {
  let m = strict_object(json, path)
  if !has_number(m, "version") {
    raise InvalidJson(path~, message="missing `version`")
  }
  let version = int_or(m, "version", 0)
  if version != version_current {
    raise UnsupportedVersion(version~)
  }
  let name = match strict_text_field(m, "name", path) {
    Some(name) => name
    None => ""
  }
  check_name_limit(name, path, "workspace name")
  let variables : Array[@collection.Variable] = []
  match strict_array_field(m, "variables", path) {
    Some(items) =>
      for item in items {
        match @collection.variable_from_json(item) {
          Some(variable) => variables.push(variable)
          None => raise InvalidJson(path~, message="invalid variable entry")
        }
      }
    None => ()
  }
  let sources : Array[SourceRef] = []
  match strict_array_field(m, "sources", path) {
    Some(items) => {
      if items.length() > max_sources {
        raise LimitExceeded(
          path~,
          message="source count exceeds " + max_sources.to_string(),
        )
      }
      for i, item in items {
        sources.push(decode_source_ref(item, path, i))
      }
    }
    None => ()
  }
  let tree_json = match strict_array_field(m, "tree", path) {
    Some(items) => items
    None => raise InvalidJson(path~, message="missing `tree`")
  }
  let tree = decode_tree(tree_json, path)
  let active_env = match m.get("active_env") {
    None | Some(Null) => None
    Some(String(name)) if is_valid_env_name(name) => Some(name)
    Some(String(_)) => None
    Some(_) =>
      raise InvalidJson(path~, message="field `active_env` must be a string")
  }
  let settings = match m.get("settings") {
    Some(json) => WorkspaceSettings::from_json_strict(json, path)
    None => WorkspaceSettings::empty()
  }
  {
    version,
    name,
    variables,
    sources,
    active_env,
    settings,
    tree,
    extra: unknown_of(m, [
      "version", "name", "variables", "sources", "active_env", "settings", "tree",
    ]),
    sync_state: Map([]),
  }
}

///|
fn int64_or(m : Map[String, Json], key : String, default : Int64) -> Int64 {
  match m.get(key) {
    Some(Number(d, ..)) => d.to_int64()
    _ => default
  }
}

///|
/// 导入源条目到工作区树节点的绑定。
pub struct SourceBinding {
  key : String
  node_id : String
}

///|
pub fn SourceBinding::new(key : String, node_id : String) -> SourceBinding {
  { key, node_id, }
}

///|
fn decode_source_binding(
  json : Json,
  path : String,
) -> SourceBinding raise WorkspaceError {
  let m = strict_object(json, path)
  let key = match strict_text_field(m, "key", path) {
    Some(key) if key != "" => key
    Some(_) =>
      raise InvalidJson(path~, message="binding `key` must not be empty")
    None => raise InvalidJson(path~, message="binding is missing `key`")
  }
  check_source_key_limit(key, path)
  let node_id = match strict_text_field(m, "node_id", path) {
    Some(id) => id
    None => raise InvalidJson(path~, message="binding is missing `node_id`")
  }
  if !is_valid_id(node_id) {
    raise InvalidId(id=node_id)
  }
  { key, node_id, }
}

///|
fn decode_source_ref(
  json : Json,
  path : String,
  index : Int32,
) -> SourceRef raise WorkspaceError {
  let m = strict_object(json, path)
  let source = match strict_text_field(m, "source", path) {
    Some(source) if source != "" => source
    Some(_) => raise InvalidJson(path~, message="source is empty")
    None =>
      raise InvalidJson(path~, message="source #\{index} is missing `source`")
  }
  check_name_limit(source, path, "source path")
  let hash = match strict_text_field(m, "hash", path) {
    Some(hash) if hash != "" => hash
    Some(_) => raise InvalidJson(path~, message="source hash is empty")
    None =>
      raise InvalidJson(path~, message="source #\{index} is missing `hash`")
  }
  if !is_valid_id(hash) {
    raise InvalidJson(path~, message="source hash is not a valid id")
  }
  let imported_at = match strict_int64_field(m, "imported_at", path) {
    Some(n) => n
    None => 0L
  }
  let bindings : Array[SourceBinding] = []
  match strict_array_field(m, "bindings", path) {
    Some(items) => {
      let seen : Map[String, Unit] = Map([])
      for item in items {
        let binding = decode_source_binding(item, path)
        if seen.contains(binding.key) {
          raise InvalidJson(
            path~,
            message="duplicate source binding key: " + binding.key,
          )
        }
        seen.set(binding.key, ())
        bindings.push(binding)
      }
    }
    None => ()
  }
  let removed : Array[String] = []
  match strict_array_field(m, "removed", path) {
    Some(items) => {
      let seen : Map[String, Unit] = Map([])
      for item in items {
        match item {
          String(key) => {
            check_source_key_limit(key, path)
            if !seen.contains(key) {
              seen.set(key, ())
              removed.push(key)
            }
          }
          _ =>
            raise InvalidJson(
              path~,
              message="field `removed` must contain strings",
            )
        }
      }
    }
    None => ()
  }
  {
    source,
    hash,
    imported_at,
    bindings,
    removed,
    extra: unknown_of(m, [
      "source", "hash", "imported_at", "bindings", "removed",
    ]),
  }
}

///|
/// 从 v1 文件解析出来的旧 `SourceRef`（仅供迁移使用）。
pub struct SourceRefV1 {
  source : String
  hash : String
  imported_at : Int64
  ids : Array[String]
  tree : Array[SourceTreeNode]
  extra : Map[String, Json]
}

///|
/// 从 v1 文件解析出来的旧工作区（仅供迁移使用）。
pub struct WorkspaceV1 {
  name : String
  variables : Array[@collection.Variable]
  sources : Array[SourceRefV1]
  active_env : String?
  settings : WorkspaceSettings
  extra : Map[String, Json]
}

///|
fn decode_v1_workspace(
  json : Json,
  path : String,
) -> WorkspaceV1 raise WorkspaceError {
  let m = strict_object(json, path)
  let name = match strict_text_field(m, "name", path) {
    Some(name) => name
    None => ""
  }
  check_name_limit(name, path, "workspace name")
  let variables : Array[@collection.Variable] = []
  match strict_array_field(m, "variables", path) {
    Some(items) =>
      for item in items {
        match @collection.variable_from_json(item) {
          Some(variable) => variables.push(variable)
          None => raise InvalidJson(path~, message="invalid variable entry")
        }
      }
    None => ()
  }
  let sources : Array[SourceRefV1] = []
  match strict_array_field(m, "sources", path) {
    Some(items) => {
      if items.length() > max_sources {
        raise LimitExceeded(
          path~,
          message="source count exceeds " + max_sources.to_string(),
        )
      }
      for item in items {
        let sm = strict_object(item, path)
        let source = match strict_text_field(sm, "source", path) {
          Some(s) => s
          None => ""
        }
        check_name_limit(source, path, "source path")
        let hash = match strict_text_field(sm, "hash", path) {
          Some(s) => s
          None => ""
        }
        let imported_at = match strict_int64_field(sm, "imported_at", path) {
          Some(n) => n
          None => 0L
        }
        let ids : Array[String] = []
        match strict_array_field(sm, "ids", path) {
          Some(rows) =>
            for row in rows {
              match row {
                String(id) => ids.push(id)
                _ =>
                  raise InvalidJson(
                    path~,
                    message="field `ids` must contain strings",
                  )
              }
            }
          None => ()
        }
        let tree : Array[SourceTreeNode] = []
        match strict_array_field(sm, "tree", path) {
          Some(rows) =>
            for row in rows {
              match decode_v1_source_node(row, 1, [0], path) {
                Some(node) => tree.push(node)
                None =>
                  raise InvalidJson(
                    path~,
                    message="invalid v1 source tree node",
                  )
              }
            }
          None => ()
        }
        sources.push({
          source,
          hash,
          imported_at,
          ids,
          tree,
          extra: unknown_of(sm, ["source", "hash", "imported_at", "ids", "tree"]),
        })
      }
    }
    None => ()
  }
  let active_env = match m.get("active_env") {
    None | Some(Null) => None
    Some(String(name)) if is_valid_env_name(name) => Some(name)
    Some(String(_)) => None
    Some(_) =>
      raise InvalidJson(path~, message="field `active_env` must be a string")
  }
  let settings = match m.get("settings") {
    Some(json) => WorkspaceSettings::from_json_strict(json, path)
    None => WorkspaceSettings::empty()
  }
  {
    name,
    variables,
    sources,
    active_env,
    settings,
    extra: unknown_of(m, [
      "version", "name", "variables", "sources", "active_env", "settings",
    ]),
  }
}

///|
fn decode_v1_source_node(
  json : Json,
  depth : Int32,
  counter : Array[Int32],
  path : String,
) -> SourceTreeNode? raise WorkspaceError {
  if depth > max_tree_depth {
    raise TooDeep(
      path~,
      message="v1 source tree depth exceeds " + max_tree_depth.to_string(),
    )
  }
  counter[0] = counter[0] + 1
  if counter[0] > max_tree_nodes {
    raise LimitExceeded(
      path~,
      message="v1 source tree node count exceeds " + max_tree_nodes.to_string(),
    )
  }
  match json {
    Object(m) => {
      let name = match strict_text_field(m, "name", path) {
        Some(name) => name
        None => ""
      }
      check_name_limit(name, path, "folder name")
      let request_id = match strict_text_field(m, "request_id", path) {
        Some(id) => Some(id)
        None => None
      }
      let items : Array[SourceTreeNode] = []
      match strict_array_field(m, "items", path) {
        Some(rows) =>
          for row in rows {
            match decode_v1_source_node(row, depth + 1, counter, path) {
              Some(node) => items.push(node)
              None => ()
            }
          }
        None => ()
      }
      Some({ name, request_id, items, })
    }
    _ => None
  }
}

///|
/// 导入源目录树上的一个节点（v1 迁移与兼容读取保留）：文件夹（`request_id == None`，`items` 是子节点）
/// 或请求叶子（`request_id == Some(id)`）。空文件夹用 `items: []` 的文件夹表示。
pub struct SourceTreeNode {
  name : String
  request_id : String?
  items : Array[SourceTreeNode]
}

///|
pub fn SourceTreeNode::folder(
  name : String,
  items : Array[SourceTreeNode],
) -> SourceTreeNode {
  { name, request_id: None, items, }
}

///|
pub fn SourceTreeNode::request(name : String, id : String) -> SourceTreeNode {
  { name, request_id: Some(id), items: [], }
}

///|
pub fn SourceTreeNode::to_json(self : SourceTreeNode) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("name", Json::string(self.name))
  match self.request_id {
    Some(id) => m.set("request_id", Json::string(id))
    None => ()
  }
  if !self.items.is_empty() {
    m.set("items", Json::array(self.items.map(fn(n) { n.to_json() })))
  }
  Json::object(m)
}

///|
pub fn SourceTreeNode::from_json(json : Json) -> SourceTreeNode? {
  match json {
    Object(m) => {
      let items : Array[SourceTreeNode] = []
      for child in array_or(m, "items") {
        match SourceTreeNode::from_json(child) {
          Some(node) => items.push(node)
          None => ()
        }
      }
      Some({
        name: text_or(m, "name", ""),
        request_id: field_text(m, "request_id"),
        items,
      })
    }
    _ => None
  }
}
