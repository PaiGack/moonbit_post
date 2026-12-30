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
pub let version_current : Int32 = 1

///|
/// 一个导入源的缓存引用：源路径、原文 hash、导入时间（毫秒时间戳）、
/// 这个源过来的原生请求 id 列表，以及导入时的目录树（空文件夹也保留）。
pub struct SourceRef {
  source : String
  hash : String
  imported_at : Int64
  ids : Array[String]
  tree : Array[SourceTreeNode]
  extra : Map[String, Json]
}

///|
pub fn SourceRef::new(
  source : String,
  hash : String,
  imported_at : Int64,
  ids : Array[String],
) -> SourceRef {
  { source, hash, imported_at, ids, tree: [], extra: Map([]), }
}

///|
pub fn SourceRef::to_json(self : SourceRef) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("source", Json::string(self.source))
  m.set("hash", Json::string(self.hash))
  m.set("imported_at", Json::number(self.imported_at.to_double()))
  m.set("ids", Json::array(self.ids.map(Json::string)))
  if !self.tree.is_empty() {
    m.set("tree", Json::array(self.tree.map(fn(n) { n.to_json() })))
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
pub fn SourceRef::from_json(json : Json) -> SourceRef {
  match json {
    Object(m) => {
      let tree : Array[SourceTreeNode] = []
      for node in array_or(m, "tree") {
        match SourceTreeNode::from_json(node) {
          Some(parsed) => tree.push(parsed)
          None => ()
        }
      }
      {
        source: text_or(m, "source", ""),
        hash: text_or(m, "hash", ""),
        imported_at: int64_or(m, "imported_at", 0L),
        ids: strings_of(m, "ids"),
        tree,
        extra: unknown_of(m, ["source", "hash", "imported_at", "ids", "tree"]),
      }
    }
    _ =>
      {
        source: "",
        hash: "",
        imported_at: 0L,
        ids: [],
        tree: [],
        extra: Map([]),
      }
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
  extra : Map[String, Json]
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
    extra: Map([]),
  }
}

///|
pub fn Workspace::to_json(self : Workspace) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("version", Json::number(self.version.to_double()))
  m.set("name", Json::string(self.name))
  m.set("variables", Json::array(self.variables.map(fn(v) { v.to_json() })))
  m.set("sources", Json::array(self.sources.map(fn(s) { s.to_json() })))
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
/// JSON → `Workspace`。`version` 缺失或不是本层认识的版本会抛错 ——
/// 版本是硬门槛，不认识就别往下读，免得把别人的结构写坏。
pub fn Workspace::from_json(
  json : Json,
  path : String,
) -> Workspace raise WorkspaceError {
  let m = match json {
    Object(m) => m
    _ => raise InvalidJson(path~, message="root is not an object")
  }
  if !has_number(m, "version") {
    raise InvalidJson(path~, message="missing `version`")
  }
  let version = int_or(m, "version", 0)
  if version != version_current {
    raise UnsupportedVersion(version~)
  }
  let variables : Array[@collection.Variable] = array_or(m, "variables").map(fn(
    v,
  ) {
    match @collection.variable_from_json(v) {
      Some(variable) => variable
      None => @collection.Variable::new("", "")
    }
  })
  let sources : Array[SourceRef] = array_or(m, "sources").map(fn(s) {
    SourceRef::from_json(s)
  })
  let active_env = match field_text(m, "active_env") {
    Some(name) if is_valid_env_name(name) => Some(name)
    _ => None
  }
  let settings = match m.get("settings") {
    Some(json) => WorkspaceSettings::from_json(json)
    None => WorkspaceSettings::empty()
  }
  {
    version,
    name: text_or(m, "name", ""),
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
fn int64_or(m : Map[String, Json], key : String, default : Int64) -> Int64 {
  match m.get(key) {
    Some(Number(d, ..)) => d.to_int64()
    _ => default
  }
}

///|
/// 导入源目录树上的一个节点：文件夹（`request_id == None`，`items` 是子节点）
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
