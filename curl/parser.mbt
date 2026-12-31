///|
/// curl 参数 → `@collection.Collection`。
///
/// 映射口径（对应 `docs/import.md` 的 curl 映射表）：
///
/// - 位置参数 / `--url` → URL；缺 scheme 补 `http://`；query 拆进 `url.query`
/// - `-X` / `--request` 显式优先；否则有 `-I`/`--head` → HEAD，有 body → POST，否则 GET
/// - `-H`/`--header`、`-b`/`--cookie`（合并成 `Cookie`）、`-A`、`-e`
/// - `-u`/`--user` → basic auth
/// - `-d`/`--data*`、`--data-urlencode`、`-F`/`--form`、`-G`/`--get`
/// - `-s`/`-v`/`-k`/`-L`/`--compressed` 等无害 flag 忽略；带参 flag 吃掉参数

///|
/// 请求里攒着的 body 原始材料：最后统一决定走 raw / urlencoded / formdata。
priv struct BodySpec {
  raw_parts : Array[String]
  urlencode_parts : Array[String]
  form_parts : Array[String]
  mut binary_src : String?
}

///|
fn BodySpec::new() -> BodySpec {
  { raw_parts: [], urlencode_parts: [], form_parts: [], binary_src: None, }
}

///|
fn BodySpec::is_empty(self : BodySpec) -> Bool {
  self.raw_parts.is_empty() &&
  self.urlencode_parts.is_empty() &&
  self.form_parts.is_empty() &&
  self.binary_src is None
}

///|
/// 无参 flag：直接跳过。
fn is_noarg_flag(flag : String) -> Bool {
  match flag {
    "-s"
    | "--silent"
    | "-v"
    | "--verbose"
    | "-k"
    | "--insecure"
    | "-L"
    | "--location"
    | "-i"
    | "--include"
    | "-I"
    | "--head"
    | "--compressed"
    | "--http1.0"
    | "--http1.1"
    | "--http2"
    | "--http2-prior-knowledge"
    | "--http3"
    | "-f"
    | "--fail"
    | "--fail-with-body"
    | "--globoff"
    | "-g"
    | "-N"
    | "--no-buffer"
    | "-#"
    | "--progress-bar"
    | "--no-progress-meter"
    | "-S"
    | "--show-error"
    | "--path-as-is"
    | "--tlsv1.2"
    | "--tlsv1.3"
    | "--ipv4"
    | "-4"
    | "--ipv6"
    | "-6"
    | "--raw"
    | "-J"
    | "--remote-header-name"
    | "-O"
    | "--remote-name"
    | "--ssl"
    | "--sslv2"
    | "--sslv3"
    | "-q"
    | "--disable"
    | "--location-trusted"
    | "--no-keepalive"
    | "--keepalive"
    | "--next"
    | "-:" => true
    _ => false
  }
}

///|
/// 已映射的带参 flag（值会被解析进模型）。
fn is_mapped_flag(flag : String) -> Bool {
  match flag {
    "-X"
    | "--request"
    | "--url"
    | "-H"
    | "--header"
    | "-b"
    | "--cookie"
    | "-A"
    | "--user-agent"
    | "-e"
    | "--referer"
    | "-u"
    | "--user"
    | "-d"
    | "--data"
    | "--data-raw"
    | "--data-ascii"
    | "--data-binary"
    | "--json"
    | "--data-urlencode"
    | "-F"
    | "--form"
    | "--form-string" => true
    _ => false
  }
}

