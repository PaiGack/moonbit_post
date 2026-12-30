///|
/// 请求编辑的**就地**表单视图（#53 + 方案 §3.5）：编辑态下右栏 `request` 面板
/// 是「请求行 + 标签行 + 横线 + 当前标签内容」，与浏览态同位置、同视觉。
///
/// 行构造是纯函数（不碰终端）：`render.mbt` 拿它画，`app.mbt` 拿它算旋转位置。

///|
/// 编辑态 `headers` 内容行的交互目标类型（渲染、光标定位、鼠标命中共用）。
#derive(Eq, Debug)
pub(all) enum EditorHeaderRowTarget {
  BuiltinToggle
  BuiltinRow(Int32)
  CustomRow(Int32)
  AddHeader
  None
}

///|
fn find_editor_header_line(
  targets : Array[EditorHeaderRowTarget],
  wanted : EditorHeaderRowTarget,
) -> Int32? {
  for i, target in targets {
    if target == wanted {
      return Some(2 + i)
    }
  }
  None
}

///|
/// 编辑光标落在第几行（从 0 起，与 `editor_lines` 的下标对齐；`Name` 位于边框标题栏，返回 -1）。
pub fn editor_caret_line(editor : EditorState) -> Int32 {
  match editor.active {
    EditField::Name => -1
    EditField::Method | EditField::Url => 0
    EditField::Tab => 1
    EditField::BodyMode =>
      if editor.tab == Some(RequestTab::Body) {
        2
      } else {
        1
      }
    EditField::Body =>
      if editor.tab == Some(RequestTab::Body) {
        let base = match editor.body_mode {
          Json | Xml if editor.body_tree is None => 4
          _ => 3
        }
        base + caret_line_offset(editor.body)
      } else {
        1
      }
    EditField::BodyTree =>
      if editor.tab == Some(RequestTab::Body) {
        editor_tree_caret_line(editor)
      } else {
        1
      }
    EditField::BodyFile =>
      if editor.tab == Some(RequestTab::Body) {
        3
      } else {
        1
      }
    EditField::GraphQLQuery =>
      if editor.tab == Some(RequestTab::Body) {
        4 + caret_line_offset(editor.graphql_query)
      } else {
        1
      }
    EditField::GraphQLVariables =>
      if editor.tab == Some(RequestTab::Body) {
        5 +
        buffer_line_count(editor.graphql_query) +
        caret_line_offset(editor.graphql_variables)
      } else {
        1
      }
    EditField::FormKey | EditField::FormKind | EditField::FormValue =>
      if editor.tab == Some(RequestTab::Body) {
        3 +
        clamp(
          editor.form_index,
          0,
          max(editor.active_form_rows().length() - 1, 0),
        )
      } else {
        1
      }
    EditField::BuiltinHeaders =>
      if editor.tab == Some(RequestTab::Headers) {
        2
      } else {
        1
      }
    EditField::BuiltinItem =>
      if editor.tab == Some(RequestTab::Headers) {
        let (_, targets, _) = build_editor_header_rows(editor)
        find_editor_header_line(
          targets,
          EditorHeaderRowTarget::BuiltinRow(editor.builtin_index),
        ).unwrap_or(2)
      } else {
        1
      }
    EditField::HeaderAdd =>
      if editor.tab == Some(RequestTab::Headers) {
        let (_, targets, _) = build_editor_header_rows(editor)
        find_editor_header_line(targets, EditorHeaderRowTarget::AddHeader).unwrap_or(
          2,
        )
      } else {
        1
      }
    EditField::HeaderCheck
    | EditField::HeaderKey
    | EditField::HeaderValue
    | EditField::HeaderDelete =>
      if editor.tab == Some(RequestTab::Headers) {
        let (_, targets, _) = build_editor_header_rows(editor)
        if editor.headers.is_empty() {
          find_editor_header_line(targets, EditorHeaderRowTarget::AddHeader).unwrap_or(
            2,
          )
        } else {
          let idx = clamp(
            editor.header_index,
            0,
            max(editor.headers.length() - 1, 0),
          )
          find_editor_header_line(
            targets,
            EditorHeaderRowTarget::CustomRow(idx),
          ).unwrap_or(2)
        }
      } else {
        1
      }
    EditField::ParamKey | EditField::ParamValue =>
      if editor.tab == Some(RequestTab::Params) {
        2 + clamp(editor.param_index, 0, max(editor.params.length() - 1, 0))
      } else {
        1
      }
    EditField::AuthType =>
      if editor.tab == Some(RequestTab::Auth) {
        2
      } else {
        1
      }
    EditField::AuthField1 =>
      if editor.tab == Some(RequestTab::Auth) {
        3
      } else {
        1
      }
    EditField::AuthField2 =>
      if editor.tab == Some(RequestTab::Auth) {
        4
      } else {
        1
      }
    EditField::AuthIn =>
      if editor.tab == Some(RequestTab::Auth) {
        5
      } else {
        1
      }
    EditField::WsMessage =>
      if editor.tab == Some(RequestTab::Ws) {
        // 第 2 行是 `> send message` 头，第 3 行起是消息正文
        3 + caret_line_offset(editor.ws_message)
      } else {
        1
      }
    EditField::WsPreset =>
      if editor.tab == Some(RequestTab::Ws) {
        3 +
        editor.ws_message.text().split("\n").count() +
        1 +
        clamp(
          editor.ws_preset_index,
          0,
          max(editor.ws_preset_row_count() - 1, 0),
        )
      } else {
        1
      }
    EditField::SettingTimeout =>
      if editor.tab == Some(RequestTab::Settings) {
        2
      } else {
        1
      }
    EditField::SettingConnectTimeout =>
      if editor.tab == Some(RequestTab::Settings) {
        3
      } else {
        1
      }
    EditField::SettingMaxBody =>
      if editor.tab == Some(RequestTab::Settings) {
        4
      } else {
        1
      }
    EditField::SettingVerifyTls =>
      if editor.tab == Some(RequestTab::Settings) {
        5
      } else {
        1
      }
    EditField::SettingFollowRedirects =>
      if editor.tab == Some(RequestTab::Settings) {
        6
      } else {
        1
      }
  }
}

