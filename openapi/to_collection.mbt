///|
/// OpenAPI / Swagger 文档 → 内部 `@collection.Collection`。
///
/// 产物跟 Postman v2.1 导入出来的是**同一个模型**，下游（`tui` / `runner` /
/// `http_client`）一行都不用改：导入来源只是入口，模型才是公共的那一层。
///
/// 转换口径：
///
/// - `baseUrl`：服务器地址写进 collection 变量，`url.raw` 用 `{{baseUrl}}/pets/{{petId}}`
/// - 路径参数 `{petId}` → `{{petId}}`，默认值进 collection 变量
/// - 分组：`tags[0]` → 文件夹；无 tag 归 `default`
/// - 请求名：`summary` → `operationId` → `METHOD /path`
/// - 请求体：`application/json` → raw + json；表单 → urlencoded / formdata；
///   其它 → 原样文本并显式给 `Content-Type`
/// - 认证：`bearer` / `oauth2` → bearer；`basic` → basic；
///   `apiKey` 在 header → apikey；在 query → 塞一个占位 query 参数。
///   密钥一律写成 `{{token}}` / `{{apiKey}}` 这类**未定义变量**，让你在 UI 里
///   看到红色的「待填」，而不是编一个看起来像真的值。
/// - 响应定义只写进请求 `description`，**不生成断言**（语义对不上，硬凑会误报）

///|
/// 转换过程的上下文：文档根、版本、要落到 collection 的变量。
priv struct Ctx {
  root : Json
  kind : DocKind
  /// collection 变量（`baseUrl` + 路径参数），同名只认第一个
  vars : Map[String, String]
}

///|
/// 从文本导入：JSON / YAML 都认，版本自动识别。
pub fn import_document(
  text : StringView,
) -> @collection.Collection raise DocumentError {
  import_json(parse_document(text))
}

///|
/// 从已解析的 `Json` 导入。
pub fn import_json(json : Json) -> @collection.Collection raise DocumentError {
  let kind = match kind_of(json) {
    Some(k) => k
    None => raise BadDocument("no `openapi` / `swagger` version field")
  }
  convert(json, kind)
}

///|
fn convert(
  root : Json,
  kind : DocKind,
) -> @collection.Collection raise DocumentError {
  guard root is Object(m) else { raise BadDocument("root is not an object") }
  let ctx : Ctx = { root, kind, vars: Map([]), }
  match base_url_of(ctx) {
    "" => ()
    base => ctx.vars.set("baseUrl", base)
  }
  let global_security = m.get("security")
  let tag_order : Array[String] = []
  let groups : Map[String, Array[@collection.Item]] = Map([])
  let paths = members_of(m.get("paths"))
  for path, path_item in paths {
    if path.has_prefix("x-") {
      continue
    }
    let item_map = members_of(Some(resolve_ref(root, path_item, 0)))
    for verb in http_methods {
      let op_json = item_map.get(verb)
      if op_json is Some(op) {
        let converted = operation_item(
          ctx, path, verb, op, item_map, global_security,
        )
        match converted {
          None => ()
          Some(pair) => {
            let (tag, entry) = pair
            if !groups.contains(tag) {
              groups.set(tag, [])
              tag_order.push(tag)
            }
            groups.get(tag).unwrap().push(entry)
          }
        }
      }
    }
  }
  let items : Array[@collection.Item] = []
  for tag in tag_order {
    items.push(@collection.Item::new_folder(tag, groups.get(tag).unwrap_or([])))
  }
  let info = m.get("info")
  let c = @collection.Collection::new(
    text_or(field_of(info, "title"), "openapi"),
    items,
    variables_of(ctx.vars),
    root,
  )
  match text_of(field_of(info, "description")) {
    Some(desc) if desc != "" => c.with_info_description(desc)
    _ => c
  }
}

///|
/// 认这八种方法（顺序跟 OpenAPI 的词表一致，输出稳定）。
let http_methods : Array[String] = [
  "get", "put", "post", "delete", "options", "head", "patch", "trace",
]

