///|
/// `cookies.json` 的 Json ↔ CookieJar 转换（不直接读写文件）。
///
/// 读取容错：版本不认识、根不是对象、单条畸形都只跳过并返回 warning，不抛异常。
/// 文件 IO 由 `workspace/cookie.mbt` / `cmd/mpost` 负责。

///|
fn password_field_string(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn json_bool_or(m : Map[String, Json], key : String, default : Bool) -> Bool {
  match m.get(key) {
    Some(True) => true
    Some(False) => false
    _ => default
  }
}

///|
fn json_int64_opt(m : Map[String, Json], key : String) -> Int64? {
  match m.get(key) {
    Some(Number(d, ..)) => Some(d.to_int64())
    _ => None
  }
}

///|
/// CookieJar → cookies.json 的 Json 值（按 domain / path / name 稳定排序）。
pub fn cookie_jar_to_json(jar : CookieJar) -> Json {
  let items : Array[Json] = []
  for cookie in jar.cookies() {
    let m : Map[String, Json] = Map([])
    m.set("name", Json::string(cookie.name))
    m.set("value", Json::string(cookie.value))
    m.set("domain", Json::string(cookie.domain))
    m.set("path", Json::string(cookie.path))
    m.set(
      "expires_at",
      match cookie.expires_at {
        Some(t) => Json::number(t.to_double())
        None => Json::null()
      },
    )
    m.set("secure", Json::boolean(cookie.secure))
    m.set("http_only", Json::boolean(cookie.http_only))
    m.set(
      "same_site",
      match cookie.same_site {
        Some(s) => Json::string(s)
        None => Json::null()
      },
    )
    m.set("host_only", Json::boolean(cookie.host_only))
    m.set("created_at", Json::number(cookie.created_at.to_double()))
    items.push(Json::object(m))
  }
  let root : Map[String, Json] = Map([])
  root.set("version", Json::number(cookies_json_version.to_double()))
  root.set("cookies", Json::array(items))
  Json::object(root)
}

///|
/// cookies.json 的 Json 值 → CookieJar + warnings。
pub fn cookie_jar_from_json(json : Json) -> (CookieJar, Array[String]) {
  let jar = CookieJar::new()
  let warnings : Array[String] = []
  let m = match json {
    Object(m) => m
    _ => {
      warnings.push("cookies.json: root is not an object")
      return (jar, warnings)
    }
  }
  let version = match m.get("version") {
    Some(Number(d, ..)) => d.to_int()
    _ => -1
  }
  if version != cookies_json_version {
    warnings.push(
      "cookies.json: unsupported version \{version}, ignoring all entries",
    )
    return (jar, warnings)
  }
  let items = match m.get("cookies") {
    Some(Array(items)) => items
    Some(Null) | None => []
    _ => {
      warnings.push("cookies.json: `cookies` is not an array")
      return (jar, warnings)
    }
  }
  for i, item in items {
    match item {
      Object(entry) => {
        let name = password_field_string(entry, "name").unwrap_or("")
        let value = password_field_string(entry, "value").unwrap_or("")
        let domain_raw = password_field_string(entry, "domain").unwrap_or("")
        let mut domain = domain_raw.trim().to_lower().to_owned()
        while domain.has_prefix(".") {
          domain = domain[1:].to_owned()
        }
        let path_raw = password_field_string(entry, "path").unwrap_or("/")
        let path = if path_raw.has_prefix("/") { path_raw } else { "/" }
        let expires_at = match entry.get("expires_at") {
          Some(Null) | None => None
          Some(Number(d, ..)) => Some(d.to_int64())
          _ => {
            warnings.push("cookies.json: cookie #\{i}: invalid expires_at")
            continue
          }
        }
        let same_site = match entry.get("same_site") {
          Some(Null) | None => None
          Some(String(s)) if s != "" => Some(s)
          _ => None
        }
        if !valid_cookie_name(name) ||
          !valid_cookie_value(value) ||
          !valid_cookie_domain(domain) ||
          path == "" {
          warnings.push("cookies.json: cookie #\{i}: invalid entry skipped")
          continue
        }
        let cookie = Cookie::new(
          name,
          value,
          domain,
          path,
          expires_at~,
          secure=json_bool_or(entry, "secure", false),
          http_only=json_bool_or(entry, "http_only", false),
          same_site~,
          host_only=json_bool_or(entry, "host_only", true),
          created_at=json_int64_opt(entry, "created_at").unwrap_or(0L),
        )
        if !jar.store(cookie, 0L) {
          // 过期条目/超限条目被拒绝或淘汰：不打断加载，记一条 warning 便于排查
          let expired = match cookie.expires_at {
            Some(t) => t <= 0L
            None => false
          }
          if !expired {
            warnings.push("cookies.json: cookie #\{i}: rejected or over limit")
          }
        }
      }
      _ => warnings.push("cookies.json: cookie #\{i}: not an object")
    }
  }
  (jar, warnings)
}
