///|
/// 单请求设置：存在 `Request.extra` 的 `x-mpost-settings` 键下，随请求文件
/// （`.mpost/requests/<id>.json`）一起落盘，未知字段照旧原样保留。
///
/// ```json
/// {
///   "timeout_ms": 1500,
///   "connect_timeout_ms": 1000,
///   "max_body_bytes": 1048576,
///   "verify_tls": false,
///   "follow_redirects": false
/// }
/// ```
///
/// 所有字段可选：缺的字段由发送层按「workspace 设置 → 默认值」补齐。

///|
pub let request_settings_extra_key : String = "x-mpost-settings"

///|
#derive(Eq, Debug)
pub(all) struct RequestSettings {
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  verify_tls : Bool?
  follow_redirects : Bool?
}

///|
pub fn RequestSettings::empty() -> RequestSettings {
  {
    timeout_ms: None,
    connect_timeout_ms: None,
    max_body_bytes: None,
    verify_tls: None,
    follow_redirects: None,
  }
}

///|
pub fn RequestSettings::is_empty(self : RequestSettings) -> Bool {
  self.timeout_ms is None &&
  self.connect_timeout_ms is None &&
  self.max_body_bytes is None &&
  self.verify_tls is None &&
  self.follow_redirects is None
}

///|
pub fn RequestSettings::with_timeout(
  self : RequestSettings,
  ms : Int32,
) -> RequestSettings {
  { ..self, timeout_ms: Some(ms), }
}

///|
pub fn RequestSettings::with_connect_timeout(
  self : RequestSettings,
  ms : Int32,
) -> RequestSettings {
  { ..self, connect_timeout_ms: Some(ms), }
}

///|
pub fn RequestSettings::with_max_body_bytes(
  self : RequestSettings,
  n : Int32,
) -> RequestSettings {
  { ..self, max_body_bytes: Some(n), }
}

///|
pub fn RequestSettings::with_verify_tls(
  self : RequestSettings,
  verify : Bool,
) -> RequestSettings {
  { ..self, verify_tls: Some(verify), }
}

///|
pub fn RequestSettings::with_follow_redirects(
  self : RequestSettings,
  follow : Bool,
) -> RequestSettings {
  { ..self, follow_redirects: Some(follow), }
}

///|
fn request_settings_positive_or_none(
  m : Map[String, Json],
  key : String,
) -> Int32? {
  match m.get(key) {
    Some(Number(d, ..)) =>
      if d.is_nan() ||
        d.is_inf() ||
        d != d.floor() ||
        d < 1.0 ||
        d > 2147483647.0 {
        None
      } else {
        Some(d.to_int64().to_int())
      }
    _ => None
  }
}

///|
fn request_settings_bool_or_none(m : Map[String, Json], key : String) -> Bool? {
  match m.get(key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

///|
let request_settings_known_keys : Array[String] = [
  "timeout_ms", "connect_timeout_ms", "max_body_bytes", "verify_tls", "follow_redirects",
]

///|
/// 从 `Request.extra` 读出单请求设置（没有 / 类型不对按缺省处理）。
pub fn Request::request_settings(self : Request) -> RequestSettings {
  let m = match self.extra.get(request_settings_extra_key) {
    Some(Object(m)) => m
    _ => return RequestSettings::empty()
  }
  {
    timeout_ms: request_settings_positive_or_none(m, "timeout_ms"),
    connect_timeout_ms: request_settings_positive_or_none(
      m, "connect_timeout_ms",
    ),
    max_body_bytes: request_settings_positive_or_none(m, "max_body_bytes"),
    verify_tls: request_settings_bool_or_none(m, "verify_tls"),
    follow_redirects: request_settings_bool_or_none(m, "follow_redirects"),
  }
}

///|
/// 写入单请求设置：已知字段按传入值更新，`x-mpost-settings` 里不认识的字段
/// 原样保留；所有已知字段都空且没有未知字段时摘掉整个键。
pub fn Request::with_request_settings(
  self : Request,
  settings : RequestSettings,
) -> Request {
  let next : Map[String, Json] = Map([])
  match self.extra.get(request_settings_extra_key) {
    Some(Object(prev)) =>
      for key, value in prev {
        if !request_settings_known_keys.contains(key) {
          next.set(key, value)
        }
      }
    _ => ()
  }
  match settings.timeout_ms {
    Some(n) => next.set("timeout_ms", Json::number(n.to_double()))
    None => ()
  }
  match settings.connect_timeout_ms {
    Some(n) => next.set("connect_timeout_ms", Json::number(n.to_double()))
    None => ()
  }
  match settings.max_body_bytes {
    Some(n) => next.set("max_body_bytes", Json::number(n.to_double()))
    None => ()
  }
  match settings.verify_tls {
    Some(verify) => next.set("verify_tls", Json::boolean(verify))
    None => ()
  }
  match settings.follow_redirects {
    Some(follow) => next.set("follow_redirects", Json::boolean(follow))
    None => ()
  }
  let extra : Map[String, Json] = Map([])
  for key, value in self.extra {
    if key != request_settings_extra_key {
      extra.set(key, value)
    }
  }
  if !next.is_empty() {
    extra.set(request_settings_extra_key, Json::object(next))
  }
  { ..self, extra, }
}
