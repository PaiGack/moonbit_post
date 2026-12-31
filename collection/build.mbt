///|
/// 构造器：给本仓其它包（`openapi`）用。
///
/// `collection` 的结构体字段对外只读，`parse.mbt` 在包内直接建；
/// 其它包要用就一律走这里的构造器，不必把字段开放成 `pub(all)`。

///|
pub fn Param::make(
  key : String,
  value : String,
  disabled~ : Bool = false,
) -> Param {
  { key, value, disabled, description: None, extra: Map([]), }
}

///|
/// 构造 `formdata` 中的文件字段（`type: "file"`, `src: "<path>"`）。
pub fn Param::make_file(
  key : String,
  src : String,
  disabled~ : Bool = false,
) -> Param {
  {
    key,
    value: "",
    disabled,
    description: None,
    extra: Map([("type", Json::string("file")), ("src", Json::string(src))]),
  }
}

///|
/// 该参数是否为 `formdata` 文件字段（`extra["type"] == "file"`）。
pub fn Param::is_file(self : Param) -> Bool {
  match self.extra.get("type") {
    Some(String(t)) => t == "file"
    _ => false
  }
}

///|
/// 读取 `formdata` 文件字段的路径（优先 `extra["src"]`，兜底 `value`）。
pub fn Param::file_src(self : Param) -> String {
  match self.extra.get("src") {
    Some(String(s)) => s
    Some(Array(arr)) =>
      match arr.get(0) {
        Some(String(s)) => s
        _ => self.value
      }
    _ => self.value
  }
}

///|
pub fn Header::make(
  key : String,
  value : String,
  disabled~ : Bool = false,
) -> Header {
  { key, value, disabled, description: None, extra: Map([]), }
}

///|
pub fn Url::make(
  raw : String,
  protocol~ : String = "",
  host~ : String = "",
  port~ : String = "",
  path~ : Array[String] = [],
  query~ : Array[Param] = [],
) -> Url {
  {
    raw,
    protocol: non_empty(protocol),
    host,
    port: non_empty(port),
    path,
    query,
    hash: None,
    username: None,
    password: None,
    extra: Map([]),
  }
}

///|
fn non_empty(text : String) -> String? {
  if text == "" {
    None
  } else {
    Some(text)
  }
}

///|
pub fn Body::make(
  mode : String,
  raw~ : String = "",
  raw_language~ : String = "",
  urlencoded~ : Array[Param] = [],
  formdata~ : Array[Param] = [],
  file_src~ : String = "",
  graphql_query~ : String = "",
  graphql_variables~ : String = "",
) -> Body {
  {
    mode,
    raw: non_empty(raw),
    raw_language: non_empty(raw_language),
    urlencoded,
    formdata,
    file_src: non_empty(file_src),
    graphql_query: non_empty(graphql_query),
    graphql_variables: non_empty(graphql_variables),
    extra: Map([]),
  }
}

///|
pub fn Auth::make(type_ : String, params : Map[String, String]) -> Auth {
  { type_, params, extra: Map([]), }
}

///|
pub fn Request::new(http_method : String, url : Url) -> Request {
  {
    http_method,
    url,
    headers: [],
    body: None,
    auth: None,
    description: None,
    extra: Map([]),
  }
}

///|
pub fn Request::with_headers(
  self : Request,
  headers : Array[Header],
) -> Request {
  { ..self, headers, }
}

///|
pub fn Request::with_body(self : Request, body : Body) -> Request {
  { ..self, body: Some(body), }
}

///|
pub fn Request::with_auth(self : Request, auth : Auth) -> Request {
  { ..self, auth: Some(auth), }
}

///|
pub fn Request::with_description(
  self : Request,
  description : String,
) -> Request {
  let extra = if self.extra.contains("description") {
    let copied = self.extra.copy()
    copied.remove("description")
    copied
  } else {
    self.extra
  }
  { ..self, description: Some(description), extra, }
}

