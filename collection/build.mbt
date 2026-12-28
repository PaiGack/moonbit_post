///|
/// 构造器：给本仓其它包（`openapi`）用。
///
/// `collection` 的结构体字段对外只读，`parse.mbt` 在包内直接建；
/// 其它包要用就一律走这里的构造器，不必把字段开放成 `pub(all)`。

///|
pub fn Param::make(
  key : String,
  value : String,
  disabled~ : Bool = false,
) -> Param {
  { key, value, disabled, description: None, extra: Map([]), }
}

///|
/// 构造 `formdata` 中的文件字段（`type: "file"`, `src: "<path>"`）。
pub fn Param::make_file(
  key : String,
  src : String,
  disabled~ : Bool = false,
) -> Param {
  {
    key,
    value: "",
    disabled,
    description: None,
    extra: Map([("type", Json::string("file")), ("src", Json::string(src))]),
  }
}

///|
/// 该参数是否为 `formdata` 文件字段（`extra["type"] == "file"`）。
pub fn Param::is_file(self : Param) -> Bool {
  match self.extra.get("type") {
    Some(String(t)) => t == "file"
    _ => false
  }
}

///|
/// 读取 `formdata` 文件字段的路径（优先 `extra["src"]`，兜底 `value`）。
pub fn Param::file_src(self : Param) -> String {
  match self.extra.get("src") {
    Some(String(s)) => s
    Some(Array(arr)) =>
      match arr.get(0) {
        Some(String(s)) => s
        _ => self.value
      }
    _ => self.value
  }
}

///|
pub fn Header::make(
  key : String,
  value : String,
  disabled~ : Bool = false,
) -> Header {
  { key, value, disabled, description: None, extra: Map([]), }
}

///|
pub fn Url::make(
  raw : String,
  protocol~ : String = "",
  host~ : String = "",
  port~ : String = "",
  path~ : Array[String] = [],
  query~ : Array[Param] = [],
) -> Url {
  {
    raw,
    protocol: non_empty(protocol),
    host,
    port: non_empty(port),
    path,
    query,
    hash: None,
    username: None,
    password: None,
    extra: Map([]),
  }
}

///|
fn non_empty(text : String) -> String? {
  if text == "" {
    None
  } else {
    Some(text)
  }
}

///|
pub fn Body::make(
  mode : String,
  raw~ : String = "",
  raw_language~ : String = "",
  urlencoded~ : Array[Param] = [],
  formdata~ : Array[Param] = [],
  file_src~ : String = "",
) -> Body {
  {
    mode,
    raw: non_empty(raw),
    raw_language: non_empty(raw_language),
    urlencoded,
    formdata,
    file_src: non_empty(file_src),
    extra: Map([]),
  }
}

///|
pub fn Auth::make(type_ : String, params : Map[String, String]) -> Auth {
  { type_, params, extra: Map([]), }
}

///|
pub fn Request::new(http_method : String, url : Url) -> Request {
  {
    http_method,
    url,
    headers: [],
    body: None,
    auth: None,
    description: None,
    extra: Map([]),
  }
}

///|
pub fn Request::with_headers(
  self : Request,
  headers : Array[Header],
) -> Request {
  { ..self, headers, }
}

///|
pub fn Request::with_body(self : Request, body : Body) -> Request {
  { ..self, body: Some(body), }
}

///|
pub fn Request::with_auth(self : Request, auth : Auth) -> Request {
  { ..self, auth: Some(auth), }
}

///|
pub fn Request::with_description(
  self : Request,
  description : String,
) -> Request {
  { ..self, description: Some(description), }
}

///|
/// 用编辑器给出的字段更新一条已有请求：method / url(raw) / headers / body 换掉，
/// 其余（auth / description / extra / url 拆出来的字段）保留。
///
/// 旧的 `disabled` header 如果有同名 key 没在新列表里，原样补回末尾——
/// 编辑器只展示启用的 header，别因为保存一次就把禁用项弄丢。
pub fn Request::updated(
  self : Request,
  http_method~ : String,
  url_raw~ : String,
  headers~ : Array[Header],
  body~ : String?,
) -> Request {
  let merged : Array[Header] = []
  for header in headers {
    merged.push(header)
  }
  for header in self.headers {
    if !header.disabled {
      continue
    }
    let covered = headers.any(fn(h) { h.key == header.key })
    if !covered {
      merged.push(header)
    }
  }
  let next_body = match body {
    Some(text) =>
      match self.body {
        Some(old) if old.mode == "raw" => Some({ ..old, raw: non_empty(text), })
        _ => Some(Body::make("raw", raw=text))
      }
    None => None
  }
  {
    ..self,
    http_method,
    url: { ..self.url, raw: url_raw, },
    headers: merged,
    body: next_body,
  }
}

///|
pub fn Item::new(name : String, request : Request?) -> Item {
  { id: None, name, description: None, request, items: [], extra: Map([]), }
}

///|
/// 给 item 挂一个 id：工作区里的原生请求用 id 当身份（树上的行靠它找回请求文件）。
pub fn Item::with_id(self : Item, id : String) -> Item {
  { ..self, id: Some(id), }
}

///|
/// 给 item 挂上一个 `listen == "test"` 的脚本（`event[].script.exec`）。
/// 工作区的原生请求把 `assertions` 存成纯行列表，喂给 runner 前用这个还原成
/// `collection` 认的形态——`test_script_lines(item.extra)` 才取得到。
pub fn Item::with_test_script(self : Item, lines : Array[String]) -> Item {
  if lines.is_empty() {
    return self
  }
  let exec : Array[Json] = lines.map(fn(line) { Json::string(line) })
  let script : Map[String, Json] = Map([])
  script.set("exec", Json::array(exec))
  let event : Map[String, Json] = Map([])
  event.set("listen", Json::string("test"))
  event.set("script", Json::object(script))
  let extra = self.extra.copy()
  extra.set("event", Json::array([Json::object(event)]))
  { ..self, extra, }
}

///|
pub fn Item::new_folder(name : String, items : Array[Item]) -> Item {
  { id: None, name, description: None, request: None, items, extra: Map([]), }
}

///|
pub fn Variable::new(key : String, value : String) -> Variable {
  { key, value, type_: None, disabled: false, extra: Map([]), }
}

///|
pub fn Collection::new(
  info_name : String,
  items : Array[Item],
  variables : Array[Variable],
  raw : Json,
) -> Collection {
  {
    info_name,
    info_id: None,
    schema: None,
    info_description: None,
    items,
    variables,
    extra: Map([]),
    info_extra: Map([]),
    raw,
  }
}

///|
pub fn Collection::with_info_description(
  self : Collection,
  description : String,
) -> Collection {
  { ..self, info_description: Some(description), }
}