///|
fn variables_of(vars : Map[String, String]) -> Array[@collection.Variable] {
  let out : Array[@collection.Variable] = []
  for key, value in vars {
    out.push(@collection.Variable::new(key, value))
  }
  out
}

///|
/// 展开后的服务器地址（`baseUrl`）：
///
/// - Swagger 2.0：`schemes[0]` + `host` + `basePath`
/// - 3.0 / 3.1：`servers[0].url`，`{var}` 用 `variables.var.default` 替换
fn base_url_of(ctx : Ctx) -> String {
  let m = members_of(Some(ctx.root))
  match ctx.kind {
    Swagger2 => {
      let host = text_or(m.get("host"), "")
      if host == "" {
        return ""
      }
      scheme_text(m) +
      "://" +
      host +
      trim_trailing_slash(text_or(m.get("basePath"), ""))
    }
    OpenApi30 | OpenApi31 =>
      match array_of(m.get("servers")) {
        [Object(server), ..] => {
          let url = text_or(server.get("url"), "")
          if url == "" {
            ""
          } else {
            let vars = members_of(server.get("variables"))
            trim_trailing_slash(substitute_server_vars(url, vars))
          }
        }
        _ => ""
      }
  }
}

///|
fn scheme_text(m : Map[String, Json]) -> String {
  match array_of(m.get("schemes")) {
    [String(s), ..] => s
    _ => "https"
  }
}

///|
/// URL 里 `{name}` 的占位换成 `variables.name.default`，认不出的保留原样。
fn substitute_server_vars(url : String, vars : Map[String, Json]) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < url.length() {
    match url.at(i).to_char() {
      Some('{') => {
        let mut j = i + 1
        let mut closed = -1
        while j < url.length() {
          match url.at(j).to_char() {
            Some('}') => {
              closed = j
              break
            }
            _ => j = j + 1
          }
        }
        if closed > i + 1 {
          let name = url[i + 1:closed]
          let value = text_or(
            field_of(vars.get(name.to_owned()), "default"),
            "",
          )
          if value != "" {
            buf.write_string(value)
          } else {
            buf.write_stringview(url[i:closed + 1])
          }
          i = closed + 1
        } else {
          buf.write_char('{')
          i = i + 1
        }
      }
      Some(c) => {
        buf.write_char(c)
        i = i + 1
      }
      None => break
    }
  }
  buf.to_string()
}

///|
fn trim_trailing_slash(text : String) -> String {
  let mut end = text.length()
  while end > 0 && text.at(end - 1).to_char() is Some('/') {
    end = end - 1
  }
  text[:end].to_owned()
}

///|
/// 解析过的一条参数。
priv struct ParamInfo {
  name : String
  location : String
  required : Bool
  value : String
}

///|
/// 参数合并：path item 级打底，operation 级同 `(name, in)` 覆盖。
fn parameters_merged(
  root : Json,
  path_item : Map[String, Json],
  op : Map[String, Json],
) -> Array[ParamInfo] {
  let out : Array[ParamInfo] = []
  for source in [path_item.get("parameters"), op.get("parameters")] {
    for raw in array_of(source) {
      match param_of(root, resolve_ref(root, raw, 0)) {
        None => ()
        Some(p) => {
          let mut replaced = false
          for i, existing in out {
            if existing.name == p.name && existing.location == p.location {
              out[i] = p
              replaced = true
              break
            }
          }
          if !replaced {
            out.push(p)
          }
        }
      }
    }
  }
  out
}

///|
/// 一条参数对象 → `ParamInfo`（`in: body` 不是普通参数，这里返回 `None`）。
///
/// 三代差异都在这里抹平：2.0 的 `type` 直接挂在参数对象上，
/// 3.0 / 3.1 在 `schema` 里（3.1 还允许用 `content` 代替 `schema`）。
fn param_of(root : Json, json : Json) -> ParamInfo? {
  guard json is Object(m) else { return None }
  let name = text_or(m.get("name"), "")
  let location = text_or(m.get("in"), "")
  if location == "body" {
    return None
  }
  let required = bool_or(m.get("required"), false) || location == "path"
  let value = match param_example(root, m) {
    Some(v) => v
    None => placeholder_for(root, param_schema(root, m), m)
  }
  Some({ name, location, required, value, })
}

