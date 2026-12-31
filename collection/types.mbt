///|
/// Postman Collection v2.1 的对象模型。
///
/// 约定：每个结构体都带 `extra`，保存本模型不认识的字段（原样 `Json`），
/// 写回时不丢字段。`Collection` 另外保留整份原始 `raw` 文档。

///|

///|
/// 键值对（query 参数、urlencoded / formdata 表单字段共用）。
pub struct Param {
  key : String
  value : String
  disabled : Bool
  description : String?
  extra : Map[String, Json]
}

///|
pub fn Param::new(key : String, value : String) -> Param {
  { key, value, disabled: false, description: None, extra: Map([]), }
}

///|
/// 请求头。
pub struct Header {
  key : String
  value : String
  disabled : Bool
  description : String?
  extra : Map[String, Json]
}

///|
pub fn Header::new(key : String, value : String) -> Header {
  { key, value, disabled: false, description: None, extra: Map([]), }
}

///|
/// URL。`raw` 是 Postman 原样的整串（若有）；拆出来的字段是解析结果。
/// `host` 在 Postman 里可能是字符串或数组，这里统一成点分字符串。
pub struct Url {
  raw : String
  protocol : String?
  host : String
  port : String?
  path : Array[String]
  query : Array[Param]
  hash : String?
  username : String?
  password : String?
  extra : Map[String, Json]
}

///|
pub fn Url::empty() -> Url {
  {
    raw: "",
    protocol: None,
    host: "",
    port: None,
    path: [],
    query: [],
    hash: None,
    username: None,
    password: None,
    extra: Map([]),
  }
}

///|
/// 组装 `protocol://[user[:pass]@]host[:port]/path?query#hash`。
/// 有 `raw` 时优先返回 `raw`。
pub fn Url::to_string(self : Url) -> String {
  if self.raw != "" {
    return self.raw
  }
  let buf = StringBuilder()
  match self.protocol {
    Some(p) => {
      buf.write_string(p)
      buf.write_string("://")
    }
    None => ()
  }
  match self.username {
    Some(u) => {
      buf.write_string(u)
      match self.password {
        Some(p) => {
          buf.write_string(":")
          buf.write_string(p)
        }
        None => ()
      }
      buf.write_string("@")
    }
    None => ()
  }
  buf.write_string(self.host)
  match self.port {
    Some(p) => {
      buf.write_string(":")
      buf.write_string(p)
    }
    None => ()
  }
  if self.path.length() > 0 {
    buf.write_string("/")
    buf.write_string(self.path.join("/"))
  }
  if self.query.length() > 0 {
    buf.write_string("?")
    buf.write_string(self.query.map(fn(q) { q.key + "=" + q.value }).join("&"))
  }
  match self.hash {
    Some(h) => {
      buf.write_string("#")
      buf.write_string(h)
    }
    None => ()
  }
  buf.to_string()
}

///|
/// 鉴权配置。`params` 是其类型对应配置对象里的标量字段，
/// 完整配置仍留在 `extra` 里。
pub struct Auth {
  type_ : String
  params : Map[String, String]
  extra : Map[String, Json]
}

///|
/// 请求体。`mode` 为 `raw` / `urlencoded` / `formdata` / `file` / `graphql` / `none`。
/// `graphql_query` / `graphql_variables` 只在 `mode == "graphql"` 时有意义
///（Postman v2.1 的 `body.graphql.{query,variables}`，variables 是 JSON 文本）。
pub struct Body {
  mode : String
  raw : String?
  raw_language : String?
  urlencoded : Array[Param]
  formdata : Array[Param]
  file_src : String?
  graphql_query : String?
  graphql_variables : String?
  extra : Map[String, Json]
}

///|
pub fn Body::none() -> Body {
  {
    mode: "none",
    raw: None,
    raw_language: None,
    urlencoded: [],
    formdata: [],
    file_src: None,
    graphql_query: None,
    graphql_variables: None,
    extra: Map([]),
  }
}

///|
/// 一条 HTTP 请求。
pub struct Request {
  http_method : String
  url : Url
  headers : Array[Header]
  body : Body?
  auth : Auth?
  description : String?
  extra : Map[String, Json]
}

///|
/// 请求或文件夹。文件夹的 `items` 非空、`request` 为 `None`。
pub struct Item {
  id : String?
  name : String
  description : String?
  request : Request?
  items : Array[Item]
  extra : Map[String, Json]
}

///|
pub fn Item::is_folder(self : Item) -> Bool {
  self.request is None
}

///|
/// 变量定义（collection / 环境文件通用）。
pub struct Variable {
  key : String
  value : String
  type_ : String?
  disabled : Bool
  extra : Map[String, Json]
}

///|
/// 整份 collection。
pub struct Collection {
  info_name : String
  info_id : String?
  schema : String?
  info_description : String?
  items : Array[Item]
  /// collection 级变量（`variable` 段 + 导入源带来的变量）
  variables : Array[Variable]
  /// 激活环境里的变量（`<ws>/.mpost/env/<name>.json`）。不属于文档本身，
  /// 不参与 `to_json`；插值时优先级高于 `variables`。
  env_variables : Array[Variable]
  extra : Map[String, Json]
  info_extra : Map[String, Json]
  /// 原始 JSON 文档，用于「未知字段不丢」。
  raw : Json
}

///|
/// 返回所有启用且标记为 `secret` 的变量键名（环境变量优先，去重）。
pub fn Collection::secret_variable_keys(self : Collection) -> Array[String] {
  let keys : Array[String] = []
  for v in self.env_variables {
    if !v.disabled && v.type_ == Some("secret") && !keys.contains(v.key) {
      keys.push(v.key)
    }
  }
  for v in self.variables {
    if !v.disabled && v.type_ == Some("secret") && !keys.contains(v.key) {
      keys.push(v.key)
    }
  }
  keys
}

///|
/// 返回所有启用且标记为 `secret` 的变量的实际值（去重、跳过空值），
/// 供 TUI 在插值阶段生成脱敏 URL / 脱敏错误文本时替换使用。
pub fn Collection::secret_variable_values(self : Collection) -> Array[String] {
  let values : Array[String] = []
  for v in self.env_variables {
    if !v.disabled &&
      v.type_ == Some("secret") &&
      v.value != "" &&
      !values.contains(v.value) {
      values.push(v.value)
    }
  }
  for v in self.variables {
    if !v.disabled &&
      v.type_ == Some("secret") &&
      v.value != "" &&
      !values.contains(v.value) {
      values.push(v.value)
    }
  }
  values
}

///|
/// 按顺序拍平出所有叶子请求（保持 collection 里的嵌套顺序）。
pub fn Collection::request_items(self : Collection) -> Array[Item] {
  let out : Array[Item] = []
  fn walk(item : Item, out : Array[Item]) -> Unit {
    match item.request {
      Some(_) => out.push(item)
      None => ()
    }
    for child in item.items {
      walk(child, out)
    }
  }
  for item in self.items {
    walk(item, out)
  }
  out
}