///|
/// 替换请求级 `extra`（导入重导时合并源字段与本地扩展字段用）。
pub fn Request::with_extra_fields(
  self : Request,
  extra : Map[String, Json],
) -> Request {
  { ..self, extra, }
}

///|
/// 用编辑器给出的字段更新一条已有请求：method / url(raw) / headers / body 换掉，
/// 其余（auth / description / extra / url 拆出来的字段）保留。
///
/// 旧的 `disabled` header 如果有同名 key 没在新列表里，原样补回末尾——
/// 编辑器只展示启用的 header，别因为保存一次就把禁用项弄丢。
pub fn Request::updated(
  self : Request,
  http_method~ : String,
  url_raw~ : String,
  headers~ : Array[Header],
  body~ : String?,
  header_baseline~ : Array[String] = [],
) -> Request {
  let merged = merge_headers(self.headers, headers, baseline=header_baseline)
  let next_body = match body {
    Some(text) =>
      match self.body {
        Some(old) if old.mode == "raw" => Some({ ..old, raw: non_empty(text), })
        _ => Some(Body::make("raw", raw=text))
      }
    None => None
  }
  {
    ..self,
    http_method,
    url: { ..self.url, raw: url_raw, },
    headers: merged,
    body: next_body,
  }
}

///|
pub fn Item::new(name : String, request : Request?) -> Item {
  { id: None, name, description: None, request, items: [], extra: Map([]), }
}

///|
/// 给 item 挂一个 id：工作区里的原生请求用 id 当身份（树上的行靠它找回请求文件）。
pub fn Item::with_id(self : Item, id : String) -> Item {
  { ..self, id: Some(id), }
}

///|
/// 给 item 挂上一个 `listen == "test"` 的脚本（`event[].script.exec`）。
/// 工作区的原生请求把 `assertions` 存成纯行列表，喂给 runner 前用这个还原成
/// `collection` 认的形态——`test_script_lines(item.extra)` 才取得到。
pub fn Item::with_test_script(self : Item, lines : Array[String]) -> Item {
  if lines.is_empty() {
    return self
  }
  let exec : Array[Json] = lines.map(fn(line) { Json::string(line) })
  let script : Map[String, Json] = Map([])
  script.set("exec", Json::array(exec))
  let event : Map[String, Json] = Map([])
  event.set("listen", Json::string("test"))
  event.set("script", Json::object(script))
  let extra = self.extra.copy()
  extra.set("event", Json::array([Json::object(event)]))
  { ..self, extra, }
}

///|
pub fn Item::new_folder(name : String, items : Array[Item]) -> Item {
  { id: None, name, description: None, request: None, items, extra: Map([]), }
}

///|
/// 给 item 挂一个额外的 `extra` 字段（值不参与文档持久化时可用来传内存标记）。
pub fn Item::with_extra_field(self : Item, key : String, value : Json) -> Item {
  let extra = self.extra.copy()
  extra.set(key, value)
  { ..self, extra, }
}

///|
/// 工作区构造内存 collection 时的树标记：带这个字段的节点属于当前工作区树
/// （原生请求与导入请求合并后的同一棵树），TUI 新建请求时可以据此预填当前目录。
/// 一次性文件入口的 collection 没有这个标记。
pub let native_item_marker : String = "x-mpost-native"

///|
pub fn Variable::new(key : String, value : String) -> Variable {
  { key, value, type_: None, disabled: false, extra: Map([]), }
}

///|
pub fn Collection::new(
  info_name : String,
  items : Array[Item],
  variables : Array[Variable],
  raw : Json,
) -> Collection {
  {
    info_name,
    info_id: None,
    schema: None,
    info_description: None,
    items,
    variables,
    env_variables: [],
    extra: Map([]),
    info_extra: Map([]),
    raw,
  }
}

///|
/// 挂上激活环境的变量（插值时优先于 collection 变量）。
pub fn Collection::with_env_variables(
  self : Collection,
  env_variables : Array[Variable],
) -> Collection {
  { ..self, env_variables, }
}