///|
/// 文本缓冲里光标对应的行号（从 0 起）。
fn caret_line_offset(buffer : TextBuffer) -> Int32 {
  let (line, _) = caret_line_and_col(buffer)
  line
}

///|
/// 计算单行 URI 在可视宽度 `budget` 内的水平滚动窗口 `[start, end)`，保证光标始终可见。
/// 当内容超出 `budget` 时预留左右溢出指示符（`‹` / `›`）的列宽。
fn uri_window(
  chars : Array[Char],
  caret : Int32,
  budget : Int32,
) -> (Int32, Int32) {
  let len = chars.length()
  let caret = clamp(caret, 0, len)
  let mut total = 0
  for ch in chars {
    total = total + char_width(ch)
  }
  if caret == len {
    total = total + 1
  }
  if total <= budget {
    return (0, len)
  }
  let inner_budget = max(budget - 2, 1)
  let mut start = caret
  let mut used = if caret < len { char_width(chars[caret]) } else { 1 }
  while start > 0 {
    let w = char_width(chars[start - 1])
    if used + w > max(inner_budget - 1, 1) {
      break
    }
    start = start - 1
    used = used + w
  }
  let mut end = min(caret + 1, len)
  while end < len {
    let w = char_width(chars[end])
    if used + w > inner_budget {
      break
    }
    used = used + w
    end = end + 1
  }
  (start, end)
}

///|
/// 方法字段实际画出来的文本宽度（聚焦时按缓冲原文，空缓冲留 1 格光标）。
fn editor_method_width(editor : EditorState) -> Int32 {
  if editor.active == EditField::Method {
    let raw = editor.verb_buf.text()
    if raw == "" {
      return 1
    }
    display_width(raw)
  } else {
    display_width(editor.verb())
  }
}

///|
/// 根据 URL 编辑行内的列偏移（相对面板内容区左侧）反算光标字符下标。
pub fn url_caret_at_col(
  editor : EditorState,
  col_in_pane : Int32,
  max_width : Int32,
) -> Int32 {
  let chars = editor.url.text().to_array()
  let len = chars.length()
  let caret = clamp(editor.url.caret, 0, len)
  let prefix_w = 3 + editor_method_width(editor)
  let budget = max(max_width - prefix_w - 2, 4)
  let (win_start, win_end) = uri_window(chars, caret, budget)
  let mut x : Int32 = prefix_w + 2 + (if win_start > 0 { 1 } else { 0 })
  if col_in_pane <= x {
    return win_start
  }
  for i = win_start; i < win_end; i = i + 1 {
    let w = char_width(chars[i])
    if col_in_pane < x + w {
      return i
    }
    x = x + w
  }
  win_end
}

