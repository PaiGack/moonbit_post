///|
/// P3 详情面板的行构造：请求区 + 响应区，响应区支持三种视图
/// （`body` / `headers` / `raw`），`body` 里再做 JSON 树形折叠 + 语法着色、
/// 二进制十六进制 dump、大响应 64KB 截断提示。
///
/// 全部是纯函数（不碰终端）：`render.mbt` 拿结果画，`keys.mbt` 拿结果做折叠落点。

///|
/// 响应视图：`body` / `headers` / `raw` / `timeline` 四档，`r` 按此顺序循环切换。
#derive(Eq, Debug)
pub(all) enum ResponseView {
  Body
  Headers
  Raw
  Timeline
}

///|
pub fn ResponseView::next(self : ResponseView) -> ResponseView {
  match self {
    Body => Headers
    Headers => Raw
    Raw => Timeline
    Timeline => Body
  }
}

///|
pub fn ResponseView::label(self : ResponseView) -> String {
  match self {
    Body => "body"
    Headers => "headers"
    Raw => "raw"
    Timeline => "timeline"
  }
}

///|
/// 请求内容标签：`params` / `body` / `auth` / `headers` / `settings` 浏览态与编辑态
/// 共用同一组单选展开；`curl` 只在浏览态出现（编辑态表单里没有它）。
#derive(Eq, Debug)
pub(all) enum RequestTab {
  Params
  Body
  Auth
  Headers
  Ws
  Settings
  Curl
}

///|
pub fn RequestTab::label(self : RequestTab) -> String {
  match self {
    Params => "params"
    Body => "body"
    Auth => "auth"
    Headers => "headers"
    Ws => "ws"
    Settings => "settings"
    Curl => "curl"
  }
}

///|
/// settings 标签文本：`[+ settings]` / `[- settings]`。
pub fn settings_tab_label(shown : Bool) -> String {
  let mark = if shown { "-" } else { "+" }
  "[\{mark} settings]"
}

///|
/// ws 标签文本：`[+ ws]` / `[- ws]`（有发送内容时带字节数 `[- ws (13)]`）。
pub fn ws_tab_label(shown : Bool, message_bytes : Int32) -> String {
  let mark = if shown { "-" } else { "+" }
  if message_bytes > 0 {
    "[\{mark} ws (\{message_bytes})]"
  } else {
    "[\{mark} ws]"
  }
}

///|
/// curl 标签文本：`[+ curl]` / `[- curl]`。
pub fn curl_tab_label(shown : Bool) -> String {
  let mark = if shown { "-" } else { "+" }
  "[\{mark} curl]"
}

///|
/// auth 标签文本：`[+ auth]` / `[- auth (bearer)]`。
///
/// 认证类型直接挂在标签上；标签行放不下时走水平滚动（见 `tab_strip.mbt`），
/// 不砍标签文字。
pub fn auth_tab_label(shown : Bool, auth : AuthConfig) -> String {
  let mark = if shown { "-" } else { "+" }
  if auth.auth_type == AuthType::NoAuth {
    "[\{mark} auth]"
  } else {
    "[\{mark} auth (\{auth.auth_type.label()})]"
  }
}

///|
/// body 标签文本：`[+ body (none)]` / `[+ body (raw)]` / `[+ body (urlencoded)]` /
/// `[+ body (formdata)]` / `[+ body (file)]`，空 raw 为 `[+ body (empty)]`。
///
/// body 模式直接挂在标签上（与编辑态的 `[raw v]` 下拉同一口径）；`raw` 的语言
/// 仍由展开后首行的只读徽标给出。标签行放不下时走水平滚动。
pub fn body_tab_label(shown : Bool, body : BodyConfig) -> String {
  let mark = if shown { "-" } else { "+" }
  match body.mode {
    BodyMode::None => "[\{mark} body (none)]"
    BodyMode::Raw =>
      if body.raw == "" {
        "[\{mark} body (empty)]"
      } else {
        "[\{mark} body (raw)]"
      }
    BodyMode::Json => "[\{mark} body (json)]"
    BodyMode::Xml => "[\{mark} body (xml)]"
    BodyMode::UrlEncoded => "[\{mark} body (urlencoded)]"
    BodyMode::FormData => "[\{mark} body (formdata)]"
    BodyMode::File => "[\{mark} body (file)]"
    BodyMode::GraphQL => "[\{mark} body (graphql)]"
  }
}

///|
/// params 标签文本：`[+ params]` / `[- params (2)]`。
pub fn params_tab_label(shown : Bool, count : Int32) -> String {
  tab_label(shown, "params", if count > 0 { Some(count) } else { None })
}

///|
/// headers 标签文本：有内置头时显示 `自定义+内置`（如 `[+ headers (1+6)]` / `[- headers (0+5)]`），
/// 无内置头时退回 `[+ headers (n)]` / `[+ headers]`。
pub fn headers_tab_label(
  shown : Bool,
  explicit_count : Int32,
  builtin_count~ : Int32 = 0,
  has_builtin~ : Bool = false,
) -> String {
  let mark = if shown { "-" } else { "+" }
  if has_builtin || builtin_count > 0 {
    "[\{mark} headers (\{explicit_count}+\{builtin_count})]"
  } else {
    tab_label(
      shown,
      "headers",
      if explicit_count > 0 {
        Some(explicit_count)
      } else {
        None
      },
    )
  }
}

///|
/// 内置请求头折叠/展开行文本：`[+ builtin (n)]` / `[- builtin (n)]`。
pub fn builtin_headers_toggle_label(
  show_builtin : Bool,
  builtin_count : Int32,
) -> String {
  let mark = if show_builtin { "-" } else { "+" }
  "[\{mark} builtin (\{builtin_count})]"
}

///|
/// 请求区内容标签文本（浏览态）：`params` / `body` / `auth` / `headers` / (`ws`) / `curl`。
///
/// 渲染（`request_lines_for`）与鼠标命中（`AppState::select_request_tab_at_col`）
/// 共用这一份，避免两处各拼一遍标签文字导致列宽错位。
pub fn request_tab_labels(
  request : PreparedRequest,
  tab : RequestTab?,
) -> Array[(RequestTab, String)] {
  let entries = request.effective_header_entries()
  let (active_custom, active_builtin, builtin_total) = header_counts(entries)
  let body_cfg = request_body_config(request)
  let out : Array[(RequestTab, String)] = [
    (
      RequestTab::Params,
      params_tab_label(
        tab == Some(RequestTab::Params),
        request.query_params.length(),
      ),
    ),
    (RequestTab::Body, body_tab_label(tab == Some(RequestTab::Body), body_cfg)),
    (
      RequestTab::Auth,
      auth_tab_label(tab == Some(RequestTab::Auth), request.auth),
    ),
    (
      RequestTab::Headers,
      headers_tab_label(
        tab == Some(RequestTab::Headers),
        active_custom,
        builtin_count=active_builtin,
        has_builtin=builtin_total > 0,
      ),
    ),
  ]
  // 只有 ws 请求才有 `ws` 标签，排在 `settings` 前面
  if request.is_websocket() {
    out.push(
      (
        RequestTab::Ws,
        ws_tab_label(
          tab == Some(RequestTab::Ws),
          @utf8.encode(request.ws_message).length(),
        ),
      ),
    )
  }
  out.push(
    (
      RequestTab::Settings,
      settings_tab_label(tab == Some(RequestTab::Settings)),
    ),
  )
  out.push((RequestTab::Curl, curl_tab_label(tab == Some(RequestTab::Curl))))
  out
}

///|
/// 请求体配置：老数据只有 `body` 字符串、`body_config.mode` 还是 `none` 时补成 `raw`。
pub fn request_body_config(request : PreparedRequest) -> BodyConfig {
  if request.body_config.mode == BodyMode::None &&
    request.body is Some(b) &&
    b != "" {
    { ..BodyConfig::none(), mode: BodyMode::Raw, raw: b, }
  } else {
    request.body_config
  }
}

