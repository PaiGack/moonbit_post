///|
/// URL 解析：`scheme://[user[:pass]@]host[:port]/path?query#hash`。
///
/// - `path` 存已编码形式（`/` 保留为分隔符），其它非 unreserved 字节百分号编码
/// - `query` 存解码后的键值对，拼回请求目标时再编码
/// - 不写 scheme 时按 `http` 处理（Postman 里常见 `example.com/get`）
/// - `ws` / `wss` 也算合法 scheme（WebSocket，见 `websocket.mbt`）

///|

///|
pub struct QueryParam {
  key : String
  value : String
}

///|
pub struct HttpUrl {
  scheme : String
  /// 小写；IPv6 不含方括号
  host : String
  port : UInt16
  /// 调用方是否显式写了端口（`Host` 头据此决定带不带 `:port`）
  port_explicit : Bool
  /// 已编码，以 `/` 开头
  path : String
  query : Array[QueryParam]
  username : String?
  password : String?
  fragment : String?
}

///|
/// 组件级百分号编码（RFC 3986 unreserved 之外全编码）。
pub fn percent_encode(text : StringView) -> String {
  @percent.encode(text)
}

///|
/// 百分号解码；遇到坏的 `%` 序列时尽量保留原文，不抛错。
pub fn percent_decode(text : StringView) -> String {
  @percent.decode_lossy(text)
}

///|
fn write_percent_byte(b : Byte, out : StringBuilder) -> Unit {
  let digits = "0123456789ABCDEF"
  let n = b.to_int()
  out.write_char('%')
  out.write_char(digits.at((n >> 4) & 0xF).to_char().unwrap())
  out.write_char(digits.at(n & 0xF).to_char().unwrap())
}

///|
/// 路径编码：保留 `/` 作为分隔符与已是 `%XX` 的合法转义，其余非 unreserved
/// 字节百分号编码。保留合法 `%XX` 让 `parse(to_string(u))` 幂等，也不会把
/// 用户写的 `/a%20b` 二次编码成 `/a%2520b`；落单的 `%` 仍编码成 `%25`。
pub fn encode_path(path : StringView) -> String {
  let bytes = @utf8.encode(path)
  let out = StringBuilder()
  let mut i = 0
  while i < bytes.length() {
    let b = bytes[i]
    if b == b'%' &&
      i + 2 < bytes.length() &&
      is_hex_byte(bytes[i + 1]) &&
      is_hex_byte(bytes[i + 2]) {
      out.write_char('%')
      out.write_char(bytes[i + 1].to_char())
      out.write_char(bytes[i + 2].to_char())
      i = i + 3
      continue
    }
    let n = b.to_int()
    let alpha = (n >= 'A'.to_int() && n <= 'Z'.to_int()) ||
      (n >= 'a'.to_int() && n <= 'z'.to_int())
    let digit = n >= '0'.to_int() && n <= '9'.to_int()
    let punctuation = n == '/'.to_int() ||
      n == '-'.to_int() ||
      n == '.'.to_int() ||
      n == '_'.to_int() ||
      n == '~'.to_int()
    let keep = alpha || digit || punctuation
    if keep {
      out.write_char(b.to_char())
    } else {
      write_percent_byte(b, out)
    }
    i = i + 1
  }
  out.to_string()
}

///|
fn is_hex_byte(b : Byte) -> Bool {
  let n = b.to_int()
  (n >= 48 && n <= 57) || (n >= 65 && n <= 70) || (n >= 97 && n <= 102)
}

///|
/// 查询串里 `+` 等价于空格，先换掉再百分号解码。
fn decode_query_component(text : StringView) -> String {
  let buf = StringBuilder()
  for i in 0..<text.length() {
    match text.at(i).to_char() {
      Some('+') => buf.write_char(' ')
      Some(c) => buf.write_char(c)
      None => ()
    }
  }
  @percent.decode_lossy(buf.to_string())
}

///|
fn parse_query(text : StringView) -> Array[QueryParam] {
  let out : Array[QueryParam] = []
  for part in text.split("&") {
    if part.is_empty() {
      continue
    }
    match part.find("=") {
      Some(i) =>
        out.push({
          key: decode_query_component(part[:i]),
          value: decode_query_component(part[i + 1:]),
        })
      None => out.push({ key: decode_query_component(part), value: "", })
    }
  }
  out
}