///|
/// 请求编辑态要画的行：
/// 第 0 行 `[POST▾] > <url>`（请求方法与完整 URL 同行）；
/// 第 1 行 `Params   Body   Auth   Headers`；
/// 第 2 行起 当前标签内容（标题 Name 在边框标题栏编辑）。
pub fn editor_lines(
  editor : EditorState,
  max_width~ : Int32 = 57,
  tab_hscroll~ : Int32 = 0,
  send_reserve~ : Int32 = 0,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let method_sel = editor.active == EditField::Method
  let url_sel = editor.active == EditField::Url
  // 第 0 行：[METHOD▾] + URL 同一行，URL 围绕光标水平滚动（标题 Name 位于边框标题栏）
  let uri_spans : Array[Span] = [Span::new("[", style_title)]
  if method_sel {
    // 聚焦 method 时按光标拆成「前 / 光标格 / 后」，与 url 输入框一致
    let chars = editor.verb_buf.text().to_array()
    let caret = clamp(editor.verb_buf.caret, 0, chars.length())
    let before = slice_chars(chars, 0, caret)
    let at = slice_chars(chars, caret, caret + 1)
    let after = slice_chars(chars, caret + 1, chars.length())
    if before != "" {
      uri_spans.push(Span::new(before, style_active))
    }
    uri_spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
    if after != "" {
      uri_spans.push(Span::new(after, style_active))
    }
  } else {
    uri_spans.push(Span::new(editor.verb(), style_active))
  }
  uri_spans.push(Span::new("] ", style_title))
  uri_spans.push(
    Span::new(
      if url_sel {
        "> "
      } else {
        "  "
      },
      if url_sel {
        style_title
      } else {
        style_dim
      },
    ),
  )
  let uri_chars = editor.url.text().to_array()
  let url_caret = clamp(editor.url.caret, 0, uri_chars.length())
  let prefix_w = 3 + editor_method_width(editor)
  let uri_row_width = max(max_width - send_reserve, 1)
  let uri_budget = max(uri_row_width - prefix_w - 2, 4)
  if url_sel {
    let (win_start, win_end) = uri_window(uri_chars, url_caret, uri_budget)
    if win_start > 0 {
      uri_spans.push(Span::new("‹", style_dim))
    }
    let before = slice_chars(uri_chars, win_start, url_caret)
    if before != "" {
      uri_spans.push(Span::new(before, style_default))
    }
    let at = slice_chars(uri_chars, url_caret, url_caret + 1)
    uri_spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
    let after = slice_chars(uri_chars, url_caret + 1, win_end)
    if after != "" {
      uri_spans.push(Span::new(after, style_default))
    }
    if win_end < uri_chars.length() {
      uri_spans.push(Span::new("›", style_dim))
    }
  } else if editor.url.is_empty() {
    uri_spans.push(Span::new("(enter url)", style_dim))
  } else {
    uri_spans.push(
      Span::new(
        truncate_keep_tail(editor.url.text(), uri_budget),
        style_default,
      ),
    )
  }
  lines.push(DetailLine::new(uri_spans, None))
  // 第 2 行：标签行（`params` / `body` / `auth` / `headers`，支持同时折叠）
  let params_open = editor.tab == Some(RequestTab::Params)
  let body_open = editor.tab == Some(RequestTab::Body)
  let auth_open = editor.tab == Some(RequestTab::Auth)
  let headers_open = editor.tab == Some(RequestTab::Headers)
  let ws_open = editor.tab == Some(RequestTab::Ws)
  let settings_open = editor.tab == Some(RequestTab::Settings)
  let params_label = params_tab_label(params_open, editor.params.length())
  let body_label = body_tab_label(body_open, editor.body_config())
  let auth_label = auth_tab_label(auth_open, editor.auth_config())
  let headers_label = editor.headers_tab_label(headers_open)
  let ws_label = ws_tab_label(
    ws_open,
    @utf8.encode(editor.ws_message.text()).length(),
  )
  let show_ws = is_websocket_url(editor.url_text())
  // 标签行恒预留 2 列光标槽（聚焦标签行时为 `> `，否则为空白 `"  "`），避免切换焦点时整行横跳
  let tab_entries : Array[(String, Bool)] = [
    (params_label, params_open),
    (body_label, body_open),
    (auth_label, auth_open),
    (headers_label, headers_open),
  ]
  if show_ws {
    tab_entries.push((ws_label, ws_open))
  }
  tab_entries.push((settings_tab_label(settings_open), settings_open))
  let tabs = tab_row_line_split(
    tab_entries,
    max(max_width - 2, 1),
    tab_hscroll,
    right_count=1,
  )
  let tab_prefix = if editor.active == EditField::Tab {
    Span::new("> ", style_title)
  } else {
    Span::new("  ", style_dim)
  }
  lines.push(DetailLine::new([tab_prefix, ..tabs.spans], None))
  // 第 3 行起：仅在有标签展开时画横线与内容
  match editor.tab {
    Some(RequestTab::Body) => {
      let mode_active = editor.active == EditField::BodyMode
      let mode_mark = if mode_active { "> " } else { "  " }
      lines.push(
        DetailLine::new(
          [
            Span::new(mode_mark, style_title),
            Span::new("[", style_title),
            Span::new(
              editor.body_mode.label(),
              if mode_active {
                style_cursor
              } else {
                style_active
              },
            ),
            Span::new("]", style_title),
          ],
          None,
        ),
      )
      match editor.body_mode {
        BodyMode::None =>
          lines.push(DetailLine::plain("  (no body)", style_dim))
        BodyMode::Raw => emit_editor_raw_body_lines(lines, editor)
        BodyMode::Json | BodyMode::Xml =>
          match editor.body_tree {
            Some(_) =>
              for
                line in editor_tree_lines(
                  editor,
                  editor.active == EditField::BodyTree,
                ) {
                lines.push(line)
              }
            None => {
              match editor.body_tree_error {
                Some(message) =>
                  lines.push(
                    DetailLine::plain(
                      "  ! " +
                      message +
                      " — editing as text (Ctrl+R reparses)",
                      style_warn,
                    ),
                  )
                None => ()
              }
              emit_editor_raw_body_lines(lines, editor)
            }
          }
        BodyMode::File =>
          lines.push(
            auth_input_line(
              "file",
              editor.body_file,
              editor.active == EditField::BodyFile,
            ),
          )
        BodyMode::GraphQL => emit_editor_graphql_lines(lines, editor)
        BodyMode::UrlEncoded =>
          emit_form_table_lines(
            lines,
            editor.urlencoded,
            editor.form_index,
            editor.active,
            with_kind=false,
            empty_label="add param",
          )
        BodyMode::FormData =>
          emit_form_table_lines(
            lines,
            editor.formdata,
            editor.form_index,
            editor.active,
            with_kind=true,
            empty_label="add field",
          )
      }
    }
    Some(RequestTab::Headers) => {
      let (hdr_lines, _, _) = build_editor_header_rows(editor, max_width~)
      for line in hdr_lines {
        lines.push(line)
      }
    }
    Some(RequestTab::Params) =>
      emit_kv_table_lines(
        lines,
        editor.params,
        editor.param_index,
        editor.active == EditField::ParamKey,
        editor.active == EditField::ParamValue,
        editor.active == EditField::Tab,
        "add param",
      )
    Some(RequestTab::Auth) => {
      let type_active = editor.active == EditField::AuthType
      let mark = if type_active { "> " } else { "  " }
      let type_spans : Array[Span] = [
        Span::new(mark, style_title),
        Span::new("[", style_title),
        Span::new(
          editor.auth_type.label(),
          if type_active {
            style_cursor
          } else {
            style_active
          },
        ),
        Span::new("]", style_title),
      ]
      if editor.auth_type != AuthType::NoAuth {
        type_spans.push(Span::new("  ", style_default))
        type_spans.push(
          Span::new(
            auth_secrets_toggle_label(editor.show_auth_secrets),
            style_active,
          ),
        )
      }
      lines.push(DetailLine::new(type_spans, None))
      let masked = !editor.show_auth_secrets
      match editor.auth_type {
        NoAuth => ()
        Bearer =>
          lines.push(
            auth_input_line(
              "token",
              editor.auth_token,
              editor.active == EditField::AuthField1,
              masked~,
            ),
          )
        Basic => {
          lines.push(
            auth_input_line(
              "username",
              editor.auth_username,
              editor.active == EditField::AuthField1,
            ),
          )
          lines.push(
            auth_input_line(
              "password",
              editor.auth_password,
              editor.active == EditField::AuthField2,
              masked~,
            ),
          )
        }
        ApiKey => {
          lines.push(
            auth_input_line(
              "key",
              editor.auth_key,
              editor.active == EditField::AuthField1,
              masked~,
            ),
          )
          lines.push(
            auth_input_line(
              "value",
              editor.auth_value,
              editor.active == EditField::AuthField2,
              masked~,
            ),
          )
          lines.push(
            auth_pills_line(
              "in",
              auth_in_options(),
              editor.auth_in,
              editor.active == EditField::AuthIn,
            ),
          )
        }
      }
      match auth_preview_line(editor) {
        Some(line) => lines.push(line)
        None => ()
      }
    }
    Some(RequestTab::Ws) => emit_editor_ws_lines(lines, editor)
    Some(RequestTab::Settings) => emit_editor_settings_lines(lines, editor)
    Some(RequestTab::Curl) | None => ()
  }
  lines
}

