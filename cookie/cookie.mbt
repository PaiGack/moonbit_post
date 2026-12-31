///|
/// Cookie 的纯逻辑：`Cookie` / `CookieUrl` 类型与 `Set-Cookie` 解析。
///
/// 本包只依赖 core，不碰 IO；URL 由调用方拆成 `CookieUrl { scheme, host, path }`，
/// 避免 `http_client -> cookie` 依赖反向。

///|
/// 单条 Cookie。`expires_at` 为墙钟毫秒时间戳；`None` 表示 session cookie。
#derive(Eq, Debug)
pub(all) struct Cookie {
  name : String
  value : String
  domain : String
  path : String
  expires_at : Int64?
  secure : Bool
  http_only : Bool
  same_site : String?
  host_only : Bool
  created_at : Int64
}

///|
pub fn Cookie::new(
  name : String,
  value : String,
  domain : String,
  path : String,
  expires_at~ : Int64? = None,
  secure~ : Bool = false,
  http_only~ : Bool = false,
  same_site~ : String? = None,
  host_only~ : Bool = true,
  created_at~ : Int64 = 0L,
) -> Cookie {
  {
    name,
    value,
    domain,
    path,
    expires_at,
    secure,
    http_only,
    same_site,
    host_only,
    created_at,
  }
}

///|
/// Cookie 匹配需要的 URL 视图（由 `http_client.HttpUrl` 转换）。
#derive(Eq, Debug)
pub(all) struct CookieUrl {
  scheme : String
  host : String
  path : String
}

///|
pub fn CookieUrl::new(
  scheme : String,
  host : String,
  path : String,
) -> CookieUrl {
  {
    scheme: scheme.to_lower(),
    host: host.to_lower(),
    path: if path == "" || !path.has_prefix("/") {
      "/"
    } else {
      path
    },
  }
}

///|
pub fn CookieUrl::is_secure(self : CookieUrl) -> Bool {
  self.scheme == "https" || self.scheme == "wss"
}

///|
/// 单条 Cookie 上限（按 UTF-8 字节粗算 name + value + domain + path + 元数据余量）。
pub let max_cookie_bytes : Int32 = 4096

///|
/// 单个 domain 的 Cookie 数量上限。
pub let max_cookies_per_domain : Int32 = 50

///|
/// jar 总条目上限。
pub let max_cookies_total : Int32 = 3000

///|
/// 单条 `Cookie` 请求头长度上限（UTF-8 字节）。
pub let max_cookie_header_bytes : Int32 = 8192

///|
/// cookies.json 的格式版本（独立于 workspace.json）。
pub let cookies_json_version : Int32 = 1

///|
fn utf8_len(text : String) -> Int32 {
  @utf8.encode(text).length()
}

///|
fn is_control(ch : Char) -> Bool {
  let n = ch.to_int()
  n < 0x20 || n == 0x7F
}

///|
fn is_token_char(ch : Char) -> Bool {
  let n = ch.to_int()
  if (n >= '0'.to_int() && n <= '9'.to_int()) ||
    (n >= 'A'.to_int() && n <= 'Z'.to_int()) ||
    (n >= 'a'.to_int() && n <= 'z'.to_int()) {
    return true
  }
  match ch {
    '!'
    | '#'
    | '$'
    | '%'
    | '&'
    | '\''
    | '*'
    | '+'
    | '-'
    | '.'
    | '^'
    | '_'
    | '`'
    | '|'
    | '~' => true
    _ => false
  }
}

///|
pub fn valid_cookie_name(name : String) -> Bool {
  if name == "" {
    return false
  }
  for ch in name {
    if !is_token_char(ch) {
      return false
    }
  }
  true
}

///|
pub fn valid_cookie_value(value : String) -> Bool {
  for ch in value {
    if is_control(ch) || ch == ';' {
      return false
    }
  }
  true
}

///|
/// host 是不是 IP 字面量（IPv4 点分或 IPv6 含冒号）。IP host 的 Domain 属性只接受精确相等。
fn is_ip_literal(host : String) -> Bool {
  if host.contains(":") {
    return true
  }
  let mut dots = 0
  let mut digits = 0
  for ch in host {
    if ch >= '0' && ch <= '9' {
      digits = digits + 1
    } else if ch == '.' {
      dots = dots + 1
    } else {
      return false
    }
  }
  digits > 0 && dots == 3
}

///|
/// 域名属性合法性：可见 ASCII、非空、不含空白 / `/` / `;` / `,`；IP 字面量允许 `:`。
pub fn valid_cookie_domain(domain : String) -> Bool {
  if domain == "" {
    return false
  }
  for ch in domain {
    let n = ch.to_int()
    if n <= 32 || n >= 127 {
      return false
    }
    if ch == ';' ||
      ch == ',' ||
      ch == '/' ||
      ch == '(' ||
      ch == ')' ||
      ch == '@' {
      return false
    }
  }
  true
}

