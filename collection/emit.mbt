///|
/// 模型 → JSON 的写出层：与 `parse.mbt` 严格对称。
///
/// 约定：
///
/// - `parse` 认识的字段这里写出来；`None`、`false` 的 `disabled`、空数组不写，
///   读回来是同一个模型
/// - `extra` 里的未知字段原样写回，只补已知字段里没有的键；按键名排序，输出稳定
/// - 字段顺序固定（按 `parse.mbt` 的读取顺序），diff 友好

///|

///|
/// 把未知字段补进对象：跳过已知字段已占用的键，键名排序保证输出稳定。
fn put_extra_json(m : Map[String, Json], extra : Map[String, Json]) -> Unit {
  let keys = extra.keys().to_array()
  keys.sort()
  for key in keys {
    if m.contains(key) {
      continue
    }
    match extra.get(key) {
      Some(value) => m.set(key, value)
      None => ()
    }
  }
}

///|
/// 写回 `description`：若 `extra` 中保存了原始对象形 `description` 且其 `content`
/// 与当前字符串一致，则交由 `put_extra_json` 原样写出（保留 `type` / `version` 等键）。
fn put_description_json(
  m : Map[String, Json],
  description : String?,
  extra : Map[String, Json],
) -> Unit {
  match extra.get("description") {
    Some(Object(desc_obj)) if string_opt(desc_obj, "content") == description =>
      return
    _ => ()
  }
  match description {
    Some(d) => m.set("description", Json::string(d))
    None => ()
  }
}

///|
pub fn Param::to_json(self : Param) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("key", Json::string(self.key))
  m.set("value", Json::string(self.value))
  if self.disabled {
    m.set("disabled", Json::boolean(true))
  }
  put_description_json(m, self.description, self.extra)
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
pub fn Header::to_json(self : Header) -> Json {
  Param::to_json({
    key: self.key,
    value: self.value,
    disabled: self.disabled,
    description: self.description,
    extra: self.extra,
  })
}