///|
/// 编辑态 `settings` 标签内容：与 headers 一样直接铺成行内可编辑字段
/// （前三个数字缓冲带光标，后两个布尔开关用 `[true]` / `[false]` 切换）。
fn emit_editor_settings_lines(
  lines : Array[DetailLine],
  editor : EditorState,
) -> Unit {
  let append_override = fn(line : DetailLine, field : EditField) -> DetailLine {
    let tag = if editor.is_setting_overridden(field) {
      Span::new("  [custom]", style_title)
    } else {
      Span::new("  (inherited)", style_dim)
    }
    let spans = line.spans.copy()
    spans.push(tag)
    DetailLine::new(spans, line.fold_path)
  }
  lines.push(
    append_override(
      auth_input_line(
        "timeout_ms",
        editor.settings_timeout,
        editor.active == EditField::SettingTimeout,
      ),
      EditField::SettingTimeout,
    ),
  )
  lines.push(
    append_override(
      auth_input_line(
        "connect_timeout_ms",
        editor.settings_connect_timeout,
        editor.active == EditField::SettingConnectTimeout,
      ),
      EditField::SettingConnectTimeout,
    ),
  )
  lines.push(
    append_override(
      auth_input_line(
        "max_body_bytes",
        editor.settings_max_body,
        editor.active == EditField::SettingMaxBody,
      ),
      EditField::SettingMaxBody,
    ),
  )
  lines.push(
    append_override(
      setting_bool_line(
        "verify_tls",
        editor.settings_verify_tls,
        editor.active == EditField::SettingVerifyTls,
      ),
      EditField::SettingVerifyTls,
    ),
  )
  lines.push(
    append_override(
      setting_bool_line(
        "follow_redirects",
        editor.settings_follow_redirects,
        editor.active == EditField::SettingFollowRedirects,
      ),
      EditField::SettingFollowRedirects,
    ),
  )
}

///|
/// 布尔设置行：`> verify_tls: [true]`，聚焦时 `[true]` 用光标色标出。
fn setting_bool_line(label : String, value : Bool, active : Bool) -> DetailLine {
  let mark = if active { "> " } else { "  " }
  let spans : Array[Span] = [
    Span::new(mark, style_title),
    Span::new(label, style_key),
    Span::new(": ", style_dim),
    Span::new("[\{value}]", if active { style_cursor } else { style_active }),
  ]
  DetailLine::new(spans, None)
}