///|
/// 拆 `host[:port]`，支持 `[::1]:8080` 形式。
fn split_host_port(
  hostport : StringView,
) -> (StringView, StringView?) raise HttpError {
  if hostport.has_prefix("[") {
    match hostport.find("]") {
      Some(i) => {
        let host = hostport[1:i]
        let after = hostport[i + 1:]
        if after.is_empty() {
          (host, None)
        } else if after.has_prefix(":") {
          (host, Some(after[1:]))
        } else {
          raise InvalidUrl("unexpected characters after IPv6 host")
        }
      }
      None => raise InvalidUrl("unterminated IPv6 host")
    }
  } else {
    match hostport.rev_find(":") {
      Some(i) => (hostport[:i], Some(hostport[i + 1:]))
      None => (hostport, None)
    }
  }
}

///|
fn is_valid_host(host : String) -> Bool {
  if host.is_empty() {
    return false
  }
  for ch in host {
    let code = ch.to_int()
    if code <= 32 || code >= 127 {
      return false
    }
  }
  true
}

///|
fn is_ascii_digits(text : StringView) -> Bool {
  if text.is_empty() {
    return false
  }
  for ch in text {
    if ch < '0' || ch > '9' {
      return false
    }
  }
  true
}

///|
pub fn HttpUrl::parse(raw : StringView) -> HttpUrl raise HttpError {
  let text = raw.trim()
  if text.is_empty() {
    raise InvalidUrl("empty url")
  }
  for ch in text {
    if ch == '\r' || ch == '\n' || ch == '\u{0}' {
      raise InvalidUrl("control character in url")
    }
  }
  // 去掉 fragment
  let (body, fragment) = match text.find("#") {
    Some(i) => (text[:i], Some(text[i + 1:].to_owned()))
    None => (text, None)
  }
  let (scheme, rest) = match body.find("://") {
    Some(i) => (body[:i].to_lower().to_owned(), body[i + 3:])
    None => ("http", body)
  }
  if scheme != "http" && scheme != "https" && scheme != "ws" && scheme != "wss" {
    raise UnsupportedScheme(scheme)
  }
  // authority 到第一个 `/` 或 `?` 为止
  let (authority, path_query) : (StringView, StringView) = match
    rest.find("/") {
    Some(i) => (rest[:i], rest[i:])
    None =>
      match rest.find("?") {
        Some(i) => (rest[:i], rest[i:])
        None => (rest, "")
      }
  }
  let (userinfo, hostport) = match authority.rev_find("@") {
    Some(i) => (Some(authority[:i]), authority[i + 1:])
    None => (None, authority)
  }
  let (host_raw, port_text) = split_host_port(hostport)
  let host = host_raw.to_owned().to_lower()
  if host.is_empty() {
    raise InvalidUrl("missing host")
  }
  if !is_valid_host(host) {
    raise InvalidUrl("invalid host: " + host)
  }
  let default_port : UInt16 = if scheme == "https" || scheme == "wss" {
    443
  } else {
    80
  }
  let (port, port_explicit) = match port_text {
    None => (default_port, false)
    Some(pt) => {
      let pt_trimmed = pt.trim()
      if !is_ascii_digits(pt_trimmed) {
        raise InvalidUrl("bad port: " + pt.to_owned())
      }
      let n = @string.parse_int(pt_trimmed, radix=10) catch {
        _ => raise InvalidUrl("bad port: " + pt.to_owned())
      }
      if n <= 0 || n > 65535 {
        raise InvalidUrl("port out of range: " + n.to_string())
      }
      (n.to_uint16(), true)
    }
  }
  let (username, password) = match userinfo {
    None => (None, None)
    Some(info) =>
      match info.find(":") {
        Some(i) =>
          (
            Some(decode_query_component(info[:i])),
            Some(decode_query_component(info[i + 1:])),
          )
        None => (Some(decode_query_component(info)), None)
      }
  }
  let (path_raw, query_text) : (StringView, StringView?) = match
    path_query.find("?") {
    Some(i) => (path_query[:i], Some(path_query[i + 1:]))
    None => (path_query, None)
  }
  let path = if path_raw.is_empty() { "/" } else { encode_path(path_raw) }
  let query = match query_text {
    Some(q) => parse_query(q)
    None => []
  }
  {
    scheme,
    host,
    port,
    port_explicit,
    path,
    query,
    username,
    password,
    fragment,
  }
}