///|
/// 响应区内容标签文本：`body` / `headers` / `raw` / `timeline`（带计数 / 空态）。
pub fn response_tab_labels(
  response : ResponseState,
  view : ResponseView?,
) -> Array[(ResponseView, String)] {
  let header_count = match response {
    Received(outcome) => Some(outcome.headers.length())
    Streaming(outcome) => Some(outcome.headers.length())
    Ws(outcome) => Some(outcome.headers.length())
    _ => None
  }
  let body_count = match response {
    Received(outcome) => if outcome.body.is_empty() { Some(0) } else { None }
    Streaming(outcome) => if outcome.events.is_empty() { Some(0) } else { None }
    Ws(outcome) => if outcome.frames.is_empty() { Some(0) } else { None }
    _ => None
  }
  let out : Array[(ResponseView, String)] = []
  for v in response_view_tabs() {
    let count = match v {
      Body => body_count
      Headers => header_count
      Raw | Timeline => None
    }
    out.push((v, tab_label(view == Some(v), v.label(), count)))
  }
  out
}

///|
/// 四个响应视图在标签行上的顺序。
pub fn response_view_tabs() -> Array[ResponseView] {
  [
    ResponseView::Body,
    ResponseView::Headers,
    ResponseView::Raw,
    ResponseView::Timeline,
  ]
}

///|
/// `[- 当前显示] [+ 未显示]` 标签：请求区与响应区共用同一套语法，
/// 组内单选展开，点击其中一个即显示它、隐藏其它。
///
/// `count` 为 `Some(n)` 时附 `(n)`（如 `headers (5)`）；`body` 空时显示 `body (empty)`。
pub fn tab_label(shown : Bool, name : String, count : Int32?) -> String {
  let mark = if shown { "-" } else { "+" }
  let suffix = match count {
    Some(n) if n > 0 => " (\{n})"
    Some(_) => " (empty)"
    None => ""
  }
  "[\{mark} \{name}\{suffix}]"
}

///|
/// 标签行下方的横线，把标签与内容视觉隔开。
pub fn separator_line(width : Int32) -> DetailLine {
  DetailLine::plain(String::make(max(width, 1), '─'), style_dim)
}

///|
/// 响应区第 0 行固定分隔线：`── response ───────────...`。
/// 位置由 `Layout` 固定，不随请求/响应标签选择漂移。
pub fn response_divider_line(_leading_space : Bool) -> DetailLine {
  DetailLine::plain("── response ──", style_title)
}

///|
/// 只解析 / 展示响应体的前 64KB（方案 §4.3）。
pub let max_body_preview_bytes : Int32 = 65536

///|
/// 二进制响应只给前 512 字节的十六进制。
pub let max_binary_preview_bytes : Int32 = 512

///|
/// 详情面板里响应区的渲染选项。
pub(all) struct ResponseRenderOptions {
  view : ResponseView?
  /// 折叠的 JSON 节点路径集合
  folds : Map[String, Unit]
}

///|
/// 请求区固定头部行数：有展开标签时 4 行（请求行 + URI 行 + 标签行 + 横线），
/// 全部折叠时 3 行（请求行 + URI 行 + 标签行）。
pub fn request_header_rows(tab : RequestTab?) -> Int32 {
  if tab is None {
    3
  } else {
    4
  }
}

///|
/// 响应区固定头部行数：`Idle` 时状态并入第 0 行（展开 3 行 / 折叠 2 行）；
/// 其余状态展开 4 行 / 折叠 3 行。
pub fn response_header_rows(
  response : ResponseState,
  view~ : ResponseView? = Some(ResponseView::Body),
) -> Int32 {
  let base = match response {
    Idle => 3
    Sending | Failed(_) | Received(_) | Streaming(_) | Ws(_) => 4
  }
  if view is None {
    base - 1
  } else {
    base
  }
}

///|
/// 浏览态 `headers` 内容行的交互目标类型。
#derive(Eq, Debug)
pub(all) enum RequestHeaderRowTarget {
  BuiltinToggle
  BuiltinRow(String)
  CustomRow(Int32)
}

///|
/// 请求头启用状态标记：`[*]` 启用 / `[ ]` 禁用。
pub fn header_enabled_box(enabled : Bool) -> String {
  if enabled {
    "[*] "
  } else {
    "[ ] "
  }
}

///|
/// 构造 `headers` 内容区的行列表及每行对应的交互目标（渲染与命中复用同一套布局）：
/// - 内置请求头始终在最前面（`[± builtin (n)]` + 条目，不再按来源细分小标题）
/// - 被启用的自定义头覆盖的内置头显示为阴影并带 `(overridden)`
/// - 内置和自定义两组标签（`[± builtin (n)]` / `[custom]`）始终显示，组内为空时不显示
/// - 内置和自定义请求头均带 `[*]` / `[ ]` 启用勾选框
fn build_request_header_rows(
  request : PreparedRequest,
  show_builtin : Bool,
  show_secrets~ : Bool = false,
) -> (Array[DetailLine], Array[RequestHeaderRowTarget?], Int32) {
  let entries = request.effective_header_entries()
  let (custom_headers, builtin_headers) = split_header_entries(entries)
  let lines : Array[DetailLine] = []
  let targets : Array[RequestHeaderRowTarget?] = []
  if custom_headers.is_empty() && builtin_headers.is_empty() {
    lines.push(DetailLine::plain("(none)", style_dim))
    targets.push(None)
    return (lines, targets, 2)
  }
  let mut key_width = 0
  for entry in custom_headers {
    key_width = max(key_width, display_width(entry.key))
  }
  if show_builtin {
    for entry in builtin_headers {
      key_width = max(key_width, display_width(entry.key))
    }
  }
  key_width = min(key_width, max_table_key_width)
  let pad_width = max(key_width + 2, 2)
  // 1. 内置请求头始终在最前面（组名行滚动时会吸顶，见 `sticky.mbt`）
  if !builtin_headers.is_empty() {
    lines.push(
      DetailLine::group_label_line([
        Span::new(
          builtin_headers_toggle_label(show_builtin, builtin_headers.length()),
          if show_builtin {
            style_active
          } else {
            style_dim
          },
        ),
      ]),
    )
    targets.push(Some(RequestHeaderRowTarget::BuiltinToggle))
    if show_builtin {
      for entry in builtin_headers {
        let (shown_key, shown_value) = displayed_header_entry(
          entry,
          request.auth,
          show_secrets,
        )
        let head = pad_to_width(
          truncate_to_width(shown_key, key_width),
          pad_width,
        )
        let box = header_enabled_box(entry.enabled)
        let shadowed = !entry.enabled || entry.overridden
        let spans : Array[Span] = if shadowed {
          let s : Array[Span] = [
            Span::new(box, style_dim),
            Span::new(head, style_dim),
            Span::new(shown_value, style_dim),
          ]
          if entry.overridden {
            s.push(Span::new("  (overridden)", style_dim))
          }
          s
        } else {
          [
            Span::new(box, style_default),
            Span::new(head, style_default),
            Span::new(shown_value, header_style(shown_value)),
          ]
        }
        lines.push(DetailLine::new(spans, None))
        targets.push(Some(RequestHeaderRowTarget::BuiltinRow(entry.key)))
      }
    }
  }
  // 2. 自定义请求头在内置请求头之后，分组标签始终显示
  if !custom_headers.is_empty() {
    lines.push(DetailLine::group_label_line([Span::new("[custom]", style_dim)]))
    targets.push(None)
  }
  for index, entry in custom_headers {
    let head = pad_to_width(truncate_to_width(entry.key, key_width), pad_width)
    let box = header_enabled_box(entry.enabled)
    if entry.enabled {
      lines.push(
        DetailLine::new(
          [
            Span::new(box, style_added),
            Span::new(head, style_key),
            Span::new(entry.value, header_style(entry.value)),
          ],
          None,
        ),
      )
    } else {
      lines.push(
        DetailLine::new(
          [
            Span::new(box, style_dim),
            Span::new(head, style_dim),
            Span::new(entry.value, style_dim),
          ],
          None,
        ),
      )
    }
    targets.push(Some(RequestHeaderRowTarget::CustomRow(index)))
  }
  (lines, targets, pad_width)
}