///|
/// 编辑态 `ws` 标签内容：常驻的发送输入行（多行文本）+ 预设消息列表
/// （选中一条 `Enter` 载入输入行，末行 `[+ save as preset]` 把当前消息存成预设）。
fn emit_editor_ws_lines(
  lines : Array[DetailLine],
  editor : EditorState,
) -> Unit {
  let msg_active = editor.active == EditField::WsMessage
  let mark = if msg_active { "> " } else { "  " }
  lines.push(
    DetailLine::new(
      [
        Span::new(mark, style_title),
        Span::new(
          "send message",
          if msg_active {
            style_active
          } else {
            style_dim
          },
        ),
      ],
      None,
    ),
  )
  let text = editor.ws_message.text()
  if text == "" && !msg_active {
    lines.push(DetailLine::plain("  (empty)", style_dim))
  } else {
    let (caret_line, caret_col) = caret_line_and_col(editor.ws_message)
    let text_lines = text
      .split("\n")
      .map(fn(line) { line.to_owned() })
      .collect()
    for index, text_line in text_lines {
      let spans : Array[Span] = [Span::new("  ", style_default)]
      if msg_active && index == caret_line {
        let chars : Array[Char] = text_line.to_array()
        let caret = clamp(caret_col, 0, chars.length())
        let before = slice_chars(chars, 0, caret)
        let at = slice_chars(chars, caret, caret + 1)
        let after = slice_chars(chars, caret + 1, chars.length())
        if before != "" {
          spans.push(Span::new(before, style_default))
        }
        spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
        if after != "" {
          spans.push(Span::new(after, style_default))
        }
      } else {
        spans.push(Span::new(text_line, style_default))
      }
      lines.push(DetailLine::new(spans, None))
    }
  }
  // 预设消息列表：一行一条，末行是 `[+ save as preset]`
  let preset_active = editor.active == EditField::WsPreset
  lines.push(
    DetailLine::new(
      [
        Span::new(if preset_active { "> " } else { "  " }, style_title),
        Span::new(
          "presets (\{editor.ws_presets.length()})",
          if preset_active {
            style_active
          } else {
            style_dim
          },
        ),
      ],
      None,
    ),
  )
  for index, preset in editor.ws_presets {
    let selected = preset_active && index == editor.ws_preset_index
    let first = match preset.split("\n").next() {
      Some(line) => line
      None => ""
    }
    lines.push(
      DetailLine::new(
        [
          Span::new(if selected { "> " } else { "  " }, style_title),
          Span::new("· ", style_key),
          Span::new(
            truncate_to_width(first, 48),
            if selected {
              style_active
            } else {
              style_default
            },
          ),
        ],
        None,
      ),
    )
  }
  let add_index = editor.ws_presets.length()
  let add_selected = preset_active && editor.ws_preset_index == add_index
  lines.push(
    DetailLine::plain(
      if add_selected {
        "> [+ save as preset]"
      } else {
        "  [+ save as preset]"
      },
      if add_selected {
        style_active
      } else {
        style_dim
      },
    ),
  )
}

///|
/// 内联分段选择行：`> type      : [noauth]  bearer  basic  apikey`。
fn auth_pills_line(
  label : String,
  options : Array[String],
  current : String,
  active : Bool,
) -> DetailLine {
  let mark = if active { "> " } else { "  " }
  let spans : Array[Span] = [
    Span::new(mark, style_title),
    Span::new(pad_to_width(label, 10), style_key),
    Span::new(": ", style_dim),
  ]
  for i, option in options {
    if i > 0 {
      spans.push(Span::new("  ", style_default))
    }
    let is_selected = option == current
    if is_selected {
      let pill = "[\{option}]"
      spans.push(
        Span::new(pill, if active { style_cursor } else { style_active }),
      )
    } else {
      spans.push(Span::new(option, style_dim))
    }
  }
  DetailLine::new(spans, None)
}

///|
/// 根据面板内列偏移反算点击了哪个分段选项。
pub fn auth_pill_at_col(
  options : Array[String],
  current : String,
  col_in_pane : Int32,
) -> String? {
  let mut x : Int32 = 14
  for i, option in options {
    if i > 0 {
      x = x + 2
    }
    let w = display_width(option) + (if option == current { 2 } else { 0 })
    if col_in_pane >= x && col_in_pane < x + w {
      return Some(option)
    }
    x = x + w
  }
  None
}

///|
/// 预览 auth 自动生成的请求头或 query 参数；若被显式同名头覆盖则给出提示。
fn auth_preview_line(editor : EditorState) -> DetailLine? {
  let auth = editor.auth_config()
  let show_secrets = editor.show_auth_secrets
  match auth.header() {
    Some((key, value)) =>
      if has_header_ci(editor.header_pairs(), key) {
        let shown_key = if show_secrets || auth.auth_type != AuthType::ApiKey {
          key
        } else {
          mask_auth_secret(key)
        }
        Some(
          DetailLine::plain(
            "  note: overridden by explicit \{shown_key} header",
            style_warn,
          ),
        )
      } else {
        let (shown_key, shown_value) = auth_header_display_pair(
          key,
          value,
          auth.auth_type,
          show_secrets,
        )
        Some(DetailLine::plain("  → \{shown_key}: \{shown_value}", style_dim))
      }
    None =>
      match auth.query_param() {
        Some((key, value)) => {
          let (shown_key, shown_value) = auth_header_display_pair(
            key,
            value,
            auth.auth_type,
            show_secrets,
          )
          Some(
            DetailLine::plain(
              "  → query: ?\{shown_key}=\{shown_value}",
              style_dim,
            ),
          )
        }
        None => None
      }
  }
}

///|
fn auth_input_line(
  label : String,
  buf : TextBuffer,
  active : Bool,
  masked~ : Bool = false,
) -> DetailLine {
  let mark = if active { "> " } else { "  " }
  let spans : Array[Span] = [
    Span::new(mark, style_title),
    Span::new(pad_to_width(label, 10), style_key),
    Span::new(": ", style_dim),
  ]
  let shown = if masked { mask_auth_secret(buf.text()) } else { buf.text() }
  if active {
    append_caret_spans(spans, shown, buf.caret, style_active)
  } else if buf.is_empty() {
    spans.push(Span::new("(empty)", style_dim))
  } else {
    spans.push(Span::new(shown, style_default))
  }
  DetailLine::new(spans, None)
}