///|
/// 不映射但带参的 flag（输出到文件、超时、代理、证书……）：只把它的参数吃掉，
/// 免得参数被当成 URL。未知 flag 不吃参数，交给后面的词法/位置参数逻辑。
fn is_ignored_with_argument(flag : String) -> Bool {
  match flag {
    "-o"
    | "--output"
    | "--connect-timeout"
    | "-m"
    | "--max-time"
    | "--retry"
    | "--retry-delay"
    | "--retry-max-time"
    | "--resolve"
    | "--cacert"
    | "--capath"
    | "--cert"
    | "-E"
    | "--key"
    | "--pass"
    | "--proxy"
    | "-x"
    | "--proxy-user"
    | "-U"
    | "--interface"
    | "--limit-rate"
    | "--max-redirs"
    | "--max-filesize"
    | "--write-out"
    | "-w"
    | "--dump-header"
    | "-D"
    | "--trace"
    | "--trace-ascii"
    | "--stderr"
    | "--unix-socket"
    | "--socks5"
    | "--socks5-hostname"
    | "--ciphers"
    | "--cert-type"
    | "--key-type"
    | "--tls-max"
    | "--expect100-timeout"
    | "--keepalive-time"
    | "--speed-limit"
    | "-Y"
    | "--speed-time"
    | "-y"
    | "--connect-to"
    | "--oauth2-bearer"
    | "--aws-sigv4"
    | "--variable"
    | "--url-query"
    | "-c"
    | "--cookie-jar" => true
    _ => false
  }
}

///|
/// 这个 flag 后面是否紧跟一个值（连写形态 `-XPOST` / `--url=...` 的值在词里）。
fn takes_argument(flag : String) -> Bool {
  is_mapped_flag(flag) || is_ignored_with_argument(flag)
}

///|
/// 拆 `url` 成 collection 要的形态：
/// - 有 query 时把 `raw` 里的 query 裁掉，query 写进 `url.query`
/// - `host` / `protocol` / `port` / `path` 同步拆出来，纯 JSON 后端无 `raw` 时也能用
fn build_url(input : String) -> @collection.Url raise CurlError {
  let text = input.trim().to_owned()
  if text == "" {
    raise MissingUrl
  }
  // `{{var}}` 开头的（`{{baseUrl}}/login`）本来就是完整 URL 前缀，不补 scheme
  let with_scheme = if has_scheme(text) || text.has_prefix("{{") {
    text
  } else {
    "http://" + text
  }
  let (base, frag) = match with_scheme.find("#") {
    Some(index) =>
      (with_scheme[:index].to_owned(), with_scheme[index:].to_owned())
    None => (with_scheme, "")
  }
  let (prefix, query_text) = match base.find("?") {
    Some(index) => (base[:index].to_owned(), base[index + 1:].to_owned())
    None => (base, "")
  }
  let raw = if frag == "" { prefix } else { prefix + frag }
  let query : Array[@collection.Param] = []
  if query_text != "" {
    for piece in query_text.split("&") {
      if piece == "" {
        continue
      }
      match piece.find("=") {
        Some(eq) =>
          query.push(
            @collection.Param::make(
              piece[:eq].to_owned(),
              piece[eq + 1:].to_owned(),
            ),
          )
        None => query.push(@collection.Param::make(piece.to_owned(), ""))
      }
    }
  }
  let (protocol, rest) = split_scheme(raw)
  let (authority, path) = match rest.find("/") {
    Some(index) => (rest[:index].to_owned(), rest[index:].to_owned())
    None => (rest, "")
  }
  let (host, port) = match authority.rev_find(":") {
    Some(index) if !authority[index + 1:].contains("}") =>
      (authority[:index].to_owned(), authority[index + 1:].to_owned())
    _ => (authority, "")
  }
  let segments : Array[String] = []
  for piece in path.split("/") {
    if piece != "" {
      segments.push(piece.to_owned())
    }
  }
  @collection.Url::make(raw, protocol~, host~, port~, path=segments, query~)
}

///|
fn has_scheme(text : String) -> Bool {
  match text.find("://") {
    Some(index) => {
      if index == 0 {
        return false
      }
      for i = 0; i < index; i = i + 1 {
        let c = text.code_unit_at(i).to_char()
        match c {
          Some(ch) if (ch >= 'a' && ch <= 'z') ||
            (ch >= 'A' && ch <= 'Z') ||
            (ch >= '0' && ch <= '9') ||
            ch == '+' ||
            ch == '-' ||
            ch == '.' => ()
          Some(_) => return false
          None => return false
        }
      }
      true
    }
    None => false
  }
}