///|
/// 浏览态 `headers` 内容区第 `content_row` 行对应的交互目标（`0` 起）。
pub fn request_header_row_target(
  details : DetailSource,
  show_builtin : Bool,
  content_row : Int32,
  show_secrets~ : Bool = false,
) -> RequestHeaderRowTarget? {
  match details.request {
    Some(request) => {
      let (_, targets, _) = build_request_header_rows(
        request,
        show_builtin,
        show_secrets~,
      )
      if content_row >= 0 && content_row < targets.length() {
        targets[content_row]
      } else {
        None
      }
    }
    None => None
  }
}

///|
/// 浏览态 `headers` 内容区中 key 列的补齐宽度（用于双击进入编辑时区分 key / value）。
pub fn request_header_pad_width(
  details : DetailSource,
  show_builtin : Bool,
  show_secrets~ : Bool = false,
) -> Int32 {
  match details.request {
    Some(request) => {
      let (_, _, pad_width) = build_request_header_rows(
        request,
        show_builtin,
        show_secrets~,
      )
      pad_width
    }
    None => 2
  }
}

///|
/// 请求区骨架行：一条请求都没有（空工作区）或过滤没命中时也画出
/// `── request ──` 模板，并提示 `a` 新建 / `o` 导入，
/// 不让右栏「req」那块看起来缺了一截。固定三行：标题行 + 两行提示。
pub fn request_placeholder_lines(
  filtered~ : Bool = false,
  max_width~ : Int32 = 57,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = [request_title_line("", max_width~)]
  if filtered {
    lines.push(DetailLine::plain("(no match)", style_dim))
    lines.push(
      DetailLine::new(
        [Span::new("esc", style_key), Span::new(" clear filter", style_default)],
        None,
      ),
    )
  } else {
    lines.push(DetailLine::plain("(no request yet)", style_dim))
    lines.push(
      DetailLine::new(
        [
          Span::new("[a]", style_key),
          Span::new(" new request", style_default),
          Span::new("  ·  ", style_dim),
          Span::new("[o]", style_key),
          Span::new(" import file", style_default),
        ],
        None,
      ),
    )
  }
  lines
}

///|
/// `raw` body 的语言标签：`json` / `xml` / `html` / `text`，展开后首行
/// 的只读徽标 `[json]` 用它（标签上只到 `[+ body (raw)]`）。
///
/// 判定优先用显式 `raw_language`，没配就按 body 内容推断（与 `BodyConfig::content_type` 同口径）。
pub fn raw_body_language_label(body : BodyConfig) -> String {
  match body.raw_language {
    Some(lang) =>
      match lang.trim().to_lower() {
        "json" => "json"
        "xml" => "xml"
        "html" => "html"
        "text" => "text"
        _ => "text"
      }
    None =>
      match detect_body_content_type(Some(body.raw)) {
        Some(ct) if ct.contains("json") => "json"
        Some(ct) if ct.contains("xml") => "xml"
        Some(ct) if ct.contains("html") => "html"
        _ => "text"
      }
  }
}

///|
/// `raw` body 的只读语言徽标行（`[json]` / `[xml]`，不参与编辑）：标签上只到
/// `[+ body (raw)]`，语言这一层细节展开后看首行。
pub fn raw_body_badge_line(body : BodyConfig) -> DetailLine {
  DetailLine::new(
    [
      Span::new("[", style_title),
      Span::new(raw_body_language_label(body), style_active),
      Span::new("]", style_title),
    ],
    None,
  )
}

