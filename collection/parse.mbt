///|
/// Postman Collection v2.1 的 JSON → 模型解析（`core/json`，不引第三方）。
///
/// 所有解析函数都是「尽力而为」：字段类型不对就退回默认值，未知字段塞进 `extra`，
/// 绝不抛错丢数据。

///|

///|
/// 解析错误。目前只区分两种情况：JSON 本身不合法、缺 `info`。
pub suberror ParseError {
  InvalidJson(String)
  NotCollection(String)
}

///|
impl Show for ParseError with fn to_string(self) {
  match self {
    InvalidJson(msg) => "invalid JSON: " + msg
    NotCollection(msg) => "not a postman collection: " + msg
  }
}

///|
/// 从 JSON 字符串读一份 collection。
pub fn parse_collection_json(text : StringView) -> Collection raise ParseError {
  let json = @json.parse(text) catch {
    err => raise InvalidJson(err.to_string())
  }
  parse_collection(json)
}

///|
/// 从已解析的 JSON 文档构建 collection。
pub fn parse_collection(json : Json) -> Collection raise ParseError {
  let root = match json {
    Object(m) => m
    _ => raise NotCollection("root is not an object")
  }
  let info = match obj_get(root, "info") {
    Some(Object(m)) => m
    _ => raise NotCollection("missing `info` object")
  }
  let items = parse_items(root.get("item"), 0)
  let variables = parse_variables(root.get("variable"))
  {
    info_name: string_or(info, "name", ""),
    info_id: match string_opt(info, "_postman_id") {
      Some(id) => Some(id)
      None => string_opt(info, "id")
    },
    schema: string_opt(info, "schema"),
    info_description: description_of(info.get("description")),
    items,
    variables,
    env_variables: [],
    extra: unknown_fields_keeping(root, ["info", "item", "variable"], []),
    info_extra: unknown_fields_keeping(
      info,
      ["name", "_postman_id", "id", "schema", "description"],
      ["description"],
    ),
    raw: json,
  }
}

///|
let max_item_depth : Int32 = 64

///|
fn parse_items(json : Json?, depth : Int32) -> Array[Item] raise ParseError {
  if depth > max_item_depth {
    raise NotCollection(
      "collection items nested too deep (> " + max_item_depth.to_string() + ")",
    )
  }
  match json {
    Some(Array(arr)) => {
      let out : Array[Item] = []
      for x in arr {
        out.push(parse_item(x, depth))
      }
      out
    }
    _ => []
  }
}

///|
fn parse_item(json : Json, depth : Int32) -> Item raise ParseError {
  match json {
    Object(m) =>
      {
        id: string_opt(m, "id"),
        name: string_or(m, "name", ""),
        description: description_of(m.get("description")),
        request: parse_request_opt(m.get("request")),
        items: parse_items(m.get("item"), depth + 1),
        extra: unknown_fields_keeping(
          m,
          ["id", "name", "description", "request", "item"],
          ["description"],
        ),
      }
    other =>
      {
        id: None,
        name: "",
        description: None,
        request: None,
        items: [],
        extra: Map([("raw", other)]),
      }
  }
}

///|
/// `request` 只能是字符串 URL（Postman 2.0 的简写）。
fn parse_request_opt(json : Json?) -> Request? {
  match json {
    None | Some(Null) => None
    Some(String(s)) =>
      Some({
        http_method: "GET",
        url: parse_url_string(s),
        headers: [],
        body: None,
        auth: None,
        description: None,
        extra: Map([]),
      })
    Some(Object(m)) =>
      Some({
        http_method: string_or(m, "method", "GET").to_upper(),
        url: match m.get("url") {
          Some(Object(u)) => parse_url_object(u)
          Some(String(s)) => parse_url_string(s)
          _ => Url::empty()
        },
        headers: parse_headers(m.get("header")),
        body: match m.get("body") {
          Some(Object(b)) => Some(parse_body(b))
          _ => None
        },
        auth: match m.get("auth") {
          Some(Object(a)) => Some(parse_auth(a))
          _ => None
        },
        description: description_of(m.get("description")),
        extra: unknown_fields_keeping(
          m,
          ["method", "url", "header", "body", "auth", "description"],
          ["description"],
        ),
      })
    Some(other) =>
      Some({
        http_method: "GET",
        url: Url::empty(),
        headers: [],
        body: None,
        auth: None,
        description: None,
        extra: Map([("raw", other)]),
      })
  }
}

///|
fn parse_url_string(s : String) -> Url {
  let url = Url::empty()
  { ..url, raw: s, }
}