///|
/// 参数的类型描述：3.0 / 3.1 在 `schema`；**3.1 允许用 `content` 代替**，
/// 这时取第一个媒体类型的 `schema`；2.0 直接把 `type` 挂在参数对象上（由
/// `placeholder_for` 的 fallback 兜住）。
fn param_schema(root : Json, m : Map[String, Json]) -> Json? {
  match m.get("schema") {
    Some(s) => Some(s)
    None => {
      let media_types = members_of(m.get("content"))
      for _media, media in media_types {
        return field_of(Some(resolve_ref(root, media, 0)), "schema")
      }
      None
    }
  }
}

///|
/// 参数里写明的示例 / 默认值：`example` → `examples[0].value` → `default`。
fn param_example(root : Json, m : Map[String, Json]) -> String? {
  let mut found : String? = None
  for raw in [m.get("example")] {
    match (found, raw) {
      (None, Some(v)) => found = text_of(Some(v))
      _ => ()
    }
  }
  match found {
    Some(_) => ()
    None =>
      match m.get("examples") {
        Some(Object(entries)) =>
          for key, entry in entries {
            ignore(key)
            let resolved = resolve_ref(root, entry, 0)
            match found {
              Some(_) => ()
              None =>
                match field_of(Some(resolved), "value") {
                  Some(v) => found = text_of(Some(v))
                  None => found = text_of(Some(resolved))
                }
            }
            if found is Some(_) {
              break
            }
          }
        Some(Array(items)) =>
          match items {
            [first, ..] => found = text_of(Some(resolve_ref(root, first, 0)))
            [] => ()
          }
        _ => ()
      }
  }
  match found {
    Some(v) => Some(v)
    None => text_of(m.get("default"))
  }
}

///|
/// 按 schema（或 2.0 参数对象上的 `type`）给一个占位值。
fn placeholder_for(
  root : Json,
  schema : Json?,
  fallback : Map[String, Json],
) -> String {
  let source = match schema {
    Some(s) => resolve_ref(root, s, 0)
    None => Json::object(fallback)
  }
  match example_of(root, source) {
    String(s) => s
    Number(d, ..) => double_text(d)
    True => "true"
    False => "false"
    Null => ""
    other => other.stringify()
  }
}

