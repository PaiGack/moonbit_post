///|
/// CookieJar：内存 Cookie 存储、匹配、限额与 `Cookie` 头生成。
///
/// 所有修改方法同步完成（内部不 await），可在协作式异步任务间共享同一实例。

///|
#derive(Debug)
pub struct CookieJar {
  mut entries : Array[Cookie]
  /// CLI `--cookie name=value` 等场景的额外 Cookie 文本（每请求附加，不持久化）
  mut extra_header : String?
}

///|
pub fn CookieJar::new() -> CookieJar {
  { entries: [], extra_header: None, }
}

///|
pub fn CookieJar::from_cookies(cookies : Array[Cookie]) -> CookieJar {
  let jar = CookieJar::new()
  for cookie in cookies {
    jar.store_unchecked(cookie)
  }
  jar
}

///|
/// 把 jar 里的额外 Cookie 文本（CLI 种子）换成 `value`；`None` 表示不带。
pub fn CookieJar::set_extra_header(self : CookieJar, value : String?) -> Unit {
  self.extra_header = match value {
    Some(text) => {
      let trimmed = text.trim().to_owned()
      if trimmed == "" {
        None
      } else {
        Some(trimmed)
      }
    }
    None => None
  }
}

///|
pub fn CookieJar::get_extra_header(self : CookieJar) -> String? {
  self.extra_header
}

///|
/// jar 里 Cookie 的快照（按 domain / path / name 排序，便于展示与稳定落盘）。
pub fn CookieJar::cookies(self : CookieJar) -> Array[Cookie] {
  let out = self.entries.copy()
  out.sort_by(compare_cookie_display)
  out
}

///|
pub fn CookieJar::length(self : CookieJar) -> Int32 {
  self.entries.length()
}

///|
pub fn CookieJar::is_empty(self : CookieJar) -> Bool {
  self.entries.is_empty()
}

///|
/// 清空全部 Cookie（以及 CLI 额外头）。
pub fn CookieJar::clear(self : CookieJar) -> Unit {
  self.entries = []
  self.extra_header = None
}

///|
/// 清理已过期条目，返回删除数量。
pub fn CookieJar::prune_expired(self : CookieJar, now : Int64) -> Int32 {
  let kept : Array[Cookie] = []
  let mut removed = 0
  for cookie in self.entries {
    let expired = match cookie.expires_at {
      Some(expires) => expires <= now
      None => false
    }
    if expired {
      removed = removed + 1
    } else {
      kept.push(cookie)
    }
  }
  if removed > 0 {
    self.entries = kept
  }
  removed
}

///|
fn same_key(
  a_name : String,
  a_domain : String,
  a_path : String,
  b : Cookie,
) -> Bool {
  a_name == b.name && a_domain == b.domain && a_path == b.path
}

///|
fn CookieJar::index_of(
  self : CookieJar,
  name : String,
  domain : String,
  path : String,
) -> Int32? {
  for i, cookie in self.entries {
    if same_key(name, domain, path, cookie) {
      return Some(i)
    }
  }
  None
}

///|
/// 删除同名同 domain/path 的条目；存在并删除返回 `true`。
pub fn CookieJar::remove(
  self : CookieJar,
  name : String,
  domain : String,
  path : String,
) -> Bool {
  match self.index_of(name, domain, path) {
    Some(index) => {
      ignore(self.entries.remove(index))
      true
    }
    None => false
  }
}

///|
fn cookie_size_ok(cookie : Cookie) -> Bool {
  let same_site_len = match cookie.same_site {
    Some(s) => utf8_len(s)
    None => 0
  }
  let size = utf8_len(cookie.name) +
    utf8_len(cookie.value) +
    utf8_len(cookie.domain) +
    utf8_len(cookie.path) +
    same_site_len +
    64
  size <= max_cookie_bytes
}

///|
fn CookieJar::oldest_index_in_domain(
  self : CookieJar,
  domain : String,
) -> Int32? {
  let mut best : Int32? = None
  for i, cookie in self.entries {
    if cookie.domain != domain {
      continue
    }
    match best {
      None => best = Some(i)
      Some(best_index) =>
        if cookie.created_at < self.entries[best_index].created_at {
          best = Some(i)
        }
    }
  }
  best
}

///|
fn CookieJar::oldest_index(self : CookieJar) -> Int32? {
  let mut best : Int32? = None
  for i, cookie in self.entries {
    match best {
      None => best = Some(i)
      Some(best_index) =>
        if cookie.created_at < self.entries[best_index].created_at {
          best = Some(i)
        }
    }
  }
  best
}

///|
fn count_in_domain(self : CookieJar, domain : String) -> Int32 {
  let mut count = 0
  for cookie in self.entries {
    if cookie.domain == domain {
      count = count + 1
    }
  }
  count
}

///|
/// 不做限额/过期检查的直接追加（仅 `from_cookies` 内部用，保持原样）。
fn CookieJar::store_unchecked(self : CookieJar, cookie : Cookie) -> Unit {
  match self.index_of(cookie.name, cookie.domain, cookie.path) {
    Some(index) => self.entries[index] = cookie
    None => self.entries.push(cookie)
  }
}