///|
/// RFC 6265 的默认路径算法：返回以 `/` 开头、不含末尾 `/` 的目录部分。
fn default_path(uri_path : String) -> String {
  if uri_path == "" || !uri_path.has_prefix("/") {
    return "/"
  }
  let mut slashes = 0
  for ch in uri_path {
    if ch == '/' {
      slashes = slashes + 1
    }
  }
  if slashes <= 1 {
    return "/"
  }
  match uri_path.rev_find("/") {
    Some(index) if index > 0 => uri_path[:index].to_owned()
    _ => "/"
  }
}

///|
fn is_date_delimiter(ch : Char) -> Bool {
  let n = ch.to_int()
  n == 9 ||
  (n >= 0x20 && n <= 0x2F) ||
  (n >= 0x3B && n <= 0x40) ||
  (n >= 0x5B && n <= 0x60) ||
  (n >= 0x7B && n <= 0x7E)
}

///|
fn is_date_delimiter_at(text : String, index : Int32) -> Bool {
  match text.code_unit_at(index).to_char() {
    Some(ch) => is_date_delimiter(ch)
    None => true
  }
}

///|
fn parse_ascii_int(text : StringView) -> Int64? {
  if text.is_empty() || text.length() > 12 {
    return None
  }
  let mut value = 0L
  for i in 0..<text.length() {
    match text.at(i).to_char() {
      Some(ch) if ch >= '0' && ch <= '9' =>
        value = value * 10L + (ch.to_int() - '0'.to_int()).to_int64()
      _ => return None
    }
  }
  Some(value)
}

///|
fn parse_int64(text : String) -> Int64? {
  if text == "" {
    return None
  }
  try Some(@string.from_str(text)) catch {
    _ => None
  } noraise {
    value => value
  }
}

///|
fn month_number(token : StringView) -> Int64? {
  match token.to_lower().to_owned() {
    "jan" => Some(1L)
    "feb" => Some(2L)
    "mar" => Some(3L)
    "apr" => Some(4L)
    "may" => Some(5L)
    "jun" => Some(6L)
    "jul" => Some(7L)
    "aug" => Some(8L)
    "sep" => Some(9L)
    "oct" => Some(10L)
    "nov" => Some(11L)
    "dec" => Some(12L)
    _ => None
  }
}

///|
/// 公历日期 → 1970-01-01 起的天数（Howard Hinnant 算法）。
fn days_from_civil(year : Int64, month : Int64, day : Int64) -> Int64 {
  let y = if month <= 2L { year - 1L } else { year }
  let era = if y >= 0L { y / 400L } else { (y - 399L) / 400L }
  let yoe = y - era * 400L
  let mp = month + (if month > 2L { -3L } else { 9L })
  let doy = (153L * mp + 2L) / 5L + day - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  era * 146097L + doe - 719468L
}

///|
/// 解析 `Expires` 日期（RFC 6265 §5.1.1 的宽松日期格式），返回毫秒时间戳。
/// 解析失败返回 `None`。
pub fn parse_expires_ms(text : String) -> Int64? {
  let raw = text.trim().to_owned()
  if raw.is_empty() {
    return None
  }
  let mut hour : Int64? = None
  let mut minute : Int64? = None
  let mut second : Int64? = None
  let mut day : Int64? = None
  let mut month : Int64? = None
  let mut year : Int64? = None
  let mut i = 0
  while i < raw.length() {
    while i < raw.length() && is_date_delimiter_at(raw, i) {
      i = i + 1
    }
    let start = i
    while i < raw.length() && !is_date_delimiter_at(raw, i) {
      i = i + 1
    }
    if start < i {
      let token = raw[start:i]
      if token.contains(":") {
        let pieces = token.split(":").collect()
        if pieces.length() == 3 && hour is None {
          let h = parse_ascii_int(pieces[0][:])
          let m = parse_ascii_int(pieces[1][:])
          let s = parse_ascii_int(pieces[2][:])
          match (h, m, s) {
            (Some(hv), Some(mv), Some(sv)) => {
              hour = Some(hv)
              minute = Some(mv)
              second = Some(sv)
            }
            _ => ()
          }
        }
      } else if month is None && month_number(token) is Some(mv) {
        month = Some(mv)
      } else if day is None &&
        token.length() <= 2 &&
        parse_ascii_int(token) is Some(dv) {
        day = Some(dv)
      } else if year is None &&
        token.length() <= 4 &&
        parse_ascii_int(token) is Some(yv) {
        year = Some(yv)
      }
    }
  }
  match (hour, minute, second, day, month, year) {
    (Some(h), Some(mi), Some(s), Some(d), Some(mo), Some(y)) => {
      let year = if y >= 70L && y <= 99L {
        y + 1900L
      } else if y >= 0L && y <= 69L {
        y + 2000L
      } else {
        y
      }
      if year < 1601L ||
        mo < 1L ||
        mo > 12L ||
        d < 1L ||
        d > 31L ||
        h > 23L ||
        mi > 59L ||
        s > 59L {
        return None
      }
      let days = days_from_civil(year, mo, d)
      Some(days * 86400000L + h * 3600000L + mi * 60000L + s * 1000L)
    }
    _ => None
  }
}

