///|
/// `workspace.json` 的 `settings` 段：请求的默认限制。
///
/// ```json
/// "settings": {
///   "timeout_ms": 30000,
///   "connect_timeout_ms": 10000,
///   "max_body_bytes": 4194304,
///   "verify_tls": true,
///   "follow_redirects": true
/// }
/// ```
///
/// 全字段可选：缺的字段由调用方按「环境变量 → 默认值」补齐。
/// 数值必须为正整数，读到时非正 / 非数字按缺省处理（不静默写成 0）；
/// `verify_tls` / `follow_redirects` 只认布尔值，其它类型按缺省处理（默认都是 true）。

///|

///|
pub struct WorkspaceSettings {
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  verify_tls : Bool?
  follow_redirects : Bool?
  extra : Map[String, Json]
}

///|
pub fn WorkspaceSettings::empty() -> WorkspaceSettings {
  {
    timeout_ms: None,
    connect_timeout_ms: None,
    max_body_bytes: None,
    verify_tls: None,
    follow_redirects: None,
    extra: Map([]),
  }
}

///|
pub fn WorkspaceSettings::to_json(self : WorkspaceSettings) -> Json {
  let m : Map[String, Json] = Map([])
  match self.timeout_ms {
    Some(n) => m.set("timeout_ms", Json::number(n.to_double()))
    None => ()
  }
  match self.connect_timeout_ms {
    Some(n) => m.set("connect_timeout_ms", Json::number(n.to_double()))
    None => ()
  }
  match self.max_body_bytes {
    Some(n) => m.set("max_body_bytes", Json::number(n.to_double()))
    None => ()
  }
  match self.verify_tls {
    Some(verify) => m.set("verify_tls", Json::boolean(verify))
    None => ()
  }
  match self.follow_redirects {
    Some(follow) => m.set("follow_redirects", Json::boolean(follow))
    None => ()
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
pub fn WorkspaceSettings::from_json(json : Json) -> WorkspaceSettings {
  let m = match json {
    Object(m) => m
    _ => return WorkspaceSettings::empty()
  }
  {
    timeout_ms: positive_or_none(m, "timeout_ms"),
    connect_timeout_ms: positive_or_none(m, "connect_timeout_ms"),
    max_body_bytes: positive_or_none(m, "max_body_bytes"),
    verify_tls: bool_or_none(m, "verify_tls"),
    follow_redirects: bool_or_none(m, "follow_redirects"),
    extra: unknown_of(m, [
      "timeout_ms", "connect_timeout_ms", "max_body_bytes", "verify_tls", "follow_redirects",
    ]),
  }
}

///|
/// 严格解码（工作区权威文件用）：已知字段类型不对或数值非法直接报错。
pub fn WorkspaceSettings::from_json_strict(
  json : Json,
  path : String,
) -> WorkspaceSettings raise WorkspaceError {
  let m = match json {
    Object(m) => m
    _ => raise InvalidJson(path~, message="field `settings` must be an object")
  }
  let timeout_ms = strict_positive_int(m, "timeout_ms", path)
  let connect_timeout_ms = strict_positive_int(m, "connect_timeout_ms", path)
  let max_body_bytes = strict_positive_int(m, "max_body_bytes", path)
  let verify_tls = strict_bool_field(m, "verify_tls", path)
  let follow_redirects = strict_bool_field(m, "follow_redirects", path)
  {
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
    extra: unknown_of(m, [
      "timeout_ms", "connect_timeout_ms", "max_body_bytes", "verify_tls", "follow_redirects",
    ]),
  }
}

///|
fn strict_positive_int(
  m : Map[String, Json],
  key : String,
  path : String,
) -> Int32? raise WorkspaceError {
  match m.get(key) {
    None => None
    Some(Number(d, ..)) =>
      if d.is_nan() ||
        d.is_inf() ||
        d != d.floor() ||
        d < 1.0 ||
        d > 2147483647.0 {
        raise InvalidJson(
          path~,
          message="field `\{key}` must be a positive integer",
        )
      } else {
        Some(d.to_int64().to_int())
      }
    Some(_) =>
      raise InvalidJson(path~, message="field `\{key}` must be a number")
  }
}

///|
fn positive_or_none(m : Map[String, Json], key : String) -> Int32? {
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
fn bool_or_none(m : Map[String, Json], key : String) -> Bool? {
  match m.get(key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

///|
pub fn WorkspaceSettings::with_timeout(
  self : WorkspaceSettings,
  ms : Int32,
) -> WorkspaceSettings {
  { ..self, timeout_ms: Some(ms), }
}

///|
pub fn WorkspaceSettings::with_connect_timeout(
  self : WorkspaceSettings,
  ms : Int32,
) -> WorkspaceSettings {
  { ..self, connect_timeout_ms: Some(ms), }
}

///|
pub fn WorkspaceSettings::with_max_body_bytes(
  self : WorkspaceSettings,
  n : Int32,
) -> WorkspaceSettings {
  { ..self, max_body_bytes: Some(n), }
}

///|
pub fn WorkspaceSettings::with_verify_tls(
  self : WorkspaceSettings,
  verify : Bool,
) -> WorkspaceSettings {
  { ..self, verify_tls: Some(verify), }
}

///|
pub fn WorkspaceSettings::with_follow_redirects(
  self : WorkspaceSettings,
  follow : Bool,
) -> WorkspaceSettings {
  { ..self, follow_redirects: Some(follow), }
}