///|
/// 一条 operation → `(所属 tag, 一条请求 Item)`。
fn operation_item(
  ctx : Ctx,
  path : String,
  verb : String,
  op_json : Json,
  path_item : Map[String, Json],
  global_security : Json?,
) -> (String, @collection.Item)? {
  guard op_json is Object(op) else { return None }
  let tag = match array_of(op.get("tags")) {
    [String(t), ..] => t
    _ => "default"
  }
  let name = match
    (text_of(op.get("summary")), text_of(op.get("operationId"))) {
    (Some(s), _) if s != "" => s
    (_, Some(id)) if id != "" => id
    _ => verb.to_upper() + " " + path
  }
  let params = parameters_merged(ctx.root, path_item, op)
  let (path_text, path_vars) = double_braces(path)
  for var_name in path_vars {
    let value = path_var_value(params, var_name)
    if value != "" && !ctx.vars.contains(var_name) {
      ctx.vars.set(var_name, value)
    }
  }
  // `baseUrl` 已经在 collection 变量里（展开后的地址），raw 里引用它，
  // 换环境只要改一个变量
  let raw_url = if ctx.vars.contains("baseUrl") {
    "{{baseUrl}}" + path_text
  } else {
    path_text
  }
  let query : Array[@collection.Param] = []
  let headers : Array[@collection.Header] = []
  let cookie_pairs : Array[(String, String)] = []
  let mut cookie_required = false
  for param in params {
    match param.location {
      "query" =>
        query.push(
          @collection.Param::make(
            param.name,
            param.value,
            disabled=!param.required,
          ),
        )
      "header" =>
        if param.name != "" && !is_ignored_header(param.name) {
          headers.push(
            @collection.Header::make(
              param.name,
              param.value,
              disabled=!param.required,
            ),
          )
        }
      "cookie" =>
        if param.name != "" {
          cookie_pairs.push((param.name, param.value))
          if param.required {
            cookie_required = true
          }
        }
      _ => ()
    }
  }
  // 认证：operation 级覆盖全局；`security: []` 表示这条请求不带认证
  let security = match op.get("security") {
    Some(v) if v is Array(_) => Some(v)
    _ => global_security
  }
  let (auth, auth_query, auth_cookies) = auth_of(ctx, security)
  for q in auth_query {
    query.push(q)
  }
  for pair in auth_cookies {
    cookie_pairs.push(pair)
    cookie_required = true
  }
  if !cookie_pairs.is_empty() {
    let parts : Array[String] = []
    for pair in cookie_pairs {
      parts.push(pair.0 + "=" + pair.1)
    }
    let value = parts.join("; ")
    let mut merged = false
    for i, h in headers {
      if h.key.to_lower() == "cookie" {
        headers[i] = @collection.Header::make(
          h.key,
          h.value + "; " + value,
          disabled=h.disabled && !cookie_required,
        )
        merged = true
        break
      }
    }
    if !merged {
      headers.push(
        @collection.Header::make("Cookie", value, disabled=!cookie_required),
      )
    }
  }
  match accept_of(ctx, op) {
    Some(media) =>
      if media != "" {
        headers.push(@collection.Header::make("Accept", media))
      }
    None => ()
  }
  let (body, content_type) = body_of(ctx, op)
  match content_type {
    Some(ct) =>
      if ct != "" {
        headers.push(@collection.Header::make("Content-Type", ct))
      }
    None => ()
  }
  let url = @collection.Url::make(raw_url, query~)
  let mut request = @collection.Request::new(verb.to_upper(), url).with_headers(
    headers,
  )
  match body {
    Some(b) => request = request.with_body(b)
    None => ()
  }
  match auth {
    Some(a) => request = request.with_auth(a)
    None => ()
  }
  let description = description_of(ctx, op)
  if description != "" {
    request = request.with_description(description)
  }
  Some((tag, @collection.Item::new(name, Some(request))))
}

///|
/// 路径参数在 collection 变量里的默认值（只看 `in: path` 的）。
fn path_var_value(params : Array[ParamInfo], name : String) -> String {
  for param in params {
    if param.location == "path" && param.name == name {
      return param.value
    }
  }
  ""
}

///|
/// `Authorization` / `Content-Type` / `Accept` 这类系统头，
/// 别从 `header` 参数里重复加一份（它们由 auth / produces / consumes 生成）。
fn is_ignored_header(name : String) -> Bool {
  let lower = name.to_lower()
  lower == "authorization" || lower == "content-type" || lower == "accept"
}

///|
/// `Accept`：2.0 看 `produces`；3.x 看第一个 2xx 响应的 `content` 里第一个媒体类型。
fn accept_of(ctx : Ctx, op : Map[String, Json]) -> String? {
  match ctx.kind {
    Swagger2 =>
      match array_of(op.get("produces")) {
        [String(media), ..] => Some(media)
        _ => None
      }
    OpenApi30 | OpenApi31 => {
      let responses = members_of(op.get("responses"))
      for status, response in responses {
        if status.length() >= 1 && status.at(0).to_char() is Some('2') {
          let content = members_of(
            field_of(Some(resolve_ref(ctx.root, response, 0)), "content"),
          )
          for media, _ in content {
            return Some(media)
          }
        }
      }
      None
    }
  }
}