///|
/// 从 collection 的 `Url`（可能只有结构化字段、没有 `raw`）建 HTTP URL。
pub fn HttpUrl::from_collection(
  url : @collection.Url,
) -> HttpUrl raise HttpError {
  let raw = if url.raw != "" { url.raw } else { url.to_string() }
  HttpUrl::parse(raw)
}

///|
pub fn HttpUrl::default_port(self : HttpUrl) -> UInt16 {
  if self.scheme == "https" || self.scheme == "wss" {
    443
  } else {
    80
  }
}

///|
pub fn HttpUrl::is_tls(self : HttpUrl) -> Bool {
  self.scheme == "https" || self.scheme == "wss"
}

///|
/// 是不是 WebSocket 地址（`ws://` / `wss://`）。
pub fn HttpUrl::is_ws(self : HttpUrl) -> Bool {
  self.scheme == "ws" || self.scheme == "wss"
}

///|
/// 请求行里的目标：`/path?k=v&...`（query 重新编码）。
pub fn HttpUrl::request_target(self : HttpUrl) -> String {
  let buf = StringBuilder()
  buf.write_string(self.path)
  if self.query.length() > 0 {
    buf.write_char('?')
    for i, q in self.query {
      if i > 0 {
        buf.write_char('&')
      }
      buf.write_string(percent_encode(q.key[:]))
      buf.write_char('=')
      buf.write_string(percent_encode(q.value[:]))
    }
  }
  buf.to_string()
}

///|
/// `Host` 头的值：非默认端口要带上 `:port`；IPv6 加方括号。
pub fn HttpUrl::host_header(self : HttpUrl) -> String {
  let host_part = if self.host.contains(":") {
    "[" + self.host + "]"
  } else {
    self.host
  }
  if self.port != self.default_port() {
    host_part + ":" + self.port.to_int().to_string()
  } else {
    host_part
  }
}

///|
/// 按 RFC 3986（常用子集）把重定向 `Location` 解析成绝对 `HttpUrl`。
pub fn HttpUrl::resolve(
  self : HttpUrl,
  location : StringView,
) -> HttpUrl raise HttpError {
  let loc = location.trim()
  if loc.is_empty() {
    raise InvalidUrl("empty redirect location")
  }
  if loc.has_prefix("//") {
    return HttpUrl::parse(self.scheme + ":" + loc.to_owned())
  }
  match loc.find("://") {
    Some(_) => return HttpUrl::parse(loc)
    None => ()
  }
  let base = self.scheme + "://" + self.host_header()
  if loc.has_prefix("/") {
    return HttpUrl::parse(base + loc.to_owned())
  }
  if loc.has_prefix("?") {
    return HttpUrl::parse(base + self.path + loc.to_owned())
  }
  if loc.has_prefix("#") {
    return HttpUrl::parse(self.to_string() + loc.to_owned())
  }
  // 相对路径：拼在当前路径最后一个 `/` 之后
  let dir = match self.path.rev_find("/") {
    Some(i) => self.path[:i + 1].to_owned()
    None => "/"
  }
  HttpUrl::parse(base + dir + loc.to_owned())
}

///|
/// 还原成可读的完整 URL（不含 userinfo 密码）。
pub fn HttpUrl::to_string(self : HttpUrl) -> String {
  let buf = StringBuilder()
  buf.write_string(self.scheme)
  buf.write_string("://")
  buf.write_string(self.host_header())
  buf.write_string(self.path)
  if self.query.length() > 0 {
    buf.write_char('?')
    for i, q in self.query {
      if i > 0 {
        buf.write_char('&')
      }
      buf.write_string(percent_encode(q.key[:]))
      buf.write_char('=')
      buf.write_string(percent_encode(q.value[:]))
    }
  }
  buf.to_string()
}