///|
fn split_scheme(raw : String) -> (String, String) {
  match raw.find("://") {
    Some(index) => (raw[:index].to_owned(), raw[index + 3:].to_owned())
    None => ("", raw)
  }
}

///|
/// `host:port/path` 的请求名：`<METHOD> <path>`，没路径就 `<METHOD> <host>`。
fn request_name(http_method : String, url : @collection.Url) -> String {
  let verb = http_method.to_upper()
  // `path` 分段里首个元素可能是空串（`/hello` → ["", "hello"]），拼回去要去重
  let segments : Array[String] = []
  for piece in url.path {
    if piece != "" {
      segments.push(piece)
    }
  }
  if !segments.is_empty() {
    return verb + " /" + segments.join("/")
  }
  if url.host != "" {
    return verb + " " + url.host
  }
  verb
}

///|
/// 一条 curl 命令的词列表 → 一条 `@collection.Item`。
priv struct CmdSpec {
  mut http_method : String?
  mut url : String?
  headers : Array[(String, String)]
  body : BodySpec
  mut auth : (String, String)?
  mut use_get : Bool
  mut head : Bool
  mut content_type : String?
  cookie_file_paths : Array[String]
}

///|
fn CmdSpec::new() -> CmdSpec {
  {
    http_method: None,
    url: None,
    headers: [],
    body: BodySpec::new(),
    auth: None,
    use_get: false,
    head: false,
    content_type: None,
    cookie_file_paths: [],
  }
}

///|
/// 多条 `Cookie` 来源（`-b` / `-H 'Cookie: ...'`）按出现顺序用 `; ` 合并成一条。
fn append_cookie(spec : CmdSpec, value : String) -> Unit {
  for i, pair in spec.headers {
    if pair.0.to_lower() == "cookie" {
      spec.headers[i] = ("Cookie", pair.1 + "; " + value)
      return
    }
  }
  spec.headers.push(("Cookie", value))
}

///|
/// 拆 `name=value` / `name=@path` / `name=<path` 这类表单字段。
fn parse_form_field(raw : String) -> (@collection.Param, Bool) raise CurlError {
  let text = raw
  let mut name_end = -1
  for i = 0; i < text.length(); i = i + 1 {
    if text.code_unit_at(i) == '=' {
      name_end = i
      break
    }
  }
  if name_end < 0 {
    raise Syntax("malformed --form field: " + text)
  }
  let key = text[:name_end].to_owned()
  let rest = text[name_end + 1:].to_owned()
  if rest.has_prefix("@") || rest.has_prefix("<") {
    let mut src = rest[1:].to_owned()
    // `@file;type=image/png` 尾部的参数丢掉，只留路径
    match src.find(";") {
      Some(index) => src = src[:index].to_owned()
      None => ()
    }
    (@collection.Param::make_file(key, src), true)
  } else {
    (@collection.Param::make(key, rest), false)
  }
}