///|
/// 结构化 k/v 表对齐用的 key 列宽。
fn max_kv_key_width(rows : Array[HeaderRow]) -> Int32 {
  let mut width = 14
  for row in rows {
    width = max(width, display_width(row.key.text()))
  }
  min(width, 24)
}

///|
/// 计算结构化 k/v 表对齐用的 key 列宽（含右侧 2 列留白，供渲染与鼠标命中共用）。
pub fn kv_table_pad_width(
  rows : Array[HeaderRow],
  min_key_width~ : Int32 = 14,
) -> Int32 {
  let key_width = min(max(max_kv_key_width(rows), min_key_width), 24)
  max(key_width + 2, 2)
}

///|
/// 渲染结构化 k/v 表（`headers` 与 `params` 共用）。
fn emit_kv_table_lines(
  lines : Array[DetailLine],
  rows : Array[HeaderRow],
  selected_index : Int32,
  key_focused : Bool,
  val_focused : Bool,
  tab_focused : Bool,
  empty_label : String,
  min_key_width~ : Int32 = 14,
) -> Unit {
  let key_width = min(max(max_kv_key_width(rows), min_key_width), 24)
  let pad_width = kv_table_pad_width(rows, min_key_width~)
  for index, row in rows {
    let selected = index == selected_index
    let key_active = selected && key_focused
    let val_active = selected && val_focused
    let mark = if selected { "> " } else { "  " }
    let key = row.key.text()
    let spans : Array[Span] = [Span::new(mark, style_title)]
    if key_active {
      append_caret_spans(spans, key, row.key.caret, style_key)
      let pad = max(pad_width - display_width(key), 0)
      if pad > 0 {
        spans.push(Span::new(spaces(pad), style_key))
      }
    } else {
      let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
      spans.push(Span::new(pad_to_width(head, pad_width), style_key))
    }
    spans.push(Span::new(":", style_dim))
    spans.push(Span::new(" ", style_default))
    if val_active {
      append_caret_spans(spans, row.value.text(), row.value.caret, style_active)
    } else {
      spans.push(Span::new(row.value.text(), style_default))
    }
    lines.push(DetailLine::new(spans, None))
  }
  if rows.is_empty() {
    lines.push(
      DetailLine::plain(
        if tab_focused {
          "> " + empty_label
        } else {
          "  " + empty_label
        },
        style_dim,
      ),
    )
  }
}

///|
/// 计算表单 `FormRow` 表的 key 列宽（给鼠标点击列判定与渲染共用）。
pub fn form_table_pad_width(rows : Array[FormRow]) -> Int32 {
  let mut width = 14
  for row in rows {
    width = max(width, display_width(row.key.text()))
  }
  max(min(width, 24) + 2, 2)
}

///|
/// 渲染 `urlencoded` / `formdata` 表单行（`with_kind = true` 时在冒号前画 `[text]` / `[file]` 徽标）。
fn emit_form_table_lines(
  lines : Array[DetailLine],
  rows : Array[FormRow],
  selected_index : Int32,
  active : EditField,
  with_kind~ : Bool,
  empty_label~ : String,
) -> Unit {
  let pad_width = form_table_pad_width(rows)
  let key_width = pad_width - 2
  for index, row in rows {
    let selected = index == selected_index
    let key_active = selected && active == EditField::FormKey
    let kind_active = selected && active == EditField::FormKind
    let val_active = selected && active == EditField::FormValue
    let mark = if selected { "> " } else { "  " }
    let key = row.key.text()
    let spans : Array[Span] = [Span::new(mark, style_title)]
    if key_active {
      append_caret_spans(spans, key, row.key.caret, style_key)
      let pad = max(pad_width - display_width(key), 0)
      if pad > 0 {
        spans.push(Span::new(spaces(pad), style_key))
      }
    } else {
      let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
      spans.push(Span::new(pad_to_width(head, pad_width), style_key))
    }
    if with_kind {
      let badge = "[\{row.kind.label()}]"
      spans.push(
        Span::new(
          pad_to_width(badge, 7),
          if kind_active {
            style_cursor
          } else {
            style_title
          },
        ),
      )
    }
    spans.push(Span::new(":", style_dim))
    spans.push(Span::new(" ", style_default))
    if val_active {
      append_caret_spans(spans, row.value.text(), row.value.caret, style_active)
    } else {
      spans.push(Span::new(row.value.text(), style_default))
    }
    lines.push(DetailLine::new(spans, None))
  }
  if rows.is_empty() {
    lines.push(
      DetailLine::plain(
        if active == EditField::BodyMode {
          "> " + empty_label
        } else {
          "  " + empty_label
        },
        style_dim,
      ),
    )
  }
}

///|
/// 编辑态自定义请求头行右侧 `[-]` 删除按钮的列区间 `[start, end)`（渲染与鼠标命中共用）。
fn editor_header_delete_bounds(max_width : Int32) -> (Int32, Int32)? {
  if max_width >= 24 {
    Some((max_width - 3, max_width))
  } else {
    None
  }
}