///|
fn parse_url_object(m : Map[String, Json]) -> Url {
  let raw = string_or(m, "raw", "")
  let host = match m.get("host") {
    Some(Array(parts)) =>
      parts.filter_map(fn(x) { scalar_or_none(x) }).join(".")
    Some(String(s)) => s
    _ => ""
  }
  let path = match m.get("path") {
    Some(Array(parts)) => parts.filter_map(fn(x) { scalar_or_none(x) })
    Some(String(s)) => s.split("/").map(fn(x) { x.to_owned() }).to_array()
    _ => []
  }
  let extra = unknown_fields(m, [
    "raw", "protocol", "host", "port", "path", "query", "hash", "username", "password",
  ])
  match m.get("host") {
    Some(Array(_)) as h =>
      match h {
        Some(arr) => extra.set("host", arr)
        None => ()
      }
    _ => ()
  }
  {
    raw,
    protocol: string_opt(m, "protocol"),
    host,
    port: string_opt(m, "port"),
    path,
    query: parse_params(m.get("query")),
    hash: string_opt(m, "hash"),
    username: string_opt(m, "username"),
    password: string_opt(m, "password"),
    extra,
  }
}

///|
/// `header` 可以是 `[{key,value}]`，也可以是 Postman 2.0 的「一行一个」字符串。
fn parse_headers(json : Json?) -> Array[Header] {
  match json {
    Some(Array(arr)) =>
      arr.map(fn(x) {
        match x {
          Object(m) =>
            {
              key: scalar_str(m.get("key")),
              value: scalar_str(m.get("value")),
              disabled: bool_or(m, "disabled", false),
              description: description_of(m.get("description")),
              extra: unknown_fields_keeping(
                m,
                ["key", "value", "disabled", "description"],
                ["description"],
              ),
            }
          String(line) => parse_header_line(line)
          _ => Header::new("", "")
        }
      })
    Some(String(text)) =>
      text
      .split("\n")
      .map(fn(line) { parse_header_line(line.to_owned()) })
      .to_array()
      .filter(fn(h) { h.key != "" || h.value != "" })
    _ => []
  }
}

///|
fn parse_header_line(line : String) -> Header {
  let trimmed = line.trim().to_owned()
  match trimmed.split_once(":") {
    Some((k, v)) => Header::new(k.trim().to_owned(), v.trim().to_owned())
    None => Header::new("", trimmed)
  }
}

///|
fn parse_params(json : Json?) -> Array[Param] {
  match json {
    Some(Array(arr)) =>
      arr.map(fn(x) {
        match x {
          Object(m) =>
            {
              key: scalar_str(m.get("key")),
              value: scalar_str(m.get("value")),
              disabled: bool_or(m, "disabled", false),
              description: description_of(m.get("description")),
              extra: unknown_fields_keeping(
                m,
                ["key", "value", "disabled", "description"],
                ["description"],
              ),
            }
          String(s) =>
            match s.split_once("=") {
              Some((k, v)) => Param::new(k.to_owned(), v.to_owned())
              None => Param::new(s, "")
            }
          _ => Param::new("", "")
        }
      })
    _ => []
  }
}

///|
fn parse_body(m : Map[String, Json]) -> Body {
  let mode = string_or(m, "mode", "none")
  let (raw, raw_language) = match m.get("raw") {
    Some(String(s)) => (Some(s), raw_language_of(m))
    _ => (None, raw_language_of(m))
  }
  let (graphql_query, graphql_variables) = match m.get("graphql") {
    Some(Object(g)) => (string_opt(g, "query"), graphql_variables_of(g))
    _ => (None, None)
  }
  {
    mode,
    raw,
    raw_language,
    urlencoded: parse_params(m.get("urlencoded")),
    formdata: parse_params(m.get("formdata")),
    file_src: match m.get("file") {
      Some(Object(f)) => string_opt(f, "src")
      _ => None
    },
    graphql_query,
    graphql_variables,
    extra: unknown_fields(m, [
      "mode", "raw", "raw_language", "urlencoded", "formdata", "file", "graphql",
    ]),
  }
}

///|
/// `graphql.variables` 在 Postman 里是 JSON 文本，也有导出把对象直接内联进来：
/// 前者原样取字符串，后者序列化回文本。
fn graphql_variables_of(g : Map[String, Json]) -> String? {
  match g.get("variables") {
    Some(String(s)) => if s.trim() == "" { None } else { Some(s) }
    Some(Null) | None => None
    Some(other) => Some(other.stringify())
  }
}

///|
/// raw 语言的来源：v2.1 把它放在 `options.raw.language`。
fn raw_language_of(m : Map[String, Json]) -> String? {
  match string_opt(m, "raw_language") {
    Some(l) => Some(l)
    None =>
      match m.get("options") {
        Some(Object(o)) =>
          match o.get("raw") {
            Some(Object(r)) => string_opt(r, "language")
            _ => None
          }
        _ => None
      }
  }
}

