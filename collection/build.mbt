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
) -> Body {
  {
    mode,
    raw: non_empty(raw),
    raw_language: non_empty(raw_language),
    urlencoded,
    formdata,
    file_src: None,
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
pub fn Item::new(name : String, request : Request?) -> Item {
  { id: None, name, description: None, request, items: [], extra: Map([]), }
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