///|
pub fn Collection::with_info_description(
  self : Collection,
  description : String,
) -> Collection {
  let info_extra = if self.info_extra.contains("description") {
    let copied = self.info_extra.copy()
    copied.remove("description")
    copied
  } else {
    self.info_extra
  }
  { ..self, info_description: Some(description), info_extra, }
}

///|
/// 给变量换值（`type_` / `disabled` / `extra` 原样保留）。
pub fn Variable::with_value(self : Variable, value : String) -> Variable {
  { ..self, value, }
}

///|
/// 启用 / 禁用变量（`key` / `value` / `type_` / `extra` 原样保留）。
pub fn Variable::with_disabled(self : Variable, disabled : Bool) -> Variable {
  { ..self, disabled, }
}

///|
/// 设置变量类型（如 `Some("secret")` / `None`），其余字段原样保留。
pub fn Variable::with_type(self : Variable, type_ : String?) -> Variable {
  { ..self, type_, }
}

///|
/// 按 key 合并变量（带 Secret 类型标记）：
/// - `entries` 每项为 `(key, value, is_secret)`
/// - `is_secret == true` 时写入 `type_ = Some("secret")`，否则若旧值为 `"secret"` 则清除为 `None`
pub fn merge_variable_entries(
  existing : Array[Variable],
  entries : Array[(String, String, Bool)],
  baseline~ : Array[String] = [],
) -> Array[Variable] {
  let out : Array[Variable] = []
  fn entry_last(
    items : Array[(String, String, Bool)],
    key : String,
  ) -> (String, Bool)? {
    let mut i = items.length() - 1
    while i >= 0 {
      if items[i].0 == key {
        return Some((items[i].1, items[i].2))
      }
      i = i - 1
    }
    None
  }
  for variable in existing {
    match entry_last(entries, variable.key) {
      Some((value, is_secret)) => {
        let next_type = if is_secret {
          Some("secret")
        } else if variable.type_ == Some("secret") {
          None
        } else {
          variable.type_
        }
        let updated = variable.with_value(value).with_type(next_type)
        if variable.disabled {
          out.push(updated.with_disabled(false))
        } else {
          out.push(updated)
        }
      }
      None =>
        if !variable.disabled && baseline.contains(variable.key) {
          ()
        } else {
          out.push(variable)
        }
    }
  }
  for entry in entries {
    let key = entry.0
    if !existing.any(fn(v) { v.key == key }) && !out.any(fn(v) { v.key == key }) {
      match entry_last(entries, key) {
        Some((value, is_secret)) => {
          let v = Variable::new(key, value)
          out.push(if is_secret { v.with_type(Some("secret")) } else { v })
        }
        None => ()
      }
    }
  }
  out
}

///|
/// 按 key 合并变量：已有的保留 `type_` / `disabled` / `extra` 只换 value，
/// 新 key 追加在末尾。
///
/// 删除语义由 `baseline` 控制（编辑器打开时展示的启用变量 key）：
/// - 旧变量是 `disabled`：不在 `pairs` 里原样保留；出现在 `pairs` 里则更新值并启用
/// - 旧变量启用且不在 `pairs` 里：只有在 `baseline` 中才删除（用户删了这行）；
///   不在 `baseline` 中的旧变量（磁盘新增 / 未展示）原样保留
/// - `baseline` 默认空数组时不做任何删除，兼容旧调用
pub fn merge_variables(
  existing : Array[Variable],
  pairs : Array[(String, String)],
  baseline~ : Array[String] = [],
) -> Array[Variable] {
  let out : Array[Variable] = []
  // 旧变量保持原位置：同 key 只换 value（`type_` / `disabled` / `extra` 留着），
  // `pairs` 里没提到的旧变量按基线决定删不删
  for variable in existing {
    match pair_value_last(pairs, variable.key) {
      Some(value) =>
        if variable.disabled {
          out.push(variable.with_value(value).with_disabled(false))
        } else {
          out.push(variable.with_value(value))
        }
      None =>
        if !variable.disabled && baseline.contains(variable.key) {
          // 用户删掉的行
        } else {
          out.push(variable)
        }
    }
  }
  // 新 key 追加在末尾（pairs 内同 key 只追加一次，后者胜）
  for (key, _) in pairs {
    if !existing.any(fn(v) { v.key == key }) && !out.any(fn(v) { v.key == key }) {
      match pair_value_last(pairs, key) {
        Some(value) => out.push(Variable::new(key, value))
        None => ()
      }
    }
  }
  out
}