///|
/// 请求区文本行（`request` 面板）：`── request · /<path> ──` 标题行 +
/// `[METHOD] <url>` 请求行 + 标签行 + （展开时）横线 + 当前标签内容。
///
/// `tab` 为 `None` 时 `body` 与 `headers` 同时折叠；`max_rows` 是请求区可视行数。
pub fn request_lines_for(
  details : DetailSource,
  tab~ : RequestTab? = Some(RequestTab::Body),
  max_rows~ : Int32 = 6,
  max_width~ : Int32 = 57,
  folds~ : Map[String, Unit] = Map([]),
  show_builtin~ : Bool = false,
  show_secrets~ : Bool = false,
  tab_hscroll~ : Int32 = 0,
  send_reserve~ : Int32 = 0,
) -> Array[DetailLine] {
  ignore(max_rows)
  let lines : Array[DetailLine] = []
  match details.request {
    Some(request) => {
      let banner_style = if details.undefined_vars.is_empty() {
        style_title
      } else {
        style_warn
      }
      // 第 0 行：请求标题行（`── request · /<path> ──`）
      lines.push(
        request_title_line(details.path, max_width~, style=banner_style),
      )
      // 第 1 行：[METHOD] URL 同行（右侧留 send_reserve 列给 `[SEND]`）
      lines.push(
        request_line(
          request.http_method,
          request.url,
          if details.undefined_vars.is_empty() {
            style_default
          } else {
            style_warn
          },
          max_width=Some(max(max_width - send_reserve, 1)),
        ),
      )
      // 第 2 行：`[+ params]  [- body]  [+ auth]  [+ headers (自定义+内置)]` 标签行（支持同时折叠）
      let body_cfg = request_body_config(request)
      let tabs = request_tab_labels(request, tab).map(fn(t) {
        (t.1, tab == Some(t.0))
      })
      lines.push(tab_row_line(tabs, max_width, tab_hscroll))
      // 第 3 行起：仅在有标签展开时画横线与内容
      match tab {
        Some(RequestTab::Headers) => {
          lines.push(separator_line(1))
          let (hdr_lines, _, _) = build_request_header_rows(
            request,
            show_builtin,
            show_secrets~,
          )
          for row in hdr_lines {
            lines.push(row)
          }
        }
        Some(RequestTab::Body) => {
          lines.push(separator_line(1))
          match body_cfg.mode {
            BodyMode::None =>
              lines.push(DetailLine::plain("- body (none)", style_dim))
            BodyMode::Raw =>
              if body_cfg.raw != "" {
                lines.push(raw_body_badge_line(body_cfg))
                emit_structured_body_lines(lines, body_cfg.raw, "req:$", folds)
              } else {
                lines.push(DetailLine::plain("- body (empty)", style_dim))
              }
            BodyMode::Json | BodyMode::Xml => {
              let label = if body_cfg.mode == BodyMode::Json {
                "json"
              } else {
                "xml"
              }
              lines.push(
                DetailLine::new(
                  [
                    Span::new("[", style_title),
                    Span::new(label, style_active),
                    Span::new("]", style_title),
                  ],
                  None,
                ),
              )
              if body_cfg.raw == "" {
                lines.push(DetailLine::plain("(empty)", style_dim))
              } else {
                let format = if body_cfg.mode == BodyMode::Json {
                  JsonFormat
                } else {
                  XmlFormat
                }
                let (preview, _) = body_tree_preview_lines(
                  format,
                  body_cfg.raw,
                  folds,
                )
                if preview.is_empty() {
                  for line in body_cfg.raw.split("\n") {
                    lines.push(DetailLine::plain(trim_cr(line), style_default))
                  }
                } else {
                  for line in preview {
                    lines.push(line)
                  }
                }
              }
            }
            BodyMode::UrlEncoded => {
              lines.push(
                DetailLine::new(
                  [
                    Span::new("[", style_title),
                    Span::new("urlencoded", style_active),
                    Span::new("]", style_title),
                  ],
                  None,
                ),
              )
              if body_cfg.urlencoded.is_empty() {
                lines.push(DetailLine::plain("(empty)", style_dim))
              } else {
                for row in table_lines(body_cfg.urlencoded) {
                  lines.push(row)
                }
              }
            }
            BodyMode::FormData => {
              lines.push(
                DetailLine::new(
                  [
                    Span::new("[", style_title),
                    Span::new("formdata", style_active),
                    Span::new("]", style_title),
                  ],
                  None,
                ),
              )
              if body_cfg.formdata.is_empty() {
                lines.push(DetailLine::plain("(empty)", style_dim))
              } else {
                let rows = body_cfg.formdata.map(fn(f) {
                  match f.kind {
                    Text => (f.key, f.value)
                    File => (f.key, "[file] " + f.value)
                  }
                })
                for row in table_lines(rows) {
                  lines.push(row)
                }
              }
            }
            BodyMode::File => {
              lines.push(
                DetailLine::new(
                  [
                    Span::new("[", style_title),
                    Span::new("file", style_active),
                    Span::new("]", style_title),
                  ],
                  None,
                ),
              )
              if body_cfg.file_src.trim().is_empty() {
                lines.push(DetailLine::plain("(empty)", style_dim))
              } else {
                for row in table_lines([("src", body_cfg.file_src)]) {
                  lines.push(row)
                }
              }
            }
            BodyMode::GraphQL => {
              lines.push(
                DetailLine::new(
                  [
                    Span::new("[", style_title),
                    Span::new("graphql", style_active),
                    Span::new("]", style_title),
                  ],
                  None,
                ),
              )
              if body_cfg.is_empty() {
                lines.push(DetailLine::plain("(empty)", style_dim))
              } else {
                for row in table_lines(body_cfg.graphql_rows()) {
                  lines.push(row)
                }
                match graphql_variables_error(body_cfg.graphql_variables) {
                  Some(message) =>
                    lines.push(DetailLine::plain("! " + message, style_warn))
                  None => ()
                }
              }
            }
          }
        }
        Some(RequestTab::Auth) => {
          lines.push(separator_line(1))
          let auth = request.auth
          let type_spans : Array[Span] = [
            Span::new("[", style_title),
            Span::new(auth.auth_type.label(), style_active),
            Span::new("]", style_title),
          ]
          if auth.auth_type != AuthType::NoAuth {
            type_spans.push(Span::new("  ", style_default))
            type_spans.push(
              Span::new(auth_secrets_toggle_label(show_secrets), style_active),
            )
          }
          lines.push(DetailLine::new(type_spans, None))
          let auth = if show_secrets { auth } else { auth.masked() }
          match auth.auth_type {
            NoAuth => ()
            Bearer =>
              for row in table_lines([("token", auth.token)]) {
                lines.push(row)
              }
            Basic =>
              for
                row in table_lines([
                  ("username", auth.username),
                  ("password", auth.password),
                ]) {
                lines.push(row)
              }
            ApiKey =>
              for
                row in table_lines([
                  ("in", auth.in_location),
                  ("key", auth.key),
                  ("value", auth.value),
                ]) {
                lines.push(row)
              }
          }
        }
        Some(RequestTab::Params) => {
          lines.push(separator_line(1))
          if request.query_params.is_empty() {
            lines.push(DetailLine::plain("(none)", style_dim))
          } else {
            for row in table_lines(request.query_params) {
              lines.push(row)
            }
          }
        }
        Some(RequestTab::Ws) => {
          lines.push(separator_line(1))
          lines.push(
            DetailLine::new(
              [
                Span::new("> ", style_title),
                Span::new("send message", style_dim),
              ],
              None,
            ),
          )
          if request.ws_message == "" {
            lines.push(DetailLine::plain("  (empty)", style_dim))
          } else {
            for line in request.ws_message.split("\n") {
              lines.push(DetailLine::plain("  " + trim_cr(line), style_default))
            }
          }
          if !request.ws_presets.is_empty() {
            lines.push(
              DetailLine::plain(
                "  presets (\{request.ws_presets.length()})",
                style_dim,
              ),
            )
            for preset in request.ws_presets {
              let first = match preset.split("\n").next() {
                Some(line) => trim_cr(line)
                None => ""
              }
              lines.push(
                DetailLine::plain(
                  "  · " + truncate_to_width(first, 40),
                  style_default,
                ),
              )
            }
          }
        }
        Some(RequestTab::Settings) => {
          lines.push(separator_line(1))
          let settings = request.request_settings
          let defaults = RequestLimits::default()
          let rows : Array[(String, String, Bool)] = [
            (
              "timeout_ms",
              settings.timeout_ms.unwrap_or(defaults.timeout_ms).to_string(),
              settings.timeout_ms is Some(_),
            ),
            (
              "connect_timeout_ms",
              settings.connect_timeout_ms
              .unwrap_or(defaults.connect_timeout_ms)
              .to_string(),
              settings.connect_timeout_ms is Some(_),
            ),
            (
              "max_body_bytes",
              settings.max_body_bytes
              .unwrap_or(defaults.max_body_bytes)
              .to_string(),
              settings.max_body_bytes is Some(_),
            ),
            (
              "verify_tls",
              settings.verify_tls.unwrap_or(defaults.verify_tls).to_string(),
              settings.verify_tls is Some(_),
            ),
            (
              "follow_redirects",
              settings.follow_redirects
              .unwrap_or(defaults.follow_redirects)
              .to_string(),
              settings.follow_redirects is Some(_),
            ),
          ]
          for (label, value, overridden) in rows {
            let spans : Array[Span] = [
              Span::new("\{label}: ", style_key),
              Span::new(
                value,
                if overridden {
                  style_active
                } else {
                  style_dim
                },
              ),
            ]
            if !overridden {
              spans.push(Span::new("  (default)", style_dim))
            }
            lines.push(DetailLine::new(spans, None))
          }
          lines.push(
            DetailLine::new(
              [
                Span::new("s", style_key),
                Span::new(" edit request settings", style_dim),
              ],
              None,
            ),
          )
        }
        Some(RequestTab::Curl) => {
          lines.push(separator_line(1))
          let curl_text = if show_secrets {
            details.curl_text
          } else {
            match details.masked_curl_text {
              Some(masked) => Some(masked)
              None => details.curl_text
            }
          }
          match curl_text {
            Some(text) =>
              for line in text.split("\n") {
                lines.push(DetailLine::plain(trim_cr(line), style_default))
              }
            None => lines.push(DetailLine::plain("(none)", style_dim))
          }
        }
        None => ()
      }
      // 未定义变量告警压成 dim 单行放在内容末尾，不抢标签位置
      if !details.undefined_vars.is_empty() {
        lines.push(
          DetailLine::plain(
            "undefined vars: \{details.undefined_vars.join(", ")}",
            style_warn,
          ),
        )
      }
    }
    None =>
      match details.message {
        Some(message) => {
          lines.push(DetailLine::plain(details.name, style_title))
          lines.push(DetailLine::plain(message, style_dim))
        }
        None => lines.push(DetailLine::plain(details.name, style_title))
      }
  }
  lines
}

///|
/// 构造 `── request · /<path> ──` 标题行（请求在工作区树里的路径；顶层请求
/// 也带前导 `/`，如 `/health`、`/auth/login`；空路径画 `── request ──`）。
pub fn request_title_line(
  path : String,
  max_width~ : Int32 = 57,
  style~ : Style = style_title,
) -> DetailLine {
  let p = path.trim().to_owned()
  if p == "" {
    return DetailLine::plain("── request ──", style)
  }
  let full = if p.has_prefix("/") { p } else { "/" + p }
  let budget = max(max_width - 17, 4)
  let shown = truncate_keep_tail(full, budget)
  DetailLine::plain("── request · \{shown} ──", style)
}

///|
/// 请求行：`── request  [POST] ───`（`url` 非空时兼容旧格式）。
pub fn request_banner_line(
  http_method : String,
  url : String,
  style~ : Style = style_title,
) -> DetailLine {
  let label = if url == "" {
    "request  [\{http_method.to_upper()}]"
  } else {
    "[\{http_method.to_upper()}] \{truncate_keep_tail(url, 200)}"
  }
  let banner = "── \{label} ──"
  DetailLine::plain(banner, style)
}