///|
/// 构造编辑态 `headers` 内容区行列表与交互目标（内置头始终在前，自定义头在后）。
fn build_editor_header_rows(
  editor : EditorState,
  max_width~ : Int32 = 57,
) -> (Array[DetailLine], Array[EditorHeaderRowTarget], Int32) {
  let builtin = editor.builtin_headers()
  let mut min_key_w : Int32 = 14
  if editor.show_builtin_headers {
    for entry in builtin {
      min_key_w = max(min_key_w, display_width(entry.key))
    }
    min_key_w = min(min_key_w, 24)
  }
  let key_width = min(max(max_kv_key_width(editor.headers), min_key_w), 24)
  let pad_width = max(key_width + 2, 2)
  let lines : Array[DetailLine] = []
  let targets : Array[EditorHeaderRowTarget] = []
  // 1. 内置请求头始终在最前面（只读，可勾选是否启用；自身已带 `▸`/`▾`，聚焦时不叠加 `> `）
  if !builtin.is_empty() {
    let toggle_active = editor.active == EditField::BuiltinHeaders
    let toggle_text = builtin_headers_toggle_label(
      editor.show_builtin_headers,
      builtin.length(),
    )
    let toggle_style = if toggle_active {
      style_cursor
    } else if editor.show_builtin_headers {
      style_active
    } else {
      style_dim
    }
    lines.push(
      DetailLine::group_label_line([Span::new(toggle_text, toggle_style)]),
    )
    targets.push(EditorHeaderRowTarget::BuiltinToggle)
    if editor.show_builtin_headers {
      let auth = editor.auth_config()
      for index, entry in builtin {
        let focused = editor.active == EditField::BuiltinItem &&
          editor.builtin_index == index
        let row_mark = if focused { "> " } else { "  " }
        let box = header_enabled_box(entry.enabled)
        let shadowed = !entry.enabled || entry.overridden
        let (shown_key, shown_value) = displayed_header_entry(
          entry,
          auth,
          editor.show_auth_secrets,
        )
        let head = pad_to_width(
          truncate_to_width(shown_key, key_width),
          pad_width,
        )
        let spans : Array[Span] = [
          Span::new(row_mark, style_title),
          Span::new(
            box,
            if focused {
              style_cursor
            } else if shadowed {
              style_dim
            } else {
              style_default
            },
          ),
          Span::new(head, if shadowed { style_dim } else { style_default }),
          Span::new(": ", style_dim),
          Span::new(
            shown_value,
            if shadowed {
              style_dim
            } else {
              header_style(shown_value)
            },
          ),
        ]
        if entry.overridden {
          spans.push(Span::new("  (overridden)", style_dim))
        }
        lines.push(DetailLine::new(spans, None))
        targets.push(EditorHeaderRowTarget::BuiltinRow(index))
      }
    }
  }
  // 2. 自定义请求头（可勾选启用 + 可编辑 key/value），分组标签始终显示
  if !editor.headers.is_empty() {
    lines.push(
      DetailLine::group_label_line([
        Span::new(custom_headers_label(editor.headers.length()), style_dim),
      ]),
    )
    targets.push(EditorHeaderRowTarget::None)
  }
  let custom_active = editor.active == EditField::HeaderCheck ||
    editor.active == EditField::HeaderKey ||
    editor.active == EditField::HeaderValue ||
    editor.active == EditField::HeaderDelete
  let del_bounds = editor_header_delete_bounds(max_width)
  let row_budget = match del_bounds {
    Some((del_start, _)) => max(del_start - 1, 1)
    None => max_width
  }
  let selected_hdr = if custom_active { editor.header_index } else { -1 }
  for index, row in editor.headers {
    let selected = index == selected_hdr
    let check_active = selected && editor.active == EditField::HeaderCheck
    let key_active = selected && editor.active == EditField::HeaderKey
    let val_active = selected && editor.active == EditField::HeaderValue
    let del_active = selected && editor.active == EditField::HeaderDelete
    let mark = if selected { "> " } else { "  " }
    let box = header_enabled_box(row.enabled)
    let box_style = if check_active {
      style_cursor
    } else if row.enabled {
      style_added
    } else {
      style_dim
    }
    let key = row.key.text()
    let val = row.value.text()
    let key_style = if row.enabled { style_key } else { style_dim }
    let val_style = if row.enabled { header_style(val) } else { style_dim }
    let spans : Array[Span] = [
      Span::new(mark, style_title),
      Span::new(box, box_style),
    ]
    if key_active {
      append_caret_spans(spans, key, row.key.caret, style_key)
      let pad = max(pad_width - display_width(key), 0)
      if pad > 0 {
        spans.push(Span::new(spaces(pad), style_key))
      }
    } else {
      let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
      spans.push(Span::new(head, key_style))
    }
    spans.push(Span::new(": ", style_dim))
    let used_before_val : Int32 = spans.fold(init=0, fn(acc, s) {
      acc + display_width(s.text)
    })
    let val_budget = max(row_budget - used_before_val, 0)
    if val_active {
      let chars = val.to_array()
      let pos = clamp(row.value.caret, 0, chars.length())
      let (win_start, win_end) = uri_window(chars, pos, max(val_budget, 1))
      if win_start > 0 {
        spans.push(Span::new("‹", style_dim))
      }
      let before = slice_chars(chars, win_start, pos)
      if before != "" {
        spans.push(Span::new(before, style_active))
      }
      let at = slice_chars(chars, pos, pos + 1)
      spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
      let after = slice_chars(chars, pos + 1, win_end)
      if after != "" {
        spans.push(Span::new(after, style_active))
      }
      if win_end < chars.length() {
        spans.push(Span::new("›", style_dim))
      }
    } else {
      spans.push(Span::new(truncate_to_width(val, val_budget), val_style))
    }
    match del_bounds {
      Some((del_start, _)) => {
        let used : Int32 = spans.fold(init=0, fn(acc, s) {
          acc + display_width(s.text)
        })
        let gap = max(del_start - used, 1)
        spans.push(Span::new(spaces(gap), style_default))
        spans.push(
          Span::new("[-]", if del_active { style_cursor } else { style_dim }),
        )
      }
      None => ()
    }
    lines.push(DetailLine::new(spans, None))
    targets.push(EditorHeaderRowTarget::CustomRow(index))
  }
  let add_active = editor.active == EditField::HeaderAdd
  let add_mark = if add_active ||
    (
      editor.headers.is_empty() &&
      editor.active == EditField::Tab &&
      builtin.is_empty()
    ) {
    "> "
  } else {
    "  "
  }
  lines.push(
    DetailLine::plain(
      add_mark + "+ Add",
      if add_active {
        style_cursor
      } else {
        style_dim
      },
    ),
  )
  targets.push(EditorHeaderRowTarget::AddHeader)
  (lines, targets, pad_width)
}