///|
/// `pairs` 里某个 key 最后一次出现的值（同 key 后写胜）。
fn pair_value_last(pairs : Array[(String, String)], key : String) -> String? {
  let mut i = pairs.length() - 1
  while i >= 0 {
    if pairs[i].0 == key {
      return Some(pairs[i].1)
    }
    i = i - 1
  }
  None
}

///|
/// 合并参数列表（query / urlencoded / formdata）：
/// - 两轮 1-to-1 匹配：优先同 key 且同 `disabled` 状态，其次同 key，保留匹配项的
///   `description` 与 `extra`（`next.extra` 中的键优先），避免禁用项元数据丢失或重复匹配；
/// - 未被匹配的旧 `disabled` 项：仅当不在 `baseline` 中时补回末尾（传 `baseline` 表示
///   编辑器已向用户展示过这些 key，用户删掉就不再复活）。
fn merge_params(
  old : Array[Param],
  next : Array[Param],
  baseline~ : Array[String] = [],
) -> Array[Param] {
  let used = Array::make(old.length(), false)
  let merged : Array[Param] = []
  for q in next {
    let mut reused = -1
    for i = 0; i < old.length(); i = i + 1 {
      let prev = old[i]
      if !used[i] && prev.disabled == q.disabled && prev.key == q.key {
        reused = i
        break
      }
    }
    if reused < 0 {
      for i = 0; i < old.length(); i = i + 1 {
        if !used[i] && old[i].key == q.key {
          reused = i
          break
        }
      }
    }
    if reused >= 0 {
      used[reused] = true
      let prev = old[reused]
      let extra = if q.extra.is_empty() {
        prev.extra
      } else if prev.extra.is_empty() {
        q.extra
      } else {
        let combined = prev.extra.copy()
        for k, v in q.extra {
          combined.set(k, v)
        }
        combined
      }
      merged.push({
        ..q,
        description: match q.description {
          Some(_) => q.description
          None => prev.description
        },
        extra,
      })
    } else {
      merged.push(q)
    }
  }
  for i, prev in old {
    if prev.disabled && !used[i] && !baseline.contains(prev.key) {
      merged.push(prev)
    }
  }
  merged
}

///|
/// 编辑器字段套回已有请求：只覆盖 method / url(raw + query) / headers / body / auth，
/// `description`、请求级 `extra`、url 的其它字段与 `extra`、请求头 / query /
/// urlencoded / formdata 的 `disabled` 与 `description` 原样带走。
///
/// 编辑器只展示启用的 query / 表单项：老的禁用项如果不在新列表里，补回末尾；
/// 请求头编辑器会同时展示启用与禁用项，传入 `header_baseline` 时用户删掉的禁用头
/// 不会复活，不传（默认空数组）时兼容旧调用继续保留缺失禁用头。
pub fn Request::with_editor_fields(
  self : Request,
  http_method~ : String,
  url_raw~ : String,
  headers~ : Array[Header],
  query~ : Array[Param],
  body~ : Body?,
  auth~ : Auth?,
  header_baseline~ : Array[String] = [],
) -> Request {
  {
    ..self,
    http_method,
    url: {
      ..self.url,
      raw: url_raw,
      query: merge_params(self.url.query, query),
    },
    headers: merge_headers(self.headers, headers, baseline=header_baseline),
    body: merge_body(self.body, body),
    auth: merge_auth(self.auth, auth),
  }
}