///|
/// 请求体 → `(Body, Content-Type 的头值)`。
fn body_of(ctx : Ctx, op : Map[String, Json]) -> (@collection.Body?, String?) {
  match ctx.kind {
    Swagger2 => body_of_swagger2(ctx, op)
    OpenApi30 | OpenApi31 => body_of_openapi3(ctx, op)
  }
}

///|
/// Swagger 2.0：`in: body` 的参数 + `consumes`；`in: formData` 的参数拼表单。
fn body_of_swagger2(
  ctx : Ctx,
  op : Map[String, Json],
) -> (@collection.Body?, String?) {
  let consumes = match array_of(op.get("consumes")) {
    [String(media), ..] => media
    _ => ""
  }
  let form_fields : Array[@collection.Param] = []
  let mut body_schema : Json? = None
  for raw in array_of(op.get("parameters")) {
    let resolved = resolve_ref(ctx.root, raw, 0)
    guard resolved is Object(m) else { continue }
    match text_or(m.get("in"), "") {
      "formData" =>
        form_fields.push(
          @collection.Param::make(
            text_or(m.get("name"), ""),
            param_example(ctx.root, m).unwrap_or(""),
            disabled=!bool_or(m.get("required"), false),
          ),
        )
      "body" =>
        match m.get("schema") {
          Some(s) => body_schema = Some(s)
          None => body_schema = Some(Json::object(Map([])))
        }
      _ => ()
    }
  }
  if form_fields.length() > 0 {
    let is_multipart = consumes == "multipart/form-data"
    let mode = if is_multipart { "formdata" } else { "urlencoded" }
    let ct = if consumes != "" {
      consumes
    } else if is_multipart {
      "multipart/form-data"
    } else {
      "application/x-www-form-urlencoded"
    }
    return (Some(form_body(mode, form_fields)), Some(ct))
  }
  match body_schema {
    None => (None, None)
    Some(schema) => {
      let example = example_of(ctx.root, resolve_ref(ctx.root, schema, 0))
      let media = if consumes != "" { consumes } else { "application/json" }
      let (body, ct) = raw_body_of(media, example)
      (Some(body), Some(ct))
    }
  }
}

///|
/// OpenAPI 3.x：`requestBody.content` 里挑一个媒体类型，优先 `application/json`。
fn body_of_openapi3(
  ctx : Ctx,
  op : Map[String, Json],
) -> (@collection.Body?, String?) {
  let request_body = resolve_ref(
    ctx.root,
    op.get("requestBody").unwrap_or(Json::null()),
    0,
  )
  guard request_body is Object(rb) else { return (None, None) }
  let content = members_of(rb.get("content"))
  match pick_media(content) {
    None => (None, None)
    Some(media_type) => {
      let media = members_of(
        Some(
          resolve_ref(
            ctx.root,
            content.get(media_type).unwrap_or(Json::null()),
            0,
          ),
        ),
      )
      let is_form = media_type == "application/x-www-form-urlencoded" ||
        media_type == "multipart/form-data"
      if is_form {
        let schema = resolve_ref(
          ctx.root,
          media.get("schema").unwrap_or(Json::null()),
          0,
        )
        let fields : Array[@collection.Param] = []
        for key, prop in members_of(field_of(Some(schema), "properties")) {
          fields.push(
            @collection.Param::make(
              key,
              scalar_text(example_of(ctx.root, prop)),
            ),
          )
        }
        let mode = if media_type == "multipart/form-data" {
          "formdata"
        } else {
          "urlencoded"
        }
        return (Some(form_body(mode, fields)), Some(media_type))
      }
      let example = media_example(ctx, media)
      let (body, ct) = raw_body_of(media_type, example)
      (Some(body), Some(ct))
    }
  }
}