///|
/// 从词列表解析出一条请求（调用方保证 `words[0] == "curl"`）。
fn parse_command(
  words : Array[String],
  cookie_files : Map[String, String],
) -> @collection.Item raise CurlError {
  let spec = CmdSpec::new()
  let mut i = 1
  while i < words.length() {
    let word = words[i]
    // `-XPOST` / `-H'a: b'` 这种连写：拆成 flag + 内联值
    let (flag, inline) = split_flag(word)
    if flag == "" {
      // 位置参数：第一条当 URL，其余忽略（`curl url extra` 不算错）
      if spec.url is None {
        spec.url = Some(word)
      }
      i = i + 1
      continue
    }
    let value : String = match inline {
      Some(v) => v
      None =>
        if takes_argument(flag) {
          if i + 1 >= words.length() {
            raise MissingArgument(flag)
          }
          i = i + 1
          words[i]
        } else {
          ""
        }
    }
    match flag {
      "-X" | "--request" => spec.http_method = Some(value.to_upper())
      "--url" => spec.url = Some(value)
      "-H" | "--header" =>
        match value.find(":") {
          Some(index) => {
            let key = value[:index].trim().to_owned()
            let header_value = value[index + 1:].trim().to_owned()
            if key != "" {
              if key.to_lower() == "cookie" {
                append_cookie(spec, header_value)
              } else {
                if key.to_lower() == "content-type" {
                  spec.content_type = Some(header_value.to_lower())
                }
                spec.headers.push((key, header_value))
              }
            }
          }
          None => ()
        }
      "-b" | "--cookie" =>
        if value.contains("=") {
          append_cookie(spec, value)
        } else {
          spec.cookie_file_paths.push(value)
        }
      "-A" | "--user-agent" => spec.headers.push(("User-Agent", value))
      "-e" | "--referer" => spec.headers.push(("Referer", value))
      "-u" | "--user" =>
        match value.find(":") {
          Some(index) =>
            spec.auth = Some(
              (value[:index].to_owned(), value[index + 1:].to_owned()),
            )
          None => spec.auth = Some((value, ""))
        }
      "--data-binary" =>
        // `--data-binary @file`：按文件 body 处理
        if value.has_prefix("@") {
          spec.body.binary_src = Some(value[1:].to_owned())
        } else {
          spec.body.raw_parts.push(value)
        }
      "--json" => {
        spec.content_type = Some("application/json")
        spec.body.raw_parts.push(value)
      }
      "-d" | "--data" | "--data-raw" | "--data-ascii" =>
        spec.body.raw_parts.push(value)
      "--data-urlencode" => spec.body.urlencode_parts.push(value)
      "-F" | "--form" | "--form-string" => spec.body.form_parts.push(value)
      "-G" | "--get" => spec.use_get = true
      "-I" | "--head" => spec.head = true
      "--no-head" => spec.head = false
      // 其余 flag（无害的控制开关、只吃参数的、完全不认识的）都不影响模型
      _ => ()
    }
    i = i + 1
  }
  let url_text = match spec.url {
    Some(u) => u
    None => raise MissingUrl
  }
  let url = build_url(url_text)
  // `-b <文件>`：从预加载的 Netscape cookies.txt 展开为按目标 URL 匹配的 Cookie 头。
  for cookie_file in spec.cookie_file_paths {
    let content = match cookie_files.get(cookie_file) {
      Some(text) => text
      None => raise Syntax("cannot read cookie file: " + cookie_file)
    }
    let (cookies, _warnings) = @cookie.cookies_from_netscape(content, 0L)
    let jar = @cookie.CookieJar::new()
    for cookie in cookies {
      ignore(jar.store(cookie, 0L))
    }
    let scheme = match url.protocol {
      Some(p) => p.to_lower()
      None => "http"
    }
    let host = url.host.to_lower()
    let path_text = if url.path.is_empty() {
      "/"
    } else {
      "/" + url.path.join("/")
    }
    let cookie_url = @cookie.CookieUrl::new(scheme, host, path_text)
    match jar.header_value(cookie_url, 0L) {
      Some(header) => append_cookie(spec, header)
      None =>
        if host.contains("{{") && !cookies.is_empty() {
          let all : Array[String] = []
          for cookie in cookies {
            all.push(cookie.name + "=" + cookie.value)
          }
          append_cookie(spec, all.join("; "))
        }
    }
  }
  // `-G`：把 body 材料变成 query
  let query : Array[@collection.Param] = []
  for q in url.query {
    query.push(q)
  }
  if spec.use_get {
    for part in spec.body.raw_parts {
      append_query_string(query, part)
    }
    for part in spec.body.urlencode_parts {
      append_query_string(query, part)
    }
    for part in spec.body.form_parts {
      let (param, _) = parse_form_field(part)
      query.push(param)
    }
  }
  let query_url = apply_query(url, query)
  let (body, content_type) = build_body(spec)
  let has_body = body is Some(_) && !spec.use_get
  let http_method = match spec.http_method {
    Some(verb) => verb
    None =>
      if spec.use_get {
        "GET"
      } else if spec.head {
        "HEAD"
      } else if has_body || !spec.body.is_empty() {
        "POST"
      } else {
        "GET"
      }
  }
  let headers : Array[@collection.Header] = []
  for (key, value) in spec.headers {
    headers.push(@collection.Header::make(key, value))
  }
  match content_type {
    Some(ct) =>
      if !headers.any(fn(h) { h.key.to_lower() == "content-type" }) {
        headers.push(@collection.Header::make("Content-Type", ct))
      }
    None => ()
  }
  let mut request = @collection.Request::new(http_method, query_url).with_headers(
    headers,
  )
  match body {
    Some(b) => if !spec.use_get { request = request.with_body(b) }
    None => ()
  }
  match spec.auth {
    Some((user, pass)) =>
      request = request.with_auth(
        @collection.Auth::make(
          "basic",
          Map([("username", user), ("password", pass)]),
        ),
      )
    None => ()
  }
  let name = request_name(http_method, query_url)
  @collection.Item::new(name, Some(request))
}