///|
/// 新 header 列表 + 老的元数据（`description` / `extra`）、老的禁用项。
/// 两轮 1-to-1 匹配避免禁用项元数据丢失；`baseline` 控制删除防复活。
fn merge_headers(
  old : Array[Header],
  next : Array[Header],
  baseline~ : Array[String] = [],
) -> Array[Header] {
  let used = Array::make(old.length(), false)
  let out : Array[Header] = []
  for h in next {
    let mut reused = -1
    for i = 0; i < old.length(); i = i + 1 {
      if !used[i] && old[i].disabled == h.disabled && old[i].key == h.key {
        reused = i
        break
      }
    }
    if reused < 0 {
      for i = 0; i < old.length(); i = i + 1 {
        if !used[i] && old[i].key == h.key {
          reused = i
          break
        }
      }
    }
    if reused >= 0 {
      used[reused] = true
      let prev = old[reused]
      out.push({
        ..h,
        description: match h.description {
          Some(_) => h.description
          None => prev.description
        },
        extra: if h.extra.is_empty() {
          prev.extra
        } else if prev.extra.is_empty() {
          h.extra
        } else {
          let combined = prev.extra.copy()
          for k, v in h.extra {
            combined.set(k, v)
          }
          combined
        },
      })
    } else {
      out.push(h)
    }
  }
  for i, prev in old {
    if prev.disabled && !used[i] && !baseline.contains(prev.key) {
      out.push(prev)
    }
  }
  out
}

///|
fn is_editor_supported_body_mode(mode : String) -> Bool {
  match mode {
    "none" | "raw" | "urlencoded" | "formdata" | "file" | "graphql" => true
    _ => false
  }
}

///|
/// 同 mode 的 body 保留老的 `extra`（Postman 的 `options` 等）以及 `urlencoded` /
/// `formdata` 的禁用项与元数据；编辑器不认识的 body mode 在 `next == None` 时原样保留。
fn merge_body(old : Body?, next : Body?) -> Body? {
  match next {
    None =>
      match old {
        Some(prev) if !is_editor_supported_body_mode(prev.mode) => Some(prev)
        _ => None
      }
    Some(b) =>
      match old {
        Some(prev) if prev.mode == b.mode =>
          Some({
            ..b,
            urlencoded: merge_params(prev.urlencoded, b.urlencoded),
            formdata: merge_params(prev.formdata, b.formdata),
            extra: if b.extra.is_empty() {
              prev.extra
            } else if prev.extra.is_empty() {
              b.extra
            } else {
              let combined = prev.extra.copy()
              for k, v in b.extra {
                combined.set(k, v)
              }
              combined
            },
          })
        _ => Some(b)
      }
  }
}

///|
fn is_editor_supported_auth_type(type_ : String) -> Bool {
  match type_.trim().to_lower() {
    "" | "noauth" | "bearer" | "basic" | "apikey" => true
    _ => false
  }
}

///|
/// 保留编辑器不认识的 auth 类型（如 `oauth2` / `awsv4`），以及未改动参数时
/// Postman 数组写法的 `extra`；参数被改过则去掉旧数组块，让新 `params` 生效。
fn merge_auth(old : Auth?, next : Auth?) -> Auth? {
  match next {
    None =>
      match old {
        Some(prev) if !is_editor_supported_auth_type(prev.type_) => Some(prev)
        _ => None
      }
    Some(a) =>
      match old {
        Some(prev) if prev.type_ == a.type_ && a.extra.is_empty() =>
          if a.params == prev.params {
            Some({ ..a, extra: prev.extra, })
          } else {
            let kept = prev.extra.copy()
            kept.remove(prev.type_)
            Some({ ..a, extra: kept, })
          }
        _ => Some(a)
      }
  }
}
