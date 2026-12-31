///|
/// WebSocket 发送配置：存在 `Request.extra` 的 `x-mpost-ws` 键下，随请求文件
/// （`.mpost/requests/<id>.json`）一起落盘，未知字段照旧原样保留。
///
/// ```json
/// {
///   "message": "{\"ping\":1}",
///   "presets": ["{\"ping\":1}", "hello"]
/// }
/// ```
///
/// `message` 是当前发送输入行里的内容，`presets` 是在编辑态里存下来的预设消息。

///|
/// `extra` 里放 WebSocket 配置的键名。
pub let ws_extra_key : String = "x-mpost-ws"

///|
/// 取 `x-mpost-ws` 这个对象（没有 / 类型不对给 `None`）。
fn Request::ws_object(self : Request) -> Map[String, Json]? {
  match self.extra.get(ws_extra_key) {
    Some(Object(m)) => Some(m)
    _ => None
  }
}

///|
/// 当前发送输入行的内容（没有配置给空串）。
pub fn Request::ws_message(self : Request) -> String {
  match self.ws_object() {
    Some(m) =>
      match m.get("message") {
        Some(String(text)) => text
        _ => ""
      }
    None => ""
  }
}

///|
/// 预设消息列表（没有配置给空数组）。
pub fn Request::ws_presets(self : Request) -> Array[String] {
  let out : Array[String] = []
  match self.ws_object() {
    Some(m) =>
      match m.get("presets") {
        Some(Array(items)) =>
          for item in items {
            match item {
              String(text) => out.push(text)
              _ => ()
            }
          }
        _ => ()
      }
    None => ()
  }
  out
}

///|
fn Request::with_ws_object(
  self : Request,
  message : String,
  presets : Array[String],
) -> Request {
  let next : Map[String, Json] = Map([])
  for key, value in self.extra {
    if key == ws_extra_key {
      continue
    }
    next.set(key, value)
  }
  if message != "" || !presets.is_empty() {
    let conf : Map[String, Json] = Map([])
    if message != "" {
      conf.set("message", Json::string(message))
    }
    if !presets.is_empty() {
      conf.set(
        "presets",
        Json::array(presets.map(fn(text) { Json::string(text) })),
      )
    }
    next.set(ws_extra_key, Json::object(conf))
  }
  { ..self, extra: next, }
}

///|
/// 换掉发送输入行的内容（预设消息原样保留）。
pub fn Request::with_ws_message(self : Request, message : String) -> Request {
  self.with_ws_object(message, self.ws_presets())
}

///|
/// 换掉预设消息列表（发送输入行原样保留）。
pub fn Request::with_ws_presets(
  self : Request,
  presets : Array[String],
) -> Request {
  self.with_ws_object(self.ws_message(), presets)
}