///|
/// 把 `k=v&k2=v2` 一串 query 文本追加进 `query`。
fn append_query_string(query : Array[@collection.Param], text : String) -> Unit {
  let trimmed = text
  // `--data-urlencode` 允许 `name=content` 与裸 `content` 两种形态
  for piece in trimmed.split("&") {
    if piece == "" {
      continue
    }
    match piece.find("=") {
      Some(eq) =>
        query.push(
          @collection.Param::make(
            piece[:eq].to_owned(),
            piece[eq + 1:].to_owned(),
          ),
        )
      None => query.push(@collection.Param::make(piece.to_owned(), ""))
    }
  }
}

///|
/// 换掉 `url.query`（`raw` 保持不带 query 的干净形态，与 openapi 导入同口径：
/// 拼完整地址时 `raw` + `query` 一起用）。
fn apply_query(
  url : @collection.Url,
  query : Array[@collection.Param],
) -> @collection.Url {
  @collection.Url::make(
    url.raw,
    protocol=url.protocol.unwrap_or(""),
    host=url.host,
    port=url.port.unwrap_or(""),
    path=url.path,
    query~,
  )
}

///|
/// body 材料 → `Body` + 需要补的 `Content-Type`。
fn build_body(spec : CmdSpec) -> (@collection.Body?, String?) raise CurlError {
  if spec.body.binary_src is Some(src) {
    return (Some(@collection.Body::make("file", file_src=src)), None)
  }
  if !spec.body.form_parts.is_empty() {
    let fields : Array[@collection.Param] = []
    for part in spec.body.form_parts {
      let (param, _) = parse_form_field(part)
      fields.push(param)
    }
    return (Some(@collection.Body::make("formdata", formdata=fields)), None)
  }
  let ct = spec.content_type
  if !spec.body.urlencode_parts.is_empty() ||
    (
      ct == Some("application/x-www-form-urlencoded") &&
      spec.body.raw_parts.length() == 1
    ) {
    let urlencoded : Array[@collection.Param] = []
    for part in spec.body.urlencode_parts {
      for piece in part.split("&") {
        if piece == "" {
          continue
        }
        match piece.find("=") {
          Some(eq) =>
            urlencoded.push(
              @collection.Param::make(
                piece[:eq].to_owned(),
                piece[eq + 1:].to_owned(),
              ),
            )
          None => urlencoded.push(@collection.Param::make(piece.to_owned(), ""))
        }
      }
    }
    if urlencoded.is_empty() {
      for part in spec.body.raw_parts {
        for piece in part.split("&") {
          if piece == "" {
            continue
          }
          match piece.find("=") {
            Some(eq) =>
              urlencoded.push(
                @collection.Param::make(
                  piece[:eq].to_owned(),
                  piece[eq + 1:].to_owned(),
                ),
              )
            None =>
              urlencoded.push(@collection.Param::make(piece.to_owned(), ""))
          }
        }
      }
    }
    return (Some(@collection.Body::make("urlencoded", urlencoded~)), None)
  }
  if spec.body.raw_parts.is_empty() {
    return (None, None)
  }
  let joined = spec.body.raw_parts.join("&")
  let (language, suggested) = infer_language(joined, ct)
  (
    Some(@collection.Body::make("raw", raw=joined, raw_language=language)),
    suggested,
  )
}