///|
/// 请求 headers 最多直接显示几行。
pub let max_header_rows : Int32 = 4

///|
/// 响应区文本行（`response` 面板）：
/// 第 0 行固定分隔线 `── response ───`，第 1 行状态行（三态常驻，不重复键位提示），
/// 第 2 行 `[- body]  [+ headers (n)]  [+ raw]` 标签行，第 3 行横线，其后是内容。
/// 分隔线位置由 `Layout` 固定，不随请求/响应标签选择漂移。
pub fn response_lines_for(
  details : DetailSource?,
  response : ResponseState,
  opts : ResponseRenderOptions,
  leading_space~ : Bool = true,
  preview_bytes~ : Int32 = max_body_preview_bytes,
  wrap_width~ : Int32 = 0,
  tab_width~ : Int32 = 0,
  tab_hscroll~ : Int32 = 0,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let prefix = ""
  let status_style = response_style(response)
  match response {
    Idle => {
      let text = match details {
        Some(details) =>
          if details.request is Some(_) {
            "● idle"
          } else {
            "● idle  (no selection)"
          }
        None => "● idle  (no selection)"
      }
      lines.push(
        DetailLine::new(
          [
            Span::new("── response  ", style_title),
            Span::new(text + " ", style_dim),
          ],
          None,
        ),
      )
    }
    Sending => {
      lines.push(response_divider_line(leading_space))
      lines.push(DetailLine::plain(prefix + "◌ sending...", style_modified))
    }
    Failed(message) => {
      lines.push(response_divider_line(leading_space))
      lines.push(
        DetailLine::plain(prefix + "✗ failed: \{message}", style_removed),
      )
    }
    Received(outcome) => {
      lines.push(response_divider_line(leading_space))
      let status = "\{outcome.status} \{outcome.reason}"
      let metrics = pad_to_width("\{outcome.elapsed_ms}ms", 8) +
        "  " +
        human_size(outcome.size())
      lines.push(
        DetailLine::new(
          [
            Span::new(prefix + "● ", status_style),
            Span::new(pad_to_width(status, 14) + "  ", status_style),
            Span::new(metrics, style_dim),
          ],
          None,
        ),
      )
    }
    Ws(outcome) => {
      lines.push(response_divider_line(leading_space))
      let live = if outcome.running { "◍ ws" } else { "● ws" }
      let status = "\{outcome.status} \{outcome.reason}"
      let metrics = "\{outcome.frames.length()} msg  " +
        human_size(outcome.bytes) +
        "  " +
        pad_to_width("\{outcome.elapsed_ms}ms", 8)
      let tail = match outcome.ending {
        Some(text) => "  " + text
        None => ""
      }
      lines.push(
        DetailLine::new(
          [
            Span::new(prefix + live + " ", status_style),
            Span::new(pad_to_width(status, 14) + "  ", status_style),
            Span::new(metrics + tail, style_dim),
          ],
          None,
        ),
      )
    }
    Streaming(outcome) => {
      lines.push(response_divider_line(leading_space))
      let live = if outcome.running { "◍ streaming" } else { "● stream" }
      let status = "\{outcome.status} \{outcome.reason}"
      let metrics = "\{outcome.events.length()} ev  " +
        human_size(outcome.bytes) +
        "  " +
        pad_to_width("\{outcome.elapsed_ms}ms", 8)
      let tail = match outcome.ending {
        Some(text) => "  " + text
        None => ""
      }
      lines.push(
        DetailLine::new(
          [
            Span::new(prefix + live + " ", status_style),
            Span::new(pad_to_width(status, 14) + "  ", status_style),
            Span::new(metrics + tail, style_dim),
          ],
          None,
        ),
      )
    }
  }
  let tabs = response_tab_labels(response, opts.view).map(fn(t) {
    (t.1, opts.view == Some(t.0))
  })
  let width = if tab_width > 0 { tab_width } else { 4096 }
  lines.push(tab_row_line(tabs, width, tab_hscroll))
  match opts.view {
    Some(view) => {
      lines.push(separator_line(1))
      let body_lines = match response {
        Received(outcome) =>
          response_view_lines(outcome, view, opts.folds, preview_bytes~)
        Streaming(outcome) => stream_view_lines(outcome, view, preview_bytes~)
        Ws(outcome) => ws_view_lines(outcome, view, preview_bytes~)
        _ => []
      }
      for line in body_lines {
        let with_prefix = DetailLine::new(
          [Span::new(prefix, style_default), ..line.spans],
          line.fold_path,
        )
        if wrap_width > 0 {
          for wrapped in wrap_detail_line(with_prefix, wrap_width) {
            lines.push(wrapped)
          }
        } else {
          lines.push(with_prefix)
        }
      }
    }
    None => ()
  }
  lines
}

///|
/// 兼容旧入口：请求区 + 响应区拼成一段行（给旧调用点 / 单测）。
pub fn detail_lines_for(
  details : DetailSource,
  response : ResponseState,
  opts : ResponseRenderOptions,
) -> Array[DetailLine] {
  let lines = request_lines_for(details)
  lines.push(DetailLine::empty())
  lines.push(DetailLine::plain("- response", style_title))
  for line in response_lines_for(Some(details), response, opts) {
    lines.push(line)
  }
  lines
}

///|
/// 请求区第一行：`[POST] https://api.example.com/login`。
///
/// 方式放在方括号里、后面留一个空格接完整 url：详情面板一次只看一条请求，
/// 不需要按最长方式补空格对齐——省下来的列留给 url。
pub fn request_line(
  http_method : String,
  url : String,
  style : Style,
  max_width~ : Int32? = None,
) -> DetailLine {
  let label = "[" + http_method.to_upper() + "] "
  let url_limit = match max_width {
    Some(width) => min(max(width - display_width(label), 4), max_url_width)
    None => max_url_width
  }
  DetailLine::new(
    [
      Span::new(
        label,
        if style == style_default {
          style_active
        } else {
          style
        },
      ),
      Span::new(truncate_keep_tail(url, url_limit), style),
    ],
    None,
  )
}

///|
/// 请求 URL 最多显示多少列（超长保留尾部路径）。
let max_url_width : Int32 = 200

///|
/// 一节的小标题：`- headers (2)` / `- body` / `- response`（`count` 为 0 时不带括号）。
pub fn section_line(name : String, count : Int32) -> DetailLine {
  let text = if count > 0 { "- \{name} (\{count})" } else { "- \{name}" }
  DetailLine::plain(text, style_title)
}

///|
/// 计算两列表格左列的对齐宽度（含右侧留白），供渲染与鼠标点击列判定共用。
pub fn table_pad_width(rows : Array[(String, String)]) -> Int32 {
  let mut key_width = 0
  for (key, _) in rows {
    key_width = max(key_width, display_width(key))
  }
  key_width = min(key_width, max_table_key_width)
  max(key_width + 2, 2)
}

///|
/// 两列表格：左列 `key` 按最长的键补齐宽度（上限 24 列，太长的截断），
/// 右列 `value` 紧跟其后。值里还留着 `{{var}}` 的标红。
pub fn table_lines(rows : Array[(String, String)]) -> Array[DetailLine] {
  let pad_width = table_pad_width(rows)
  let key_width = max(pad_width - 2, 0)
  let out : Array[DetailLine] = []
  for (key, value) in rows {
    let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
    out.push(
      DetailLine::new(
        [Span::new(head, style_key), Span::new(value, header_style(value))],
        None,
      ),
    )
  }
  out
}

///|
/// 表格左列最宽多少列（再长就截断，值那一列总要留地方）。
let max_table_key_width : Int32 = 24