///|
pub fn Url::to_json(self : Url) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("raw", Json::string(self.raw))
  match self.protocol {
    Some(p) => m.set("protocol", Json::string(p))
    None => ()
  }
  let keep_host_array = match self.extra.get("host") {
    Some(Array(parts)) =>
      parts.filter_map(fn(x) { scalar_or_none(x) }).join(".") == self.host
    _ => false
  }
  if !keep_host_array && self.host != "" {
    m.set("host", Json::string(self.host))
  }
  match self.port {
    Some(p) => m.set("port", Json::string(p))
    None => ()
  }
  if self.path.length() > 0 {
    m.set("path", Json::array(self.path.map(fn(s) { Json::string(s) })))
  }
  if self.query.length() > 0 {
    m.set("query", Json::array(self.query.map(fn(q) { q.to_json() })))
  }
  match self.hash {
    Some(h) => m.set("hash", Json::string(h))
    None => ()
  }
  match self.username {
    Some(u) => m.set("username", Json::string(u))
    None => ()
  }
  match self.password {
    Some(p) => m.set("password", Json::string(p))
    None => ()
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
pub fn Body::to_json(self : Body) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("mode", Json::string(self.mode))
  match self.raw {
    Some(raw) => m.set("raw", Json::string(raw))
    None => ()
  }
  // v2.1 的 raw 语言放在 `options.raw.language`；合并 `extra.options` 与 `extra.options.raw`
  // 的同级键，避免写回时覆盖丢失
  match self.raw_language {
    Some(language) => {
      let options : Map[String, Json] = match self.extra.get("options") {
        Some(Object(existing)) => existing.copy()
        _ => Map([])
      }
      let raw : Map[String, Json] = match options.get("raw") {
        Some(Object(existing)) => existing.copy()
        _ => Map([])
      }
      raw.set("language", Json::string(language))
      options.set("raw", Json::object(raw))
      m.set("options", Json::object(options))
    }
    None => ()
  }
  if self.urlencoded.length() > 0 {
    m.set("urlencoded", Json::array(self.urlencoded.map(fn(p) { p.to_json() })))
  }
  if self.formdata.length() > 0 {
    m.set("formdata", Json::array(self.formdata.map(fn(p) { p.to_json() })))
  }
  match self.file_src {
    Some(src) => {
      let file : Map[String, Json] = Map([])
      file.set("src", Json::string(src))
      m.set("file", Json::object(file))
    }
    None => ()
  }
  // graphql：`body.graphql.{query,variables}`，两样都空时不写这个键
  match (self.graphql_query, self.graphql_variables) {
    (None, None) => ()
    (query, variables) => {
      let graphql : Map[String, Json] = Map([])
      match query {
        Some(q) => graphql.set("query", Json::string(q))
        None => ()
      }
      match variables {
        Some(v) => graphql.set("variables", Json::string(v))
        None => ()
      }
      m.set("graphql", Json::object(graphql))
    }
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
pub fn Auth::to_json(self : Auth) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("type", Json::string(self.type_))
  // 配置对象挂在 `type` 同名的键下；`extra` 里已经有这个键（比如 Postman 的数组写法）
  // 就保留原文，不拿 `params` 去覆盖
  if !self.extra.contains(self.type_) && self.params.length() > 0 {
    let conf : Map[String, Json] = Map([])
    let keys = self.params.keys().to_array()
    keys.sort()
    for key in keys {
      match self.params.get(key) {
        Some(value) => conf.set(key, Json::string(value))
        None => ()
      }
    }
    m.set(self.type_, Json::object(conf))
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
pub fn Request::to_json(self : Request) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("method", Json::string(self.http_method))
  m.set("url", self.url.to_json())
  if self.headers.length() > 0 {
    m.set("header", Json::array(self.headers.map(fn(h) { h.to_json() })))
  }
  match self.body {
    Some(body) => m.set("body", body.to_json())
    None => ()
  }
  match self.auth {
    Some(auth) => m.set("auth", auth.to_json())
    None => ()
  }
  put_description_json(m, self.description, self.extra)
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
pub fn Variable::to_json(self : Variable) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("key", Json::string(self.key))
  m.set("value", Json::string(self.value))
  match self.type_ {
    Some(t) => m.set("type", Json::string(t))
    None => ()
  }
  if self.disabled {
    m.set("disabled", Json::boolean(true))
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
/// JSON → `Request`。只认对象；类型不对的字段按 `parse.mbt` 的老规矩退回默认值，
/// 未知字段进 `extra`。
pub fn request_from_json(json : Json) -> Request? {
  match json {
    Object(_) => parse_request_opt(Some(json))
    _ => None
  }
}

///|
/// JSON → `Variable`（结构不对返回 `None`，语义与 `parse.mbt` 的 `variable` 段一致）。
pub fn variable_from_json(json : Json) -> Variable? {
  match json {
    Object(_) => {
      let list : Array[Json] = [json]
      let arr = parse_variables(Some(Json::array(list)))
      if arr.length() == 1 {
        Some(arr[0])
      } else {
        None
      }
    }
    _ => None
  }
}

///|
/// `Item::to_json`：文件夹没有 `request`，只写 `item`；叶子请求只写 `request`。
/// 两个都空时写出对象本身（不写空数组），读回来还是同一个 `Item`。
pub fn Item::to_json(self : Item) -> Json {
  let m : Map[String, Json] = Map([])
  match self.id {
    Some(id) => m.set("id", Json::string(id))
    None => ()
  }
  m.set("name", Json::string(self.name))
  put_description_json(m, self.description, self.extra)
  match self.request {
    Some(request) => m.set("request", request.to_json())
    None => ()
  }
  if self.items.length() > 0 {
    m.set("item", Json::array(self.items.map(fn(i) { i.to_json() })))
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}

///|
/// `Collection::to_json`：把模型写回一份 Postman Collection v2.1 文档。
/// 与 `parse_collection` 严格对称 —— 写出去的文档能被原样读回同一个模型
/// （含 `extra` / `info_extra` 的未知字段）。`raw` 是解析时的原始文档，不参与写出。
pub fn Collection::to_json(self : Collection) -> Json {
  let info : Map[String, Json] = Map([])
  info.set("name", Json::string(self.info_name))
  match self.info_id {
    Some(id) => info.set("_postman_id", Json::string(id))
    None => ()
  }
  match self.schema {
    Some(schema) => info.set("schema", Json::string(schema))
    None => ()
  }
  put_description_json(info, self.info_description, self.info_extra)
  put_extra_json(info, self.info_extra)
  let m : Map[String, Json] = Map([])
  m.set("info", Json::object(info))
  m.set("item", Json::array(self.items.map(fn(i) { i.to_json() })))
  if self.variables.length() > 0 {
    m.set("variable", Json::array(self.variables.map(fn(v) { v.to_json() })))
  }
  put_extra_json(m, self.extra)
  Json::object(m)
}
