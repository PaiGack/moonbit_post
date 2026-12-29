///|
/// `workspace.json` 的 `settings` 段：请求的默认限制。
///
/// ```json
/// "settings": { "timeout_ms": 30000, "connect_timeout_ms": 10000, "max_body_bytes": 4194304 }
/// ```
///
/// 全字段可选：缺的字段由调用方按「环境变量 → 默认值」补齐。
/// 值必须为正整数，读到时非正 / 非数字按缺省处理（不静默写成 0）。

///|

///|
pub struct WorkspaceSettings {
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  extra : Map[String, Json]
}

///|
pub fn WorkspaceSettings::empty() -> WorkspaceSettings {
  {
    timeout_ms: None,
    connect_timeout_ms: None,
    max_body_bytes: None,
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
    extra: unknown_of(m, ["timeout_ms", "connect_timeout_ms", "max_body_bytes"]),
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