///|
/// header 行样式：值里还留着 `{{var}}`（未定义变量原样保留）就标红。
pub fn header_style(value : String) -> Style {
  if value.contains("{{") {
    style_warn
  } else {
    style_default
  }
}

///|
fn trim_cr(view : StringView) -> String {
  let text = view.to_owned()
  if text.has_suffix("\r") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
/// 响应区按当前视图出的一串行（不含状态行）。
pub fn response_view_lines(
  outcome : SendOutcome,
  view : ResponseView,
  folds : Map[String, Unit],
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  match view {
    Headers => response_header_lines(outcome)
    Raw => response_raw_lines(outcome, preview_bytes~)
    Timeline => response_timeline_lines(outcome)
    Body =>
      if looks_binary(outcome) {
        response_binary_lines(outcome)
      } else {
        response_body_lines(outcome, folds, preview_bytes~)
      }
  }
}

///|
/// 流式响应按当前视图出的一串行（不含状态行）。
fn stream_view_lines(
  outcome : StreamOutcome,
  view : ResponseView,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  match view {
    Body => stream_event_lines(outcome, preview_bytes~)
    Headers => stream_header_lines(outcome)
    Raw => stream_raw_lines(outcome)
    Timeline => stream_timeline_lines(outcome)
  }
}

///|
fn stream_header_lines(outcome : StreamOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_default))
  }
  if lines.is_empty() {
    lines.push(DetailLine::plain("(no headers)", style_dim))
  }
  lines
}

///|
fn stream_timeline_lines(outcome : StreamOutcome) -> Array[DetailLine] {
  if outcome.timeline.is_empty() {
    return [DetailLine::plain("(no timeline)", style_dim)]
  }
  let lines : Array[DetailLine] = []
  for entry in outcome.timeline {
    let (prefix, style) = match entry.kind {
      TimelineKind::Info => ("* ", style_dim)
      TimelineKind::Request => ("> ", style_added)
      TimelineKind::Response => ("< ", style_modified)
    }
    lines.push(DetailLine::plain(prefix + entry.text, style))
  }
  lines
}

///|
/// 事件列表视图：一条事件一行标题（序号 + 事件名 + 相对到达时刻），
/// `data` 是 JSON 就按树形展开，否则原样按行铺；内容缩进 4 格挂在标题下面。
fn stream_event_lines(
  outcome : StreamOutcome,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  if outcome.dropped > 0 {
    lines.push(
      DetailLine::plain(
        "… 前面 \{outcome.dropped} 条已丢弃（只保留最近 \{max_stream_events} 条）",
        style_dim,
      ),
    )
  }
  if outcome.events.is_empty() {
    lines.push(
      DetailLine::plain(
        if outcome.running {
          "(waiting for events...)"
        } else {
          "(no events)"
        },
        style_dim,
      ),
    )
    return lines
  }
  let mut budget = preview_bytes
  let mut index = outcome.dropped
  for event in outcome.events {
    if budget <= 0 {
      lines.push(
        DetailLine::plain("… 预览到上限，按 m 加载更多", style_dim),
      )
      break
    }
    index = index + 1
    let head = "#\{index}  event: \{event.event}   +\{format_event_time(event.at_ms)}"
    lines.push(DetailLine::plain(head, style_key))
    if event.id is Some(id) {
      lines.push(DetailLine::plain("    id: " + id, style_dim))
    }
    match event.retry {
      Some(ms) => lines.push(DetailLine::plain("    retry: \{ms}ms", style_dim))
      None => ()
    }
    let event_bytes = @utf8.encode(event.data).length()
    let text = truncate_bytes(event.data, budget~)
    budget = budget - min(budget, event_bytes)
    let body : Array[DetailLine] = []
    emit_structured_body_lines(body, text, "$", Map([]))
    for line in body {
      lines.push(indent_detail_line(line, 4))
    }
  }
  lines
}

///|
/// 给一行前面加 `n` 个空格（保留 `fold_path` 与原有 span 样式）。
fn indent_detail_line(line : DetailLine, n : Int32) -> DetailLine {
  let pad = spaces(n)
  DetailLine::new([Span::new(pad, style_default), ..line.spans], line.fold_path)
}

///|
fn stream_raw_lines(outcome : StreamOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  lines.push(
    DetailLine::plain("HTTP/1.1 \{outcome.status} \{outcome.reason}", style_dim),
  )
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_dim))
  }
  lines.push(DetailLine::empty())
  for event in outcome.events {
    if event.event != "message" {
      lines.push(DetailLine::plain("event: " + event.event, style_dim))
    }
    match event.id {
      Some(id) => lines.push(DetailLine::plain("id: " + id, style_dim))
      None => ()
    }
    for data_line in event.data.split("\n") {
      lines.push(DetailLine::plain("data: " + trim_cr(data_line), style_dim))
    }
    lines.push(DetailLine::empty())
  }
  lines
}

///|
/// WS 连接按当前视图出的一串行（不含状态行）。
fn ws_view_lines(
  outcome : WsOutcome,
  view : ResponseView,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  match view {
    Body => ws_message_lines(outcome, preview_bytes~)
    Headers => ws_header_lines(outcome)
    Raw => ws_raw_lines(outcome)
    Timeline => ws_timeline_lines(outcome)
  }
}

///|
fn ws_header_lines(outcome : WsOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_default))
  }
  if lines.is_empty() {
    lines.push(DetailLine::plain("(no headers)", style_dim))
  }
  lines
}

///|
fn ws_timeline_lines(outcome : WsOutcome) -> Array[DetailLine] {
  if outcome.timeline.is_empty() {
    return [DetailLine::plain("(no timeline)", style_dim)]
  }
  let lines : Array[DetailLine] = []
  for entry in outcome.timeline {
    let (prefix, style) = match entry.kind {
      TimelineKind::Info => ("* ", style_dim)
      TimelineKind::Request => ("> ", style_added)
      TimelineKind::Response => ("< ", style_modified)
    }
    lines.push(DetailLine::plain(prefix + entry.text, style))
  }
  lines
}

///|
/// 消息日志视图：每条一行 `↓ #2  12:31:02  hello`，文本是 JSON 就树形展开
/// （缩进 4 格挂在标题下）；二进制帧只给字节数与十六进制预览。
fn ws_message_lines(
  outcome : WsOutcome,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  if outcome.dropped > 0 {
    lines.push(
      DetailLine::plain(
        "… 前面 \{outcome.dropped} 条已丢弃（只保留最近 \{max_stream_events} 条）",
        style_dim,
      ),
    )
  }
  if outcome.frames.is_empty() {
    lines.push(
      DetailLine::plain(
        if outcome.running {
          "(connected, waiting for messages)"
        } else {
          "(no messages)"
        },
        style_dim,
      ),
    )
    return lines
  }
  let mut budget = preview_bytes
  let mut index = outcome.dropped
  for frame in outcome.frames {
    if budget <= 0 {
      lines.push(
        DetailLine::plain("… 预览到上限，按 m 加载更多", style_dim),
      )
      break
    }
    index = index + 1
    let arrow = match frame.kind {
      InText | InBinary => "↓ "
      OutText => "↑ "
      Info => "* "
    }
    let head = match frame.kind {
      Info => "\{arrow}\{frame.data}"
      InBinary =>
        "\{arrow}#\{index}  binary  \{human_size(frame.size)}  +\{format_event_time(frame.at_ms)}"
      _ =>
        "\{arrow}#\{index}  text  \{human_size(frame.size)}  +\{format_event_time(frame.at_ms)}"
    }
    lines.push(
      DetailLine::new(
        [
          Span::new(
            head,
            if frame.kind == Info {
              style_dim
            } else {
              style_key
            },
          ),
        ],
        None,
      ),
    )
    if frame.kind == Info {
      continue
    }
    let frame_bytes = frame.size
    let text = truncate_bytes(frame.data, budget~)
    budget = budget - min(budget, frame_bytes)
    match frame.kind {
      InBinary =>
        for line in text.split("\n") {
          lines.push(DetailLine::plain("    " + trim_cr(line), style_dim))
        }
      _ => {
        let body : Array[DetailLine] = []
        emit_structured_body_lines(body, text, "$", Map([]))
        for line in body {
          lines.push(indent_detail_line(line, 4))
        }
      }
    }
  }
  lines
}