///|
/// 写入一条 Cookie。已过期（`expires_at <= now`）则删除已有同名同 domain/path 条目并
/// 返回 `false`；超过单条大小上限拒绝；同域/总量超限先淘汰最旧条目；替换已有条目时
/// 继承旧 `created_at`。
pub fn CookieJar::store(self : CookieJar, cookie : Cookie, now : Int64) -> Bool {
  ignore(self.prune_expired(now))
  let expired = match cookie.expires_at {
    Some(expires) => expires <= now
    None => false
  }
  let existing = self.index_of(cookie.name, cookie.domain, cookie.path)
  if expired {
    match existing {
      Some(index) => ignore(self.entries.remove(index))
      None => ()
    }
    return false
  }
  if !cookie_size_ok(cookie) {
    return false
  }
  match existing {
    Some(index) => {
      let old = self.entries[index]
      self.entries[index] = Cookie::new(
        cookie.name,
        cookie.value,
        cookie.domain,
        cookie.path,
        expires_at=cookie.expires_at,
        secure=cookie.secure,
        http_only=cookie.http_only,
        same_site=cookie.same_site,
        host_only=cookie.host_only,
        created_at=old.created_at,
      )
      return true
    }
    None => ()
  }
  while count_in_domain(self, cookie.domain) >= max_cookies_per_domain {
    match self.oldest_index_in_domain(cookie.domain) {
      Some(index) => ignore(self.entries.remove(index))
      None => break
    }
  }
  while self.entries.length() >= max_cookies_total {
    match self.oldest_index() {
      Some(index) => ignore(self.entries.remove(index))
      None => break
    }
  }
  self.entries.push(cookie)
  true
}

///|
fn compare_cookie_display(a : Cookie, b : Cookie) -> Int32 {
  if a.domain != b.domain {
    return if a.domain < b.domain { -1 } else { 1 }
  }
  if a.path != b.path {
    return if a.path < b.path { -1 } else { 1 }
  }
  if a.name != b.name {
    return if a.name < b.name { -1 } else { 1 }
  }
  if a.created_at != b.created_at {
    return if a.created_at < b.created_at { -1 } else { 1 }
  }
  0
}

///|
fn compare_cookie_header(a : Cookie, b : Cookie) -> Int32 {
  let al = a.path.length()
  let bl = b.path.length()
  if al != bl {
    return if al > bl { -1 } else { 1 }
  }
  if a.created_at != b.created_at {
    return if a.created_at < b.created_at { -1 } else { 1 }
  }
  if a.name != b.name {
    return if a.name < b.name { -1 } else { 1 }
  }
  0
}

///|
fn domain_matches(host : String, cookie : Cookie) -> Bool {
  let h = host.to_lower()
  let d = cookie.domain.to_lower()
  if is_ip_literal(h) || cookie.host_only {
    return h == d
  }
  h == d || h.has_suffix("." + d)
}

///|
fn path_matches(request_path : String, cookie_path : String) -> Bool {
  if cookie_path == "" {
    return false
  }
  if request_path == cookie_path {
    return true
  }
  if !request_path.has_prefix(cookie_path) {
    return false
  }
  if cookie_path.has_suffix("/") {
    return true
  }
  if request_path.length() <= cookie_path.length() {
    return false
  }
  match request_path.code_unit_at(cookie_path.length()).to_char() {
    Some(ch) => ch == '/'
    None => false
  }
}

///|
fn cookie_matches_url(cookie : Cookie, url : CookieUrl) -> Bool {
  if cookie.secure && !url.is_secure() {
    return false
  }
  domain_matches(url.host, cookie) && path_matches(url.path, cookie.path)
}

///|
/// 按 URL 匹配合法且未过期的 Cookie（长 path 优先，其次创建时间早的优先）。
pub fn CookieJar::cookies_for(
  self : CookieJar,
  url : CookieUrl,
  now : Int64,
) -> Array[Cookie] {
  ignore(self.prune_expired(now))
  let out : Array[Cookie] = []
  for cookie in self.entries {
    if cookie_matches_url(cookie, url) {
      out.push(cookie)
    }
  }
  out.sort_by(compare_cookie_header)
  out
}

///|
/// 生成请求用的 `Cookie` 头值；没有匹配也没有额外头时返回 `None`。
/// 总长度超过 `max_cookie_header_bytes` 时按优先级跳过放不下的条目。
pub fn CookieJar::header_value(
  self : CookieJar,
  url : CookieUrl,
  now : Int64,
) -> String? {
  let buf = StringBuilder()
  let mut bytes = 0
  match self.extra_header {
    Some(extra) =>
      if extra != "" && utf8_len(extra) <= max_cookie_header_bytes {
        buf.write_string(extra)
        bytes = bytes + utf8_len(extra)
      }
    None => ()
  }
  let matching = self.cookies_for(url, now)
  for cookie in matching {
    let pair = cookie.name + "=" + cookie.value
    let sep_len = if bytes == 0 { 0 } else { 2 }
    let pair_len = utf8_len(pair)
    if bytes + sep_len + pair_len > max_cookie_header_bytes {
      continue
    }
    if sep_len > 0 {
      buf.write_string("; ")
    }
    buf.write_string(pair)
    bytes = bytes + sep_len + pair_len
  }
  if buf.is_empty() {
    None
  } else {
    Some(buf.to_string())
  }
}