///|
/// raw body 推断语言与要补的 `Content-Type`。
fn infer_language(text : String, content_type : String?) -> (String, String?) {
  match content_type {
    Some(ct) =>
      if ct.contains("json") {
        ("json", None)
      } else if ct.contains("xml") {
        ("xml", None)
      } else if ct.contains("text/html") {
        ("html", None)
      } else if ct.contains("text/plain") {
        ("text", None)
      } else {
        ("", None)
      }
    None => {
      let trimmed = text.trim()
      if (trimmed.has_prefix("{") || trimmed.has_prefix("[")) &&
        is_json_text(trimmed.to_owned()) {
        return ("json", Some("application/json"))
      }
      if trimmed.has_prefix("<") && trimmed.has_suffix(">") {
        ("xml", None)
      } else {
        ("", None)
      }
    }
  }
}

///|
/// 粗判一段文本是不是合法 JSON（决定 `raw_language` 与补不补 `Content-Type`）。
fn is_json_text(text : String) -> Bool {
  try @json.parse(text[:]) catch {
    _ => false
  } noraise {
    _ => true
  }
}

///|
/// 拆 flag 与内联值：`--url=x` / `-XPOST` / `-H'a: b'`。
fn split_flag(word : String) -> (String, String?) {
  if !word.has_prefix("-") || word == "-" {
    return ("", None)
  }
  if word.has_prefix("--") {
    match word.find("=") {
      Some(index) =>
        if index > 2 {
          (word[:index].to_owned(), Some(word[index + 1:].to_owned()))
        } else {
          (word, None)
        }
      None => (word, None)
    }
  } else if word.length() > 2 {
    // 短 flag 连写：`-XPOST`（只有确实带参的才拆）
    let head = word[:2].to_owned()
    if takes_argument(head) || is_noarg_flag(head) {
      if is_noarg_flag(head) && word.length() > 2 {
        // `-sS` 这类无参组合：整串当无参 flag 集合，不拆值
        for i = 1; i < word.length(); i = i + 1 {
          let single = "-" + word[i:i + 1].to_owned()
          if !is_noarg_flag(single) {
            return (word, None)
          }
        }
        (word, None)
      } else {
        (head, Some(word[2:].to_owned()))
      }
    } else {
      (word, None)
    }
  } else {
    (word, None)
  }
}

///|
/// 文本 → collection：一个文件里多条 `curl` 命令 → 多条请求。
pub fn import_curl(text : StringView) -> @collection.Collection raise CurlError {
  import_curl_with_cookie_files(text, Map([]))
}

///|
/// 与 `import_curl` 相同，但允许调用方预读 `-b <文件>` 的 Netscape cookies.txt
/// 内容（key 为命令里写的路径，value 为文件文本）。缺文件时按 CurlError 报错。
pub fn import_curl_with_cookie_files(
  text : StringView,
  cookie_files : Map[String, String],
) -> @collection.Collection raise CurlError {
  let commands = split_commands(text)
  if commands.is_empty() {
    raise Empty("no curl command found in the text")
  }
  let items : Array[@collection.Item] = []
  for words in commands {
    items.push(parse_command(words, cookie_files))
  }
  @collection.Collection::new("curl import", items, [], Json::object(Map([])))
}