///|
/// 编辑态 `headers` 内容区第 `content_row` 行的命中目标与 key 列宽。
pub fn editor_header_hit_target(
  editor : EditorState,
  content_row : Int32,
  max_width~ : Int32 = 57,
) -> (EditorHeaderRowTarget, Int32) {
  let (_, targets, pad_width) = build_editor_header_rows(editor, max_width~)
  if content_row >= 0 && content_row < targets.length() {
    (targets[content_row], pad_width)
  } else {
    (EditorHeaderRowTarget::None, pad_width)
  }
}

///|
/// 文本缓冲里有几行（空串算 1 行）。
fn buffer_line_count(buffer : TextBuffer) -> Int32 {
  let mut count = 1
  for ch in buffer.chars {
    if ch == '\n' {
      count = count + 1
    }
  }
  count
}

///|
/// 编辑态 raw / 文本回退正文的多行文本渲染（含光标）。
fn emit_editor_raw_body_lines(
  lines : Array[DetailLine],
  editor : EditorState,
) -> Unit {
  emit_editor_multiline_lines(
    lines,
    editor.body,
    editor.active == EditField::Body,
  )
}

///|
/// `graphql` 模式：`query` 与 `variables` 各占一块多行文本框，块前带一行小标签。
/// 光标行号与 `editor_caret_line` 里的算法一一对应。
fn emit_editor_graphql_lines(
  lines : Array[DetailLine],
  editor : EditorState,
) -> Unit {
  emit_multiline_field_label(
    lines,
    "query",
    editor.active == EditField::GraphQLQuery,
  )
  emit_editor_multiline_lines(
    lines,
    editor.graphql_query,
    editor.active == EditField::GraphQLQuery,
  )
  emit_multiline_field_label(
    lines,
    "variables",
    editor.active == EditField::GraphQLVariables,
  )
  emit_editor_multiline_lines(
    lines,
    editor.graphql_variables,
    editor.active == EditField::GraphQLVariables,
  )
  match graphql_variables_template_error(editor.graphql_variables.text()) {
    Some(message) =>
      lines.push(
        DetailLine::plain("  ! " + message + " — fix before send", style_warn),
      )
    None => ()
  }
}

///|
/// 多行字段的小标签行：聚焦时带 `> ` 光标。
fn emit_multiline_field_label(
  lines : Array[DetailLine],
  label : String,
  active : Bool,
) -> Unit {
  let mark = if active { "> " } else { "  " }
  lines.push(
    DetailLine::new(
      [
        Span::new(mark, style_title),
        Span::new(label, if active { style_cursor } else { style_key }),
        Span::new(":", style_dim),
      ],
      None,
    ),
  )
}

///|
/// 多行文本缓冲的渲染（含光标）。
fn emit_editor_multiline_lines(
  lines : Array[DetailLine],
  buffer : TextBuffer,
  active : Bool,
) -> Unit {
  let (caret_line, caret_col) = caret_line_and_col(buffer)
  let text_lines = buffer
    .text()
    .split("\n")
    .map(fn(line) { line.to_owned() })
    .collect()
  for index, text_line in text_lines {
    let spans : Array[Span] = []
    if active && index == caret_line {
      let chars : Array[Char] = text_line.to_array()
      let caret = clamp(caret_col, 0, chars.length())
      let before = slice_chars(chars, 0, caret)
      let at = slice_chars(chars, caret, caret + 1)
      let after = slice_chars(chars, caret + 1, chars.length())
      if before != "" {
        spans.push(Span::new(before, style_default))
      }
      spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
      if after != "" {
        spans.push(Span::new(after, style_default))
      }
    } else {
      spans.push(Span::new(text_line, style_default))
    }
    lines.push(DetailLine::new(spans, None))
  }
}

///|
/// 把一段单行文本按光标位置拆成「前 / 光标格（反白）/ 后」三个 span 追加到 `spans`。
fn append_caret_spans(
  spans : Array[Span],
  text : String,
  caret_pos : Int32,
  style : Style,
) -> Unit {
  let chars = text.to_array()
  let caret = clamp(caret_pos, 0, chars.length())
  let before = slice_chars(chars, 0, caret)
  let at = slice_chars(chars, caret, caret + 1)
  let after = slice_chars(chars, caret + 1, chars.length())
  if before != "" {
    spans.push(Span::new(before, style))
  }
  spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
  if after != "" {
    spans.push(Span::new(after, style))
  }
}