///|
/// WS 原始报文：握手响应头 + 每条消息一行（`<<` 收到 / `>>` 发出）。
fn ws_raw_lines(outcome : WsOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  lines.push(
    DetailLine::plain("HTTP/1.1 \{outcome.status} \{outcome.reason}", style_dim),
  )
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_dim))
  }
  lines.push(DetailLine::empty())
  for frame in outcome.frames {
    match frame.kind {
      Info => lines.push(DetailLine::plain("* " + frame.data, style_dim))
      InText => {
        lines.push(
          DetailLine::plain("<< text \{human_size(frame.size)}", style_dim),
        )
        for line in frame.data.split("\n") {
          lines.push(DetailLine::plain(trim_cr(line), style_default))
        }
      }
      OutText => {
        lines.push(
          DetailLine::plain(">> text \{human_size(frame.size)}", style_dim),
        )
        for line in frame.data.split("\n") {
          lines.push(DetailLine::plain(trim_cr(line), style_default))
        }
      }
      InBinary => {
        lines.push(
          DetailLine::plain("<< binary \{human_size(frame.size)}", style_dim),
        )
        for line in frame.data.split("\n") {
          lines.push(DetailLine::plain(trim_cr(line), style_dim))
        }
      }
    }
  }
  lines
}

///|
/// 事件到达时刻（相对流开始）：1.2s / 350ms。
fn format_event_time(at_ms : Int32) -> String {
  if at_ms < 1000 {
    "\{at_ms}ms"
  } else {
    "\{at_ms / 1000}.\{(at_ms % 1000) / 100}s"
  }
}

///|
fn truncate_bytes(
  text : String,
  budget~ : Int32 = max_body_preview_bytes,
) -> String {
  if budget <= 0 {
    return ""
  }
  let bytes = @utf8.encode(text)
  if bytes.length() <= budget {
    return text
  }
  let n = utf8_safe_prefix_len(bytes, budget)
  @utf8.decode_lossy(bytes[:n])
}

///|
fn response_timeline_lines(outcome : SendOutcome) -> Array[DetailLine] {
  if outcome.timeline.is_empty() {
    return [DetailLine::plain("(no timeline)", style_dim)]
  }
  let lines : Array[DetailLine] = []
  for entry in outcome.timeline {
    let (prefix, style) = match entry.kind {
      TimelineKind::Info => ("* ", style_dim)
      TimelineKind::Request => ("> ", style_added)
      TimelineKind::Response => ("< ", style_modified)
    }
    lines.push(DetailLine::plain(prefix + entry.text, style))
  }
  lines
}

///|
fn response_header_lines(outcome : SendOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_default))
  }
  if lines.is_empty() {
    lines.push(DetailLine::plain("(no headers)", style_dim))
  }
  lines
}

///|
/// `raw` 视图：原始 HTTP 响应报文（状态行 + header + 空行 + body 原文，不着色、不格式化）。
fn response_raw_lines(
  outcome : SendOutcome,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  lines.push(
    DetailLine::plain("HTTP/1.1 \{outcome.status} \{outcome.reason}", style_dim),
  )
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_dim))
  }
  lines.push(DetailLine::empty())
  let text = body_preview_text(outcome, preview_bytes~)
  for line in text.split("\n") {
    lines.push(DetailLine::plain(trim_cr(line), style_dim))
  }
  push_truncation_notice(lines, outcome, preview_bytes~)
  lines
}

///|
fn should_skip_json_parse(text : String) -> Bool {
  if text.length() > 262144 {
    return true
  }
  for ch in text {
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      continue
    }
    return ch != '{' && ch != '['
  }
  true
}

///|
fn emit_structured_body_lines(
  lines : Array[DetailLine],
  text : String,
  base_path : String,
  folds : Map[String, Unit],
) -> Unit {
  let json_parsed : Json? = if should_skip_json_parse(text) {
    Option::None
  } else {
    try_json_parse(text)
  }
  match json_parsed {
    Some(json) => emit_json_node(lines, base_path, None, json, 0, false, folds)
    None =>
      match try_xml_parse(text) {
        Some(xml_doc) => emit_xml_document(lines, base_path, xml_doc, folds)
        None =>
          for line in text.split("\n") {
            lines.push(DetailLine::plain(trim_cr(line), style_default))
          }
      }
  }
}

///|
fn response_body_lines(
  outcome : SendOutcome,
  folds : Map[String, Unit],
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let text = body_preview_text(outcome, preview_bytes~)
  emit_structured_body_lines(lines, text, "$", folds)
  push_truncation_notice(lines, outcome, preview_bytes~)
  lines
}

///|
fn response_binary_lines(outcome : SendOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let shown = min(outcome.body.length(), max_binary_preview_bytes)
  lines.push(
    DetailLine::plain(
      "binary: showing first \{shown} of \{outcome.size()} bytes (hex)",
      style_dim,
    ),
  )
  let dump = hex_dump(outcome.body, max_binary_preview_bytes)
  for line in dump.split("\n") {
    let text = trim_cr(line)
    if text != "" {
      lines.push(DetailLine::plain(text, style_dim))
    }
  }
  push_truncation_notice(lines, outcome, preview_bytes=max_binary_preview_bytes)
  lines
}