///|
fn normalize_same_site(val : String) -> String? {
  let normalized = val.to_lower()
  match normalized {
    "lax" => Some("Lax")
    "strict" => Some("Strict")
    "none" => Some("None")
    _ => {
      let trimmed = val.trim().to_owned()
      if trimmed == "" {
        None
      } else {
        Some(trimmed)
      }
    }
  }
}

///|
/// 解析一条 `Set-Cookie` 头。解析失败 / 非法值返回 `None`；过期 cookie 仍返回
/// `Cookie`（`expires_at <= now`），由 `CookieJar::store` 负责删除已有条目。
pub fn parse_set_cookie(
  header : String,
  url : CookieUrl,
  now : Int64,
) -> Cookie? {
  let raw = header.trim().to_owned()
  if raw == "" {
    return None
  }
  let (pair, attrs) : (StringView, StringView) = match raw.find(";") {
    Some(i) => (raw[:i], raw[i + 1:])
    None => (raw[:], "")
  }
  let equal = match pair.find("=") {
    Some(i) => i
    None => return None
  }
  let name = pair[:equal].trim().to_owned()
  let value_view = pair[equal + 1:].trim()
  if !valid_cookie_name(name) {
    return None
  }
  let value = if value_view.length() >= 2 &&
    value_view.has_prefix("\"") &&
    value_view.has_suffix("\"") {
    value_view[1:value_view.length() - 1].to_owned()
  } else if value_view.has_prefix("\"") {
    // 不闭合的引号值按非法处理
    return None
  } else {
    value_view.to_owned()
  }
  if !valid_cookie_value(value) {
    return None
  }
  let mut domain_attr : String? = None
  let mut path_attr : String? = None
  let mut max_age : Int64? = None
  let mut expires_ms : Int64? = None
  let mut secure = false
  let mut http_only = false
  let mut same_site : String? = None
  for part in attrs.split(";") {
    let trimmed = part.trim()
    if trimmed.is_empty() {
      continue
    }
    let (key, val) : (String, String) = match trimmed.find("=") {
      Some(i) =>
        (
          trimmed[:i].trim().to_lower().to_owned(),
          trimmed[i + 1:].trim().to_owned(),
        )
      None => (trimmed.to_lower().to_owned(), "")
    }
    match key {
      "domain" =>
        if val != "" && domain_attr is None {
          let mut d = val.to_lower()
          while d.has_prefix(".") {
            d = d[1:].to_owned()
          }
          if d.has_suffix(".") {
            d = d[:d.length() - 1].to_owned()
          }
          domain_attr = Some(d)
        }
      "path" => if val.has_prefix("/") { path_attr = Some(val) }
      "max-age" =>
        if val != "" && max_age is None {
          match parse_int64(val) {
            Some(seconds) => max_age = Some(seconds)
            None => ()
          }
        }
      "expires" =>
        if val != "" && expires_ms is None {
          expires_ms = parse_expires_ms(val)
        }
      "secure" => secure = true
      "httponly" => http_only = true
      "samesite" =>
        if val != "" && same_site is None {
          same_site = normalize_same_site(val)
        }
      _ => ()
    }
  }
  let host = url.host
  let (domain, host_only) = match domain_attr {
    None => (host, true)
    Some(d) => {
      if !valid_cookie_domain(d) {
        return None
      }
      if is_ip_literal(host) {
        if d != host {
          return None
        }
      } else if !(host == d || host.has_suffix("." + d)) {
        return None
      }
      // 拒绝裸 TLD：单标签 domain 只允许精确等于 host（如 localhost）
      if !d.contains(".") && d != host {
        return None
      }
      (d, false)
    }
  }
  let path = match path_attr {
    Some(p) => p
    None => default_path(url.path)
  }
  let expires_at : Int64? = match max_age {
    Some(seconds) =>
      if seconds <= 0L {
        Some(now - 1L)
      } else if seconds > 1_000_000_000_000L {
        Some(now + 1_000_000_000_000_000L)
      } else {
        Some(now + seconds * 1000L)
      }
    None => expires_ms
  }
  Some(
    Cookie::new(
      name,
      value,
      domain,
      path,
      expires_at~,
      secure~,
      http_only~,
      same_site~,
      host_only~,
      created_at=now,
    ),
  )
}
