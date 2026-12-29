///|
/// 逆向：`@collection.Request` → `curl` 文本。
///
/// 口径（对应 `docs/curl-import.md`）：
///
/// - `GET` 不写 `-X`，其余方法都写
/// - 内置头（`Host` / `Accept` / `Accept-Encoding` / `Content-Length` /
///   `Connection` / `User-Agent`）不输出，只输出自定义头
/// - auth：`basic` → `-u 'user:pass'`；`bearer` → `-H 'Authorization: Bearer …'`；
///   `apikey` 在 header → `-H 'key: value'`，在 query 已并入 URL
/// - body：`raw` → `-d '…'`（json 顺带补 `Content-Type`）；`urlencoded` →
///   多个 `--data-urlencode 'k=v'`；`formdata` → `-F 'k=v'` / `-F 'k=@path'`；
///   `file` → `--data-binary '@path'`；`graphql` → `-d '{"query":…}'` 并补
///   `Content-Type: application/json`（`{{var}}` 原样留在 query / variables 里）
/// - 文本一律单引号包裹，内部 `'` 转成 `'\''`
///
/// 传进来的 `Request` 最好是**未插值**的那份：`{{var}}` 原样留在命令里，
/// 复制回去改个变量就能直接跑。

///|
/// shell 单引号转义：`it's` → `'it'\''s'`。
pub fn shell_quote(text : String) -> String {
  let buf = StringBuilder()
  buf.write_char('\'')
  for ch in text {
    if ch == '\'' {
      buf.write_string("'\\''")
    } else {
      buf.write_char(ch)
    }
  }
  buf.write_char('\'')
  buf.to_string()
}

///|
/// 内置请求头：不进 curl 文本（curl 自己会补）。
fn is_builtin_header(name : String) -> Bool {
  match name.to_lower() {
    "host"
    | "accept"
    | "accept-encoding"
    | "content-length"
    | "connection"
    | "user-agent" => true
    _ => false
  }
}

///|
/// 把 `url.query` 里（`raw` 文本里还没有的）参数并进 URL。
fn url_with_query(url : @collection.Url) -> String {
  let base = url.to_string()
  let (before_frag, frag) = match base.find("#") {
    Some(index) => (base[:index].to_owned(), base[index:].to_owned())
    None => (base, "")
  }
  let parts : Array[String] = []
  match before_frag.find("?") {
    Some(index) => {
      let query_text = before_frag[index + 1:].to_owned()
      if query_text != "" {
        for piece in query_text.split("&") {
          if piece != "" {
            parts.push(piece.to_owned())
          }
        }
      }
    }
    None => ()
  }
  let head = match before_frag.find("?") {
    Some(index) => before_frag[:index].to_owned()
    None => before_frag
  }
  let mut added = false
  for param in url.query {
    if param.disabled {
      continue
    }
    let pair = param.key + "=" + param.value
    if !parts.contains(pair) {
      parts.push(pair)
      added = true
    }
  }
  if parts.is_empty() {
    head + frag
  } else if added || before_frag.contains("?") {
    head + "?" + parts.join("&") + frag
  } else {
    base
  }
}

///|
/// 给 URL 追加一个 query 参数（`apikey in query` 用）。
fn append_query_pair(url : String, key : String, value : String) -> String {
  if key.trim() == "" {
    return url
  }
  let sep = if url.contains("?") { "&" } else { "?" }
  url + sep + key + "=" + value
}

///|
/// 请求 → curl 命令文本（多行，续行用 `\`）。
pub fn curl_of(request : @collection.Request) -> String {
  let verb = request.http_method.to_upper()
  let mut url = url_with_query(request.url)
  let headers : Array[(String, String)] = []
  for header in request.headers {
    if header.disabled {
      continue
    }
    if is_builtin_header(header.key) {
      continue
    }
    headers.push((header.key, header.value))
  }
  let mut basic : (String, String)? = None
  match request.auth {
    Some(auth) =>
      match auth.type_ {
        "basic" =>
          basic = Some(
            (
              auth.params.get("username").unwrap_or(""),
              auth.params.get("password").unwrap_or(""),
            ),
          )
        "bearer" =>
          headers.push(
            (
              "Authorization",
              "Bearer " + auth.params.get("token").unwrap_or(""),
            ),
          )
        "apikey" => {
          let key = auth.params.get("key").unwrap_or("")
          let value = auth.params.get("value").unwrap_or("")
          if auth.params.get("in").unwrap_or("header") == "query" {
            url = append_query_pair(url, key, value)
          } else if key.trim() != "" {
            headers.push((key, value))
          }
        }
        _ => ()
      }
    None => ()
  }
  let lines : Array[String] = []
  let head = if verb == "GET" {
    "curl " + shell_quote(url)
  } else {
    "curl -X " + verb + " " + shell_quote(url)
  }
  lines.push(head)
  let has_content_type = headers.any(fn(h) { h.0.to_lower() == "content-type" })
  for (key, value) in headers {
    lines.push("-H " + shell_quote(key + ": " + value))
  }
  match basic {
    Some((user, password)) =>
      lines.push("-u " + shell_quote(user + ":" + password))
    None => ()
  }
  match request.body {
    Some(body) =>
      match body.mode {
        "raw" => {
          match content_type_of(body) {
            Some(ct) =>
              if !has_content_type {
                lines.push("-H " + shell_quote("Content-Type: " + ct))
              }
            None => ()
          }
          lines.push("-d " + shell_quote(body.raw.unwrap_or("")))
        }
        "urlencoded" =>
          for param in body.urlencoded {
            if param.disabled {
              continue
            }
            lines.push(
              "--data-urlencode " + shell_quote(param.key + "=" + param.value),
            )
          }
        "formdata" =>
          for param in body.formdata {
            if param.disabled {
              continue
            }
            if param.is_file() {
              lines.push(
                "-F " + shell_quote(param.key + "=@" + param.file_src()),
              )
            } else {
              lines.push("-F " + shell_quote(param.key + "=" + param.value))
            }
          }
        "file" => {
          let src = body.file_src.unwrap_or("")
          if src != "" {
            lines.push("--data-binary " + shell_quote("@" + src))
          }
        }
        "graphql" =>
          match body.graphql_body_json() {
            Some(json) => {
              if !has_content_type {
                lines.push(
                  "-H " + shell_quote("Content-Type: application/json"),
                )
              }
              lines.push("-d " + shell_quote(json))
            }
            None => ()
          }
        _ => ()
      }
    None => ()
  }
  if lines.length() == 1 {
    return lines[0]
  }
  let out = StringBuilder()
  for i, line in lines {
    if i > 0 {
      out.write_string(" \\\n  ")
    }
    out.write_string(line)
  }
  out.to_string()
}

///|
/// `raw` body 对应的 `Content-Type`（`raw_language` 优先，其次按内容推断）。
fn content_type_of(body : @collection.Body) -> String? {
  match body.raw_language {
    Some("json") => Some("application/json")
    Some("xml") => Some("application/xml")
    Some("html") => Some("text/html")
    Some("text") => Some("text/plain")
    _ => {
      let text = body.raw.unwrap_or("").trim()
      if text != "" &&
        (text.has_prefix("{") || text.has_prefix("[")) &&
        is_json_text(text.to_owned()) {
        Some("application/json")
      } else if text != "" && text.has_prefix("<") && text.has_suffix(">") {
        let lower = text.to_lower()
        if !lower.has_prefix("<!doctype html") && !lower.has_prefix("<html") {
          Some("application/xml")
        } else {
          None
        }
      } else {
        None
      }
    }
  }
}