///|
/// 媒体类型上的示例：`example` → `examples`（取第一个的 `value`）→ 按 `schema` 生成。
fn media_example(ctx : Ctx, media : Map[String, Json]) -> Json {
  match media.get("example") {
    Some(Null) | None => ()
    Some(v) => return v
  }
  match media.get("examples") {
    Some(Object(entries)) =>
      match first_example_value(ctx.root, entries) {
        Some(v) => return v
        None => ()
      }
    _ => ()
  }
  match media.get("schema") {
    Some(schema) => example_of(ctx.root, schema)
    None => Json::null()
  }
}

///|
/// 表单 body：`urlencoded` 与 `formdata` 用**不同的字段**（`Body::urlencoded` /
/// `Body::formdata`），读的时候按 `mode` 取，放错数组等于丢字段。
fn form_body(
  mode : String,
  fields : Array[@collection.Param],
) -> @collection.Body {
  if mode == "formdata" {
    @collection.Body::make("formdata", formdata=fields)
  } else {
    @collection.Body::make("urlencoded", urlencoded=fields)
  }
}

///|
fn first_example_value(root : Json, entries : Map[String, Json]) -> Json? {
  for _key, entry in entries {
    let resolved = resolve_ref(root, entry, 0)
    match field_of(Some(resolved), "value") {
      Some(v) => return Some(v)
      None => return Some(resolved)
    }
  }
  None
}

///|
fn pick_media(content : Map[String, Json]) -> String? {
  for media, _ in content {
    if media == "application/json" {
      return Some(media)
    }
  }
  for media, _ in content {
    if media.has_suffix("+json") {
      return Some(media)
    }
  }
  for media, _ in content {
    let is_form = media == "application/x-www-form-urlencoded" ||
      media == "multipart/form-data"
    if is_form {
      return Some(media)
    }
  }
  for media, _ in content {
    return Some(media)
  }
  None
}

///|
/// 媒体类型 + 示例 → `(Body, Content-Type 头值)`。
///
/// JSON 家族给缩进好的 JSON 文本；`text/*` 这类给原样文本（示例是字符串就直接用）。
/// 示例为 `Null`（文档没写 example 也没写 schema）时给一个空 body，只保留 `Content-Type`。
fn raw_body_of(
  media_type : String,
  example : Json,
) -> (@collection.Body, String) {
  let lower = media_type.to_lower()
  let language = if lower.contains("json") {
    "json"
  } else if lower.contains("xml") {
    "xml"
  } else if lower.contains("html") {
    "html"
  } else if lower.contains("yaml") {
    "yaml"
  } else {
    "text"
  }
  let raw = match (language, example) {
    (_, Null) => ""
    ("json", v) => v.stringify(indent=2)
    (_, String(s)) => s
    (_, v) => v.stringify()
  }
  (@collection.Body::make("raw", raw~, raw_language=language), media_type)
}

///|
fn scalar_text(value : Json) -> String {
  match value {
    String(s) => s
    Number(d, ..) => double_text(d)
    True => "true"
    False => "false"
    Null => ""
    other => other.stringify()
  }
}

///|
/// 请求描述：operation 的 `description` / `summary`，再补一段响应清单
/// （响应定义只做提示，不生成断言）。
fn description_of(ctx : Ctx, op : Map[String, Json]) -> String {
  let buf = StringBuilder()
  let long = text_or(op.get("description"), "")
  let summary = text_or(op.get("summary"), "")
  if long != "" {
    buf.write_string(long)
  } else if summary != "" {
    buf.write_string(summary)
  }
  let lines : Array[String] = []
  let responses = members_of(op.get("responses"))
  for status, response in responses {
    let resolved = resolve_ref(ctx.root, response, 0)
    let desc = text_or(field_of(Some(resolved), "description"), "")
    lines.push("  " + pad_status(status) + " " + desc)
  }
  if lines.length() > 0 {
    if !buf.is_empty() {
      buf.write_string("\n\n")
    }
    buf.write_string("responses:")
    for line in lines {
      buf.write_char('\n')
      buf.write_string(line)
    }
  }
  if bool_or(op.get("deprecated"), false) {
    if !buf.is_empty() {
      buf.write_string("\n\n")
    }
    buf.write_string("(deprecated)")
  }
  buf.to_string()
}

