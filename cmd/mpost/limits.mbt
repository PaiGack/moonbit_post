///|
/// 请求限制的配置解析：**CLI flag > 环境变量 > `workspace.json` 的 `settings` 段 > 默认值**。
///
/// 配置项：
///
/// | 项 | CLI | 环境变量 |
/// |---|---|---|
/// | 总超时 | `--timeout <ms>` | `MPOST_TIMEOUT_MS` |
/// | 连接超时 | `--connect-timeout <ms>` | `MPOST_CONNECT_TIMEOUT_MS` |
/// | 响应体上限 | `--max-body <bytes>` | `MPOST_MAX_BODY_BYTES` |
/// | 校验 TLS 证书 | `--no-verify-tls` / `--verify-tls` | `MPOST_VERIFY_TLS` |
/// | 跟随重定向 | `--no-redirect` / `--follow-redirects` | `MPOST_FOLLOW_REDIRECTS` |
///
/// 非法值（非整数、<=0、超 Int32、布尔不是 true/false）给一行明确报错，**不静默回退**。

///|

///|
let limits_timeout_default : Int32 = 30_000

///|
let limits_connect_timeout_default : Int32 = 10_000

///|
let limits_max_body_default : Int32 = 4 * 1024 * 1024

///|
let limits_verify_tls_default : Bool = true

///|
let limits_follow_redirects_default : Bool = true

///|
/// 解析出来的一组限制（都已经是生效值）。
pub struct RequestLimits {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
  verify_tls : Bool
  follow_redirects : Bool
}

///|
/// 一层配置来源：都可能是「没给」。
pub struct LimitsLayer {
  timeout_ms : Int32?
  connect_timeout_ms : Int32?
  max_body_bytes : Int32?
  verify_tls : Bool?
  follow_redirects : Bool?
  extra : Map[String, Json]
}

///|
pub fn LimitsLayer::empty() -> LimitsLayer {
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
/// 把一层层叠起来：前面的优先（CLI 在最前、默认在最后）。
pub fn resolve_limits(layers : Array[LimitsLayer]) -> RequestLimits {
  let mut timeout_ms = limits_timeout_default
  let mut connect_timeout_ms = limits_connect_timeout_default
  let mut max_body_bytes = limits_max_body_default
  let mut verify_tls = limits_verify_tls_default
  let mut follow_redirects = limits_follow_redirects_default
  for i in 0..<layers.length() {
    let layer = layers[layers.length() - 1 - i]
    match layer.timeout_ms {
      Some(n) => timeout_ms = n
      None => ()
    }
    match layer.connect_timeout_ms {
      Some(n) => connect_timeout_ms = n
      None => ()
    }
    match layer.max_body_bytes {
      Some(n) => max_body_bytes = n
      None => ()
    }
    match layer.verify_tls {
      Some(v) => verify_tls = v
      None => ()
    }
    match layer.follow_redirects {
      Some(v) => follow_redirects = v
      None => ()
    }
  }
  {
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
  }
}

///|
/// 单请求设置覆盖在生效限制之上：请求自己写了的字段优先，其余仍走 workspace / 环境。
pub fn RequestLimits::with_request_settings(
  self : RequestLimits,
  settings : @collection.RequestSettings,
) -> RequestLimits {
  {
    timeout_ms: settings.timeout_ms.unwrap_or(self.timeout_ms),
    connect_timeout_ms: settings.connect_timeout_ms.unwrap_or(
      self.connect_timeout_ms,
    ),
    max_body_bytes: settings.max_body_bytes.unwrap_or(self.max_body_bytes),
    verify_tls: settings.verify_tls.unwrap_or(self.verify_tls),
    follow_redirects: settings.follow_redirects.unwrap_or(self.follow_redirects),
  }
}

///|
/// 从环境变量读一层。给了但不合法 → `Err(一句话)`，让调用方报到 stderr。
pub fn limits_from_env() -> Result[LimitsLayer, String] {
  let timeout_ms = match limit_env("MPOST_TIMEOUT_MS") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let connect_timeout_ms = match limit_env("MPOST_CONNECT_TIMEOUT_MS") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let max_body_bytes = match limit_env("MPOST_MAX_BODY_BYTES") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let verify_tls = match limit_bool_env("MPOST_VERIFY_TLS") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let follow_redirects = match limit_bool_env("MPOST_FOLLOW_REDIRECTS") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  Ok({
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
    extra: Map([]),
  })
}

///|
fn limit_env(name : String) -> Result[Int32?, String] {
  match @env.get_env_var(name) {
    None => Ok(None)
    Some(raw) => {
      let text = raw.trim()
      if text == "" {
        return Ok(None)
      }
      match parse_positive_int(text.to_owned()) {
        Some(n) => Ok(Some(n))
        None =>
          Err(
            "invalid " +
            name +
            ": expected a positive integer (ms / bytes), got \"" +
            text.to_owned() +
            "\"",
          )
      }
    }
  }
}

///|
/// 布尔环境变量：空串当没给；true/false（不区分大小写）以及常见 1/0、yes/no、on/off。
/// 其它值返回 `Err`，让调用方报到 stderr。
fn limit_bool_env(name : String) -> Result[Bool?, String] {
  match @env.get_env_var(name) {
    None => Ok(None)
    Some(raw) => {
      let text = raw.trim()
      if text == "" {
        return Ok(None)
      }
      match parse_bool_value(text.to_owned()) {
        Some(v) => Ok(Some(v))
        None =>
          Err(
            "invalid " +
            name +
            ": expected true or false, got \"" +
            text.to_owned() +
            "\"",
          )
      }
    }
  }
}

///|
/// 布尔值解析（true/false/1/0/yes/no/on/off，不区分大小写）；认不出给 `None`。
pub fn parse_bool_value(text : String) -> Bool? {
  match text.trim().to_lower() {
    "true" | "1" | "yes" | "on" => Some(true)
    "false" | "0" | "no" | "off" => Some(false)
    _ => None
  }
}

///|
/// 正整数解析（<=0 / 非纯数字 / 越界都给 `None`）。
pub fn parse_positive_int(text : String) -> Int32? {
  let t = text.trim()
  if t == "" {
    return None
  }
  for ch in t {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let n = @string.parse_int64(t, radix=10) catch { _ => return None }
  if n <= 0L || n > 2147483647L {
    None
  } else {
    Some(n.to_int())
  }
}

///|
/// `workspace.json` 的 `settings` 段 → 一层配置。
pub fn limits_from_workspace(ws : @workspace.WorkspaceSettings) -> LimitsLayer {
  {
    timeout_ms: ws.timeout_ms,
    connect_timeout_ms: ws.connect_timeout_ms,
    max_body_bytes: ws.max_body_bytes,
    verify_tls: ws.verify_tls,
    follow_redirects: ws.follow_redirects,
    extra: Map([]),
  }
}