///|
/// 大响应截断提示：「…截断，共 N 字节」，可按 m 继续加载更多字节。
fn push_truncation_notice(
  lines : Array[DetailLine],
  outcome : SendOutcome,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> Unit {
  let limit = max(preview_bytes, 0)
  if outcome.truncated ||
    outcome.size() > limit ||
    outcome.body.length() > limit {
    let shown = min(outcome.body.length(), limit)
    let notice = if outcome.body.length() > limit {
      "…截断，共 \{outcome.size()} 字节（已显示 \{shown} 字节，按 m 加载更多）"
    } else {
      "…截断，共 \{outcome.size()} 字节"
    }
    lines.push(DetailLine::plain(notice, style_dim))
  }
}

///|
/// 对 UTF-8 字节前缀在 `limit` 内对齐到完整字符边界（最多回退 3 字节）。
pub fn utf8_safe_prefix_len(bytes : Bytes, limit : Int32) -> Int32 {
  let n = min(bytes.length(), max(limit, 0))
  if n == 0 || n == bytes.length() {
    return n
  }
  // 如果截断点落在多字节 UTF-8 序列中间（后续字节 10xxxxxx），回退到序列起始前
  if (bytes[n].to_int() & 0xC0) != 0x80 {
    return n
  }
  let mut i = n - 1
  while i > 0 && n - i < 4 && (bytes[i].to_int() & 0xC0) == 0x80 {
    i = i - 1
  }
  let lead = bytes[i].to_int()
  let seq_len : Int32 = if (lead & 0xE0) == 0xC0 {
    2
  } else if (lead & 0xF0) == 0xE0 {
    3
  } else if (lead & 0xF8) == 0xF0 {
    4
  } else {
    1
  }
  if seq_len > 1 && n - i < seq_len {
    i
  } else {
    n
  }
}

///|
/// 响应体前 `preview_bytes` 字节的文本视图（坏字节替换成 U+FFFD）。
fn body_preview_text(
  outcome : SendOutcome,
  preview_bytes~ : Int32 = max_body_preview_bytes,
) -> String {
  let n = utf8_safe_prefix_len(outcome.body, preview_bytes)
  @utf8.decode_lossy(outcome.body[:n])
}

///|
/// 按显示宽度对单行 `DetailLine` 做软折行，保留 `fold_path`。
pub fn wrap_detail_line(
  line : DetailLine,
  max_width : Int32,
) -> Array[DetailLine] {
  if max_width <= 0 || line.spans.is_empty() {
    return [line]
  }
  let mut total_w : Int32 = 0
  for span in line.spans {
    total_w = total_w + display_width(span.text)
    if total_w > max_width {
      break
    }
  }
  if total_w <= max_width {
    return [line]
  }
  let out : Array[DetailLine] = []
  let mut cur_spans : Array[Span] = []
  let mut cur_w : Int32 = 0
  for span in line.spans {
    let buf = StringBuilder()
    for cluster in graphemes(span.text) {
      let w = display_width(cluster)
      if cur_w > 0 && cur_w + w > max_width {
        let part = buf.to_string()
        if part != "" {
          cur_spans.push(Span::new(part, span.style))
          buf.reset()
        }
        out.push(DetailLine::new(cur_spans, line.fold_path))
        cur_spans = []
        cur_w = 0
      }
      buf.write_view(cluster)
      cur_w = cur_w + w
    }
    let rest = buf.to_string()
    if rest != "" {
      cur_spans.push(Span::new(rest, span.style))
    }
  }
  if !cur_spans.is_empty() || out.is_empty() {
    out.push(DetailLine::new(cur_spans, line.fold_path))
  }
  out
}

///|
/// 二进制判定：Content-Type 说是文本就放行；否则看前 1KB 有没有控制字节。
pub fn looks_binary(outcome : SendOutcome) -> Bool {
  let body = outcome.body
  if body.length() == 0 {
    return false
  }
  let content_type = match outcome_header(outcome, "Content-Type") {
    Some(value) => value.to_lower()
    None => ""
  }
  if is_text_content_type(content_type) {
    return false
  }
  let n = min(body.length(), 1024)
  for i = 0; i < n; i = i + 1 {
    let b = body[i].to_int()
    if b == 0 || b < 0x09 || (b > 0x0d && b < 0x20) {
      return true
    }
  }
  false
}

///|
fn is_text_content_type(content_type : String) -> Bool {
  content_type.has_prefix("text/") ||
  content_type.contains("json") ||
  content_type.contains("xml") ||
  content_type.contains("javascript") ||
  content_type.contains("x-www-form-urlencoded") ||
  content_type.contains("yaml")
}

///|
/// 解析 JSON；解析不了（不是 JSON / 截断在半个 JSON 上）给 `None`。
fn try_json_parse(text : String) -> @json.Json? {
  if text.trim().is_empty() {
    return None
  }
  try @json.parse(text[:]) catch {
    _ => None
  } noraise {
    json => Some(json)
  }
}

///|
/// 十六进制 dump：每行 16 字节。实现放在 `http_client` 之外的本地版本
/// （`tui` 不依赖 `http_client`，见方案第三节的依赖方向）。
fn hex_dump(data : Bytes, limit : Int32) -> String {
  let out = StringBuilder()
  let n = min(limit, data.length())
  let digits = "0123456789abcdef"
  for offset = 0; offset < n; offset = offset + 16 {
    for shift in [12, 8, 4, 0] {
      out.write_char(digit_char(digits, (offset >> shift) & 0xF))
    }
    out.write_string("  ")
    for i = 0; i < 16; i = i + 1 {
      if offset + i < n {
        let b = data[offset + i].to_int()
        out.write_char(digit_char(digits, (b >> 4) & 0xF))
        out.write_char(digit_char(digits, b & 0xF))
      } else {
        out.write_string("  ")
      }
      out.write_char(' ')
    }
    out.write_char(' ')
    for i = 0; i < 16; i = i + 1 {
      if offset + i < n {
        let b = data[offset + i].to_int()
        if b >= 32 && b < 127 {
          out.write_char(b.to_char().unwrap())
        } else {
          out.write_char('.')
        }
      }
    }
    out.write_char('\n')
  }
  out.to_string()
}

///|
/// 把 JSON 节点摊成带样式的行。
///
/// 可折叠节点（非空 object / array）起始行记 `fold_path = path`，
/// 折叠时压成一行 `+ "k": { ... }`，展开时 `- "k": {` 后跟子行。
/// 节点路径按「子下标」编号（`$/0/1`），与键名无关，重名键也不会撞。
let max_json_render_depth : Int32 = 64

///|
fn emit_json_node(
  out : Array[DetailLine],
  path : String,
  key : String?,
  value : @json.Json,
  depth : Int32,
  comma : Bool,
  folds : Map[String, Unit],
) -> Unit {
  let spans : Array[Span] = []
  let indent = spaces(depth * 2)
  if indent != "" {
    spans.push(Span::new(indent, style_default))
  }
  if depth >= max_json_render_depth {
    spans.push(Span::new("  ", style_default))
    match key {
      Some(k) => {
        spans.push(Span::new(@json.Json::string(k).stringify(), style_key))
        spans.push(Span::new(": ", style_default))
      }
      None => ()
    }
    let tail = if comma { "," } else { "" }
    spans.push(Span::new(value.stringify() + tail, style_dim))
    out.push(DetailLine::new(spans, None))
    return
  }
  // 折叠标记放在行首（缩进之后、key 之前）：`- "a": {` / `+ "a": { ... }`
  let foldable = match value {
    @json.Object(members) => members.length() > 0
    @json.Array(items) => items.length() > 0
    _ => false
  }
  if foldable {
    let collapsed = folds.contains(path)
    spans.push(Span::new(if collapsed { "+ " } else { "- " }, style_dim))
  } else {
    spans.push(Span::new("  ", style_default))
  }
  match key {
    Some(k) => {
      spans.push(Span::new(@json.Json::string(k).stringify(), style_key))
      spans.push(Span::new(": ", style_default))
    }
    None => ()
  }
  let tail = if comma { "," } else { "" }
  match value {
    @json.Object(members) =>
      if members.length() == 0 {
        spans.push(Span::new("{}" + tail, style_default))
        out.push(DetailLine::new(spans, None))
      } else if folds.contains(path) {
        spans.push(Span::new("{ ... }" + tail, style_default))
        out.push(DetailLine::new(spans, Some(path)))
      } else {
        spans.push(Span::new("{", style_default))
        out.push(DetailLine::new(spans, Some(path)))
        let entries = members.to_array()
        for index, entry in entries {
          emit_json_node(
            out,
            path + "/" + index.to_string(),
            Some(entry.0),
            entry.1,
            depth + 1,
            index + 1 < entries.length(),
            folds,
          )
        }
        out.push(
          DetailLine::plain(spaces(depth * 2 + 2) + "}" + tail, style_default),
        )
      }
    @json.Array(items) =>
      if items.length() == 0 {
        spans.push(Span::new("[]" + tail, style_default))
        out.push(DetailLine::new(spans, None))
      } else if folds.contains(path) {
        spans.push(Span::new("[ ... ]" + tail, style_default))
        out.push(DetailLine::new(spans, Some(path)))
      } else {
        spans.push(Span::new("[", style_default))
        out.push(DetailLine::new(spans, Some(path)))
        for index, item in items {
          emit_json_node(
            out,
            path + "/" + index.to_string(),
            None,
            item,
            depth + 1,
            index + 1 < items.length(),
            folds,
          )
        }
        out.push(
          DetailLine::plain(spaces(depth * 2 + 2) + "]" + tail, style_default),
        )
      }
    @json.String(_) => {
      spans.push(Span::new(value.stringify() + tail, style_string))
      out.push(DetailLine::new(spans, None))
    }
    @json.Number(_, ..) => {
      spans.push(Span::new(value.stringify() + tail, style_number))
      out.push(DetailLine::new(spans, None))
    }
    @json.True | @json.False | @json.Null => {
      spans.push(Span::new(value.stringify() + tail, style_bool))
      out.push(DetailLine::new(spans, None))
    }
  }
}

///|
fn digit_char(digits : String, index : Int32) -> Char {
  match digits.at(index).to_char() {
    Some(c) => c
    None => '0'
  }
}