///|
/// 状态码补成 3 位（`"200"` 原样，`"2XX"` 原样）。
fn pad_status(status : String) -> String {
  if status.length() >= 3 {
    status
  } else {
    " ".repeat(3 - status.length()) + status
  }
}

///|
/// 认证：`security` 是一组「方案名 → 需要的 scope」的数组，取第一个能认出来的。
fn auth_of(
  ctx : Ctx,
  security : Json?,
) -> (@collection.Auth?, Array[@collection.Param], Array[(String, String)]) {
  match security {
    Some(Array(requirements)) =>
      match requirements {
        [] => (None, [], [])
        [Object(requirement), ..] => {
          for scheme_name, _ in requirement {
            match scheme_of(ctx, scheme_name) {
              Some((auth, query, cookies)) => return (auth, query, cookies)
              None => ()
            }
          }
          (None, [], [])
        }
        _ => (None, [], [])
      }
    _ => (None, [], [])
  }
}

///|
/// 安全方案表：2.0 在 `securityDefinitions`，3.x 在 `components.securitySchemes`。
fn security_schemes(ctx : Ctx) -> Map[String, Json] {
  let m = members_of(Some(ctx.root))
  match ctx.kind {
    Swagger2 => members_of(m.get("securityDefinitions"))
    OpenApi30 | OpenApi31 =>
      members_of(field_of(m.get("components"), "securitySchemes"))
  }
}

///|
/// 一个安全方案 → `(auth, 需要额外塞进 query 的占位参数)`。
///
/// 密钥一律写成未定义变量（`{{token}}` / `{{apiKey}}` 等），
/// 在 UI 里是红色的「待填」，运行前必须补上 collection 变量。
fn scheme_of(
  ctx : Ctx,
  name : String,
) -> (@collection.Auth?, Array[@collection.Param], Array[(String, String)])? {
  match security_schemes(ctx).get(name) {
    None => None
    Some(def) => {
      let m = members_of(Some(def))
      let type_ = text_or(m.get("type"), "")
      let scheme = text_or(m.get("scheme"), "bearer").to_lower()
      let is_basic = type_ == "basic" || (type_ == "http" && scheme == "basic")
      let is_bearer = type_ == "bearer" ||
        type_ == "oauth2" ||
        type_ == "openIdConnect" ||
        (type_ == "http" && scheme == "bearer")
      if type_ == "apiKey" {
        let key = text_or(m.get("name"), "X-API-Key")
        let location = text_or(m.get("in"), "header")
        if location == "query" {
          // `apply_auth` 不支持 query 位置，改成往 query 里塞一个占位参数
          let auth = @collection.Auth::make("apikey", Map([("in", "query")]))
          let query : Array[@collection.Param] = [
            @collection.Param::make(key, "{{apiKey}}"),
          ]
          Some((Some(auth), query, []))
        } else if location == "cookie" {
          // cookie 位置用一条 Cookie 请求头承载占位值，不误当 header
          Some((None, [], [(key, "{{apiKey}}")]))
        } else {
          let params : Map[String, String] = Map([])
          params.set("key", key)
          params.set("value", "{{apiKey}}")
          params.set("in", "header")
          let query : Array[@collection.Param] = []
          Some((Some(@collection.Auth::make("apikey", params)), query, []))
        }
      } else if is_basic {
        let params : Map[String, String] = Map([])
        params.set("username", "{{username}}")
        params.set("password", "{{password}}")
        let query : Array[@collection.Param] = []
        Some((Some(@collection.Auth::make("basic", params)), query, []))
      } else if is_bearer {
        let params : Map[String, String] = Map([])
        params.set("token", "{{token}}")
        let query : Array[@collection.Param] = []
        Some((Some(@collection.Auth::make("bearer", params)), query, []))
      } else {
        // 认不出的方案（mutualTLS、自定义）：当没有认证，不猜
        None
      }
    }
  }
}