///|
fn parse_auth(m : Map[String, Json]) -> Auth {
  let type_ = string_or(m, "type", "noauth")
  let params : Map[String, String] = Map([])
  match m.get(type_) {
    Some(Object(fields)) =>
      for key, value in fields {
        match scalar_or_none(value) {
          Some(s) => params.set(key, s)
          None => ()
        }
      }
    Some(Array(items)) =>
      for item in items {
        match item {
          Object(entry) =>
            match string_opt(entry, "key") {
              Some(key) if key != "" =>
                match entry.get("value") {
                  Some(v) =>
                    match scalar_or_none(v) {
                      Some(s) => params.set(key, s)
                      None => ()
                    }
                  None => ()
                }
              _ => ()
            }
          _ => ()
        }
      }
    _ => ()
  }
  { type_, params, extra: unknown_fields(m, ["type"]), }
}

///|
fn parse_variables(json : Json?) -> Array[Variable] {
  match json {
    Some(Array(arr)) =>
      arr.map(fn(x) {
        match x {
          Object(m) =>
            {
              key: match string_opt(m, "key") {
                Some(k) => k
                None => string_or(m, "id", "")
              },
              value: match m.get("value") {
                Some(String(s)) => s
                Some(Null) | None => ""
                Some(other) => json_scalar_to_string(other)
              },
              type_: string_opt(m, "type"),
              disabled: bool_or(m, "disabled", false),
              extra: unknown_fields(m, [
                "key", "id", "value", "type", "disabled",
              ]),
            }
          _ =>
            {
              key: "",
              value: "",
              type_: None,
              disabled: false,
              extra: Map([]),
            }
        }
      })
    _ => []
  }
}

///|
/// 把 JSON 标量变成字符串。对象/数组返回 `None`。
fn scalar_or_none(json : Json) -> String? {
  match json {
    String(s) => Some(s)
    Number(d, ..) => Some(double_to_string(d))
    True => Some("true")
    False => Some("false")
    _ => None
  }
}

///|
fn json_scalar_to_string(json : Json) -> String {
  match scalar_or_none(json) {
    Some(s) => s
    None => json.stringify()
  }
}

///|
fn scalar_str(json : Json?) -> String {
  match json {
    Some(x) => json_scalar_to_string(x)
    None => ""
  }
}

///|
/// `1.0` 这类整数值不输出 `.0`，方便当字符串用。
fn double_to_string(d : Double) -> String {
  if d == d.floor() && d.abs() < 1.0e15 && !d.is_nan() {
    d.to_int64().to_string()
  } else {
    d.to_string()
  }
}

///|
/// Postman 的 `description` 可能是字符串，也可能是 `{ content, type, version }`。
fn description_of(json : Json?) -> String? {
  match json {
    Some(String(s)) => Some(s)
    Some(Object(m)) => string_opt(m, "content")
    _ => None
  }
}

///|
fn obj_get(m : Map[String, Json], key : String) -> Json? {
  m.get(key)
}

///|
fn string_opt(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    Some(Number(d, ..)) => Some(double_to_string(d))
    Some(True) => Some("true")
    Some(False) => Some("false")
    _ => None
  }
}

///|
fn string_or(m : Map[String, Json], key : String, default : String) -> String {
  match string_opt(m, key) {
    Some(s) => s
    None => default
  }
}

///|
fn bool_or(m : Map[String, Json], key : String, default : Bool) -> Bool {
  match m.get(key) {
    Some(True) => true
    Some(False) => false
    _ => default
  }
}

///|
/// 取 `m` 里不在 `known` 列表中的字段，原样保留。
fn unknown_fields(
  m : Map[String, Json],
  known : Array[String],
) -> Map[String, Json] {
  let extra : Map[String, Json] = Map([])
  for key, value in m {
    if !known.contains(key) {
      extra.set(key, value)
    }
  }
  extra
}

///|
/// 同 `unknown_fields`，但对于 `keep_if_object` 中的已知键，若原值为 JSON 对象
/// 则同样保留在 `extra` 里，以便写回时维持对象形态（如 `description` 的 `{content,type}`）。
fn unknown_fields_keeping(
  m : Map[String, Json],
  known : Array[String],
  keep_if_object : Array[String],
) -> Map[String, Json] {
  let extra : Map[String, Json] = Map([])
  for key, value in m {
    if !known.contains(key) {
      extra.set(key, value)
    } else if keep_if_object.contains(key) && value is Object(_) {
      extra.set(key, value)
    }
  }
  extra
}
