///|
/// 请求区 / 响应区分节渲染单测：固定锚点、`[- 已显示] [+ 未显示]` 标签、
/// JSON 折叠与语法着色、二进制十六进制 dump、大响应截断提示。

///|
fn outcome_with(
  body : String,
  content_type~ : String = "application/json",
  status~ : Int32 = 200,
  truncated~ : Bool = false,
  total~ : Int32? = None,
) -> SendOutcome {
  {
    status,
    reason: "OK",
    headers: [("Content-Type", content_type)],
    body: @utf8.encode(body),
    body_total: total,
    truncated,
    elapsed_ms: 12,
    timeline: [],
  }
}

///|
/// 一帧详情（只需要 response 视图相关字段）。
fn detail_state(response~ : ResponseState = ResponseState::Idle) -> AppState {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.response = response
  state
}

///|
/// 响应区文本行（不含前 4 行固定锚点）。
fn response_texts(state : AppState) -> Array[String] {
  let lines = response_lines_for(state.details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  lines[4:].map(fn(line) { line.text() })
}

///|
/// 响应区固定锚点：第 0 行 `── response ───`、第 1 行状态行、
/// 第 2 行标签行、第 3 行横线，不随请求/响应标签选择漂移。
async test "response anchors stay fixed across tabs and request headers" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1}")),
  )
  let details = state.details.unwrap()
  let base = response_lines_for(Some(details), state.response, {
    view: Some(ResponseView::Body),
    folds: state.folds,
  })
  assert_true(base[0].text().has_prefix("── response ──"))
  assert_true(base[1].text().contains("200 OK"))
  assert_true(base[1].text().contains("12ms"))
  assert_eq(base[2].text(), "[- body]  [+ headers (1)]  [+ raw]  [+ timeline]")
  assert_true(base[3].text().contains("─"))
  let switched = response_lines_for(Some(details), state.response, {
    view: Some(ResponseView::Headers),
    folds: state.folds,
  })
  assert_eq(switched[0].text(), base[0].text())
  assert_eq(switched[1].text(), base[1].text())
  assert_eq(
    switched[2].text(),
    "[+ body]  [- headers (1)]  [+ raw]  [+ timeline]",
  )
  assert_eq(switched[3].text(), base[3].text())
  // 请求标签切换不影响响应锚点
  let _ = request_lines_for(details, tab=Some(RequestTab::Headers))
  assert_eq(
    response_lines_for(Some(details), state.response, {
      view: Some(ResponseView::Headers),
      folds: state.folds,
    })[0].text(),
    base[0].text(),
  )
}

///|
/// JSON 响应默认格式化：key / string / number 各自着色，且带缩进。
async test "json body is formatted with syntax colors" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1,\"b\":\"x\"}")),
  )
  let lines = response_lines_for(state.details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let texts = lines.map(fn(line) { line.text() })
  assert_true(texts.contains("- {"))
  assert_true(texts.contains("    \"a\": 1,"))
  assert_true(texts.contains("    \"b\": \"x\""))
  let key_line = lines.filter(fn(l) { l.text() == "    \"a\": 1," })[0]
  let styles = key_line.spans.map(fn(sp) { sp.style })
  assert_true(styles.contains(style_key))
  assert_true(styles.contains(style_number))
  let str_line = lines.filter(fn(l) { l.text() == "    \"b\": \"x\"" })[0]
  assert_true(str_line.spans.map(fn(sp) { sp.style }).contains(style_string))
}

///|
/// 折叠：响应焦点下 `←→` / `Space` 在响应光标所在的可折叠节点上切折叠态。
async test "collapsing a json node hides its children" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1,\"b\":[1,2]}")),
  )
  ignore(apply_action(Action::FocusResponse, state))
  assert_eq(state.focus, Focus::Response)
  state.response_scroll.window = 20
  let details = state.details.unwrap()
  let lines = response_lines_for(Some(details), state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let fold_row = match lines.search_by(fn(l) { l.fold_path == Some("$") }) {
    Some(index) => index
    None => fail("top-level object is not foldable")
  }
  state.response_cursor = fold_row - 4
  ignore(apply_action(Action::Toggle, state))
  assert_true(state.folds.contains("$"))
  let after = response_texts(state)
  assert_true(after.join("\n").contains("+ { ... }"))
  assert_false(after.join("\n").contains("\"a\": 1,"))
  ignore(apply_action(Action::Toggle, state))
  assert_false(state.folds.contains("$"))
  assert_true(response_texts(state).contains("    \"a\": 1,"))
}

///|
/// `r` 切换响应视图：body → headers → raw → timeline → body。
async test "r cycles the response view" {
  let outcome : SendOutcome = {
    ..outcome_with("{\"a\":1}"),
    timeline: [
      { kind: TimelineKind::Info, text: "Setting redirects=true", },
      { kind: TimelineKind::Request, text: "GET /", },
      { kind: TimelineKind::Response, text: "HTTP/1.1 200 OK", },
    ],
  }
  let state = detail_state(response=ResponseState::Received(outcome))
  assert_eq(state.response_view, Some(ResponseView::Body))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, Some(ResponseView::Headers))
  let headers_text = response_texts(state).join("\n")
  assert_true(headers_text.contains("Content-Type: application/json"))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, Some(ResponseView::Raw))
  let raw_text = response_texts(state).join("\n")
  assert_true(raw_text.contains("HTTP/1.1 200 OK"))
  assert_true(raw_text.contains("{\"a\":1}"))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, Some(ResponseView::Timeline))
  let timeline_text = response_texts(state).join("\n")
  assert_true(timeline_text.contains("* Setting redirects=true"))
  assert_true(timeline_text.contains("> GET /"))
  assert_true(timeline_text.contains("< HTTP/1.1 200 OK"))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, Some(ResponseView::Body))
}

///|
/// 状态码着色：2xx 绿、3xx 黄、4xx/5xx 红；耗时与大小定宽写在状态行。
async test "status line shows elapsed, size and status color" {
  let state = detail_state(
    response=ResponseState::Received(
      outcome_with("hello", content_type="text/plain"),
    ),
  )
  let lines = response_lines_for(state.details, state.response, {
    view: Some(ResponseView::Body),
    folds: state.folds,
  })
  let status_line = lines[1]
  assert_true(status_line.text().contains("200 OK"))
  assert_true(status_line.text().contains("12ms"))
  assert_true(status_line.text().contains("5 B"))
  assert_eq(status_line.spans[0].style, style_added)
  assert_eq(
    response_style(ResponseState::Received(outcome_with("", status=500))),
    style_removed,
  )
  // 长状态描述（>= 14 列）后仍保留至少 2 个空格再接耗时
  let long_status = detail_state(
    response=ResponseState::Received({
      ..outcome_with("err", status=500),
      reason: "Internal Server Error",
    }),
  )
  let long_lines = response_lines_for(
    long_status.details,
    long_status.response,
    { view: Some(ResponseView::Body), folds: long_status.folds, },
  )
  assert_true(long_lines[1].text().contains("500 Internal Server Error  12ms"))
}

///|
/// 大响应：只解析前 64KB，尾部给「…截断，共 N 字节」。
async test "large response is truncated at 64KB with a notice" {
  let big = "{\"pad\":\"" + spaces(200 * 1024) + "\"}"
  let outcome = outcome_with(big, truncated=true, total=Some(big.length()))
  let state = detail_state(response=ResponseState::Received(outcome))
  let text = response_texts(state).join("\n")
  assert_true(text.contains("…截断，共"))
  assert_true(text.length() < big.length())
  let lines = response_lines_for(state.details, state.response, {
    view: Some(ResponseView::Body),
    folds: state.folds,
  })
  let last = lines[lines.length() - 1].text()
  assert_true(last.contains("…截断，共"))
  assert_true(last.contains(big.length().to_string()))
}

///|
/// 二进制响应：前 512 字节的十六进制 dump。
async test "binary response shows a hex dump of the first 512 bytes" {
  let outcome = outcome_with(
    "\u{0}\u{1}\u{2}",
    content_type="application/octet-stream",
  )
  let state = detail_state(response=ResponseState::Received(outcome))
  let text = response_texts(state).join("\n")
  assert_true(text.contains("00 01 02"))
  assert_true(looks_binary(outcome))
  assert_false(
    looks_binary(outcome_with("plain text", content_type="text/plain")),
  )
  let many = Bytes::make(1024, b'\x00')
  let bigger : SendOutcome = {
    ..outcome,
    body: many,
    body_total: Some(1024),
    truncated: true,
  }
  let dump = response_texts(
    detail_state(response=ResponseState::Received(bigger)),
  ).join("\n")
  assert_true(dump.contains("showing first 512 of 1024 bytes"))
}

///|
/// 顶层对象 / 数组折叠：嵌套节点的路径按子下标编号，重名键也不撞。
async test "nested nodes get distinct fold paths" {
  let state = detail_state(
    response=ResponseState::Received(
      outcome_with("{\"a\":{\"x\":1},\"b\":[{\"y\":2}]}"),
    ),
  )
  let details = state.details.unwrap()
  let lines = response_lines_for(Some(details), state.response, {
    view: Some(ResponseView::Body),
    folds: state.folds,
  })
  let paths = lines
    .filter(fn(l) { l.fold_path is Some(_) })
    .map(fn(l) { l.fold_path.unwrap() })
  assert_eq(paths, ["$", "$/0", "$/1", "$/1/0"])
  state.folds.set("$/0", ())
  let text = response_texts(state).join("\n")
  if !text.contains("  + \"a\": { ... },") {
    fail("folded line missing: " + text)
  }
  assert_false(text.contains("\"x\": 1"))
  assert_true(text.contains("\"y\": 2"))
}

///|
/// 窄屏：详情面板退化掉，画布仍只画列表（不崩、不串行）。
async test "narrow screen renders only the list" {
  let (_, frame) = frame_fixture()
  let layout = Layout::compute(24, 12)
  assert_true(layout.pane(PaneId::Detail) is None)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, { ..frame, layout, })
  let text = rows_text(screen)
  assert_true(text.contains("auth"))
  assert_false(text.contains("── response ───"))
}

///|
/// 请求区按「请求行 + `[- body] [+ headers (n)]` 标签行 + 横线 + 当前标签内容」渲染，
/// 组内单选展开，隐藏内容不占行。
async test "request pane renders banner, single-select tabs and active content" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1}")),
  )
  let details = state.details.unwrap()
  let body_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Body),
    max_width=80,
  )
  let body_texts = body_lines.map(fn(line) { line.text() })
  assert_true(body_texts[0].contains("── request"))
  assert_eq(body_texts[1], "[POST] http://127.0.0.1:8080/auth/login")
  assert_eq(
    body_texts[2],
    "[+ params]  [- body (raw)]  [+ auth]  [+ headers (1+6)]  [+ settings]  [+ curl]",
  )
  assert_true(body_texts[3].contains("─"))
  // raw body 首行是只读语言徽标（点开标签才看得到类型）
  assert_eq(body_texts[4], "[json]")
  assert_eq(body_texts[5], "- {")
  assert_eq(body_texts[6], "    \"user\": \"a\"")
  assert_eq(body_texts[7], "  }")
  // 默认隐藏内置请求头：内置切换行在最前面，下方显示自定义请求头（含禁用项）
  let headers_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Headers),
    max_width=80,
  )
  let headers_texts = headers_lines.map(fn(line) { line.text() })
  assert_eq(headers_texts[0], body_texts[0])
  assert_eq(headers_texts[1], body_texts[1])
  assert_eq(
    headers_texts[2],
    "[+ params]  [+ body (raw)]  [+ auth]  [- headers (1+6)]  [+ settings]  [+ curl]",
  )
  assert_eq(headers_texts[3], body_texts[3])
  // builtin / custom 两个分类标签始终显示，即使内置头是折叠状态
  assert_eq(headers_texts[4], "[+ builtin (7)]")
  assert_eq(headers_texts[5], "[custom]")
  assert_true(headers_texts[6].contains("[*] Content-Type"))
  assert_true(headers_texts[7].contains("[ ] X-Legacy"))
  assert_eq(headers_texts.length(), 8)
  let header_row = headers_lines[6]
  assert_eq(header_row.spans[0].text, "[*] ")
  assert_eq(header_row.spans[1].style, style_key)
  assert_eq(header_row.spans[1].text, "Content-Type  ")
  assert_eq(header_row.spans[2].text, "application/json")
  let disabled_row = headers_lines[7]
  assert_eq(disabled_row.spans[0].text, "[ ] ")
  assert_eq(disabled_row.spans[1].style, style_dim)
  let hidden_joined = headers_texts.join("\n")
  assert_false(hidden_joined.contains("User-Agent"))
  // 展开内置请求头后：内置头不再按来源分组，被自定义覆盖的 body Content-Type 显示为阴影 `(overridden)`
  let shown_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Headers),
    show_builtin=true,
    max_width=80,
  )
  let shown_texts = shown_lines.map(fn(line) { line.text() })
  assert_eq(
    shown_texts[2],
    "[+ params]  [+ body (raw)]  [+ auth]  [- headers (1+6)]  [+ settings]  [+ curl]",
  )
  assert_eq(shown_texts[4], "[- builtin (7)]")
  assert_true(shown_texts[5].contains("Content-Type"))
  assert_true(shown_texts[5].contains("(overridden)"))
  assert_eq(shown_lines[5].spans[0].style, style_dim)
  assert_eq(shown_lines[5].spans[1].style, style_dim)
  assert_eq(shown_texts[12], "[custom]")
  let joined_headers = shown_texts.join("\n")
  assert_false(joined_headers.contains("[mpost default]"))
  assert_false(joined_headers.contains("[body content-type]"))
  assert_true(joined_headers.contains("User-Agent"))
  assert_true(joined_headers.contains("mpost"))
  assert_false(joined_headers.contains("mpost  [mpost]"))
  let collapsed_lines = request_lines_for(details, tab=None, max_width=80)
  let collapsed_texts = collapsed_lines.map(fn(line) { line.text() })
  assert_eq(collapsed_texts.length(), 3)
  assert_eq(
    collapsed_texts[2],
    "[+ params]  [+ body (raw)]  [+ auth]  [+ headers (1+6)]  [+ settings]  [+ curl]",
  )
}

///|
/// 两列表格：key 列按最长的键补齐宽度（超长截断到 24 列），空 headers 给 `(none)`。
async test "headers table aligns the key column" {
  let rows = table_lines([
    ("Host", "example.com"),
    ("X-Very-Long-Header-Name-Here", "1"),
  ])
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].spans[0].text, "Host" + spaces(24 - 4 + 2))
  assert_eq(rows[1].spans[0].text, "X-Very-Long-Header-Na..." + "  ")
  assert_false(rows[0].text().contains("\n"))
}

///|
/// 没有 header / 没有 body 时用一句话占位，不画空表。
async test "empty headers and body collapse to placeholders" {
  let collection = @collection.Collection::new(
    "bare",
    [
      @collection.Item::new(
        "bare",
        Some(
          @collection.Request::new(
            "GET",
            @collection.Url::make("https://example.com/bare"),
          ),
        ),
      ),
    ],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let texts = request_lines_for(state.details.unwrap(), max_width=80).map(fn(
    line,
  ) {
    line.text()
  })
  assert_true(texts[0].contains("── request"))
  assert_eq(texts[1], "[GET] https://example.com/bare")
  assert_eq(
    texts[2],
    "[+ params]  [- body (none)]  [+ auth]  [+ headers (0+5)]  [+ settings]  [+ curl]",
  )
  assert_eq(texts[4], "- body (none)")
}

///|
/// auth 配置会自动体现在有效请求头列表与 auth 标签页中；显式设置同名头时以显式为准。
async test "auth config generates request header and displays in headers and auth tabs" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(@collection.Auth::make("bearer", Map([("token", "sec-123")])))
  let collection = @collection.Collection::new(
    "auth-demo",
    [@collection.Item::new("me", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  let hidden_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Headers),
    max_width=80,
  )
  let hidden_text = hidden_lines.map(fn(l) { l.text() }).join("\n")
  assert_true(hidden_text.contains("[- headers (0+6)]"))
  assert_true(hidden_text.contains("[+ builtin (6)]"))
  assert_false(hidden_text.contains("Authorization"))
  let header_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Headers),
    show_builtin=true,
    max_width=80,
  )
  let header_text = header_lines.map(fn(l) { l.text() }).join("\n")
  assert_true(header_text.contains("[- headers (0+6)]"))
  assert_true(header_text.contains("[- builtin (6)]"))
  assert_false(header_text.contains("[auth]"))
  assert_true(header_text.contains("Authorization"))
  // auth 凭据默认遮蔽，展开内置头也不能直接看到明文
  assert_true(header_text.contains("Bearer *******"))
  assert_false(header_text.contains("sec-123"))
  let shown_header_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Headers),
    show_builtin=true,
    show_secrets=true,
    max_width=80,
  )
  assert_true(
    shown_header_lines
    .map(fn(l) { l.text() })
    .join("\n")
    .contains("Bearer sec-123"),
  )
  assert_false(header_text.contains("[mpost default]"))
  assert_true(header_text.contains("User-Agent"))
  assert_true(header_text.contains("mpost"))
  assert_false(header_text.contains("mpost  [mpost]"))
  let auth_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Auth),
    max_width=80,
  )
  let auth_text = auth_lines.map(fn(l) { l.text() }).join("\n")
  assert_true(auth_text.contains("[+ body (none)]"))
  assert_true(auth_text.contains("[- auth (bearer)]"))
  assert_true(auth_text.contains("bearer"))
  assert_true(auth_text.contains("[show secrets]"))
  assert_true(auth_text.contains("*******"))
  assert_false(auth_text.contains("sec-123"))
  let shown_auth_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Auth),
    show_secrets=true,
    max_width=80,
  )
  let shown_auth_text = shown_auth_lines.map(fn(l) { l.text() }).join("\n")
  assert_true(shown_auth_text.contains("[hide secrets]"))
  assert_true(shown_auth_text.contains("sec-123"))
  let send = details.request.unwrap().to_send_request()
  assert_true(send.headers.contains(("Authorization", "Bearer sec-123")))
}

///|
/// UTF-8 边界对齐：截断落在多字节字符中间时不劈开字符，不产生 U+FFFD。
async test "utf8_safe_prefix_len aligns to character boundary" {
  let bytes = @utf8.encode("abc中文def")
  // "abc" = 3 字节，"中" = 3 字节（索引 3..6）
  assert_eq(utf8_safe_prefix_len(bytes, 4), 3)
  assert_eq(utf8_safe_prefix_len(bytes, 5), 3)
  assert_eq(utf8_safe_prefix_len(bytes, 6), 6)
  assert_eq(utf8_safe_prefix_len(bytes, 100), bytes.length())
}

///|
/// 超长单行软折行：把 100KB 单行 HTML 拆成多行，光标可逐行移动。
async test "response_lines_for wraps long single-line HTML when wrap_width is set" {
  let html = "<!DOCTYPE html><html><body>" + "a".repeat(500) + "</body></html>"
  let outcome = outcome_with(html, content_type="text/html; charset=utf-8")
  let state = detail_state(response=ResponseState::Received(outcome))
  let unwrapped = response_lines_for(state.details, state.response, {
    view: Some(ResponseView::Body),
    folds: state.folds,
  })
  let wrapped = response_lines_for(
    state.details,
    state.response,
    { view: Some(ResponseView::Body), folds: state.folds, },
    wrap_width=40,
  )
  // header 4 行 + 未折行 1 行 = 5 行；折行后应明显多于 5 行
  assert_eq(unwrapped.length(), 5)
  assert_true(wrapped.length() > 15)
}

///|
/// 浏览态渲染 `params` 与多模式 `body`（`file` / `urlencoded` / `formdata`）。
async test "request pane renders params tab and non-raw body modes" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("https://api.example.com/upload?bucket=img", query=[
      @collection.Param::make("bucket", "img"),
      @collection.Param::make("tag", "{{tag}}"),
    ]),
  ).with_body(
    @collection.Body::make("formdata", formdata=[
      @collection.Param::make("title", "hi"),
      @collection.Param::make_file("file", "./a.png"),
    ]),
  )
  let collection = @collection.Collection::new(
    "upload-demo",
    [@collection.Item::new("upload", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  let body_text = request_lines_for(
      details,
      tab=Some(RequestTab::Body),
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(body_text.contains("[- body (formdata)]"))
  assert_true(body_text.contains("[+ params (2)]"))
  assert_true(body_text.contains("[formdata]"))
  assert_true(body_text.contains("[file] ./a.png"))
  let params_text = request_lines_for(details, tab=Some(RequestTab::Params))
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(params_text.contains("[- params (2)]"))
  assert_true(params_text.contains("bucket"))
  assert_true(params_text.contains("{{tag}}"))
}

///|
/// 内置请求头包含 auth / body 类型 / mpost 三类来源，默认隐藏，展开后带来源标注且不重复显式头。
async test "builtin headers include auth, body content-type, and mpost defaults" {
  let req = @collection.Request::new(
      "POST",
      @collection.Url::make("https://api.example.com/submit"),
    )
    .with_headers([@collection.Header::make("X-Custom", "v1")])
    .with_auth(@collection.Auth::make("bearer", Map([("token", "tok-1")])))
    .with_body(
      @collection.Body::make("urlencoded", urlencoded=[
        @collection.Param::make("a", "1"),
      ]),
    )
  let collection = @collection.Collection::new(
    "builtin-demo",
    [@collection.Item::new("submit", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  let entries = details.request.unwrap().effective_header_entries()
  let (explicit, builtin) = split_header_entries(entries)
  assert_eq(explicit, [
    {
      key: "X-Custom",
      value: "v1",
      source: HeaderSource::Explicit,
      enabled: true,
      overridden: false,
    },
  ])
  // auth(Authorization) + body(Content-Type) + mpost(Host, Connection, Accept, Accept-Encoding, User-Agent, Content-Length) = 8
  assert_eq(builtin.length(), 8)
  assert_true(
    builtin.contains({
      key: "Authorization",
      value: "Bearer tok-1",
      source: HeaderSource::Auth,
      enabled: true,
      overridden: false,
    }),
  )
  assert_true(
    builtin.contains({
      key: "Content-Type",
      value: "application/x-www-form-urlencoded",
      source: HeaderSource::Body,
      enabled: true,
      overridden: false,
    }),
  )
  assert_true(
    builtin.contains({
      key: "User-Agent",
      value: "mpost",
      source: HeaderSource::Mpost,
      enabled: true,
      overridden: false,
    }),
  )
  // 默认隐藏：顶部显示 1+8，正文只有 X-Custom 和 `[+ builtin (8)]`
  let hidden = request_lines_for(
      details,
      tab=Some(RequestTab::Headers),
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(hidden.contains("[- headers (1+8)]"))
  assert_true(hidden.contains("X-Custom"))
  assert_true(hidden.contains("[+ builtin (8)]"))
  assert_false(hidden.contains("Authorization"))
  assert_false(hidden.contains("application/x-www-form-urlencoded"))
  assert_false(hidden.contains("User-Agent"))
  // 展开后顶部仍显示 1+8，按分组展示三类内置头，且行尾不带后缀
  let shown = request_lines_for(
      details,
      tab=Some(RequestTab::Headers),
      show_builtin=true,
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(shown.contains("[- headers (1+8)]"))
  assert_true(shown.contains("[- builtin (8)]"))
  assert_true(shown.contains("Bearer *****"))
  assert_false(shown.contains("tok-1"))
  let shown_revealed = request_lines_for(
      details,
      tab=Some(RequestTab::Headers),
      show_builtin=true,
      show_secrets=true,
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(shown_revealed.contains("Bearer tok-1"))
  assert_true(shown.contains("application/x-www-form-urlencoded"))
  assert_true(shown.contains("User-Agent"))
  assert_true(shown.contains("[custom]"))
  assert_false(shown.contains("[auth]"))
  assert_false(shown.contains("[body content-type]"))
  assert_false(shown.contains("[mpost default]"))
}

///|
async test "graphql body: 浏览态显示 query / variables 与非法 JSON 提示" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("https://api.example.com/graphql"),
  ).with_body(
    @collection.Body::make(
      "graphql",
      graphql_query="query Q($id: ID!) { user(id: $id) { name } }",
      graphql_variables="{\"id\": {{userId}}}",
    ),
  )
  let collection = @collection.Collection::new(
    "gql-demo",
    [@collection.Item::new("gql", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  // `{{userId}}` 未定义：卡在 JSON 里解不出来，标红提示
  assert_true(details.undefined_vars.contains("userId"))
  let text = request_lines_for(
      details,
      tab=Some(RequestTab::Body),
      max_width=100,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(text.contains("[- body (graphql)]"))
  assert_true(text.contains("[graphql]"))
  assert_true(text.contains("query"))
  assert_true(text.contains("variables"))
  assert_true(text.contains("graphql variables is not valid JSON"))
}

///|
async test "graphql body: variables 合法时不报错，插值后与发送内容一致" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("https://api.example.com/graphql"),
  ).with_body(
    @collection.Body::make(
      "graphql",
      graphql_query="query { user(id: {{userId}}) { name } }",
      graphql_variables="{\"id\": {{userId}}}",
    ),
  )
  let collection = @collection.Collection::new(
    "gql-demo",
    [@collection.Item::new("gql", Some(req))],
    [@collection.Variable::new("userId", "42")],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  assert_true(details.undefined_vars.is_empty())
  let request = details.request.unwrap()
  assert_eq(request.body_config.mode, BodyMode::GraphQL)
  assert_eq(
    request.body_config.graphql_query,
    "query { user(id: 42) { name } }",
  )
  assert_eq(
    request.body,
    Some(
      "{\"query\":\"query { user(id: 42) { name } }\",\"variables\":{\"id\":42}}",
    ),
  )
  assert_true(
    request
    .effective_header_entries()
    .any(fn(e) { e.key == "Content-Type" && e.value == "application/json" }),
  )
}

///|
test "response_lines_for caps render recursion on deeply nested JSON and XML" {
  let deep_json = "[".repeat(90) + "1" + "]".repeat(90)
  let outcome_json = outcome_with(deep_json)
  let lines_json = response_lines_for(
    None,
    ResponseState::Received(outcome_json),
    { view: Some(ResponseView::Body), folds: Map([]), },
  )
  assert_true(lines_json.length() > 0)
  let deep_xml = "<a>".repeat(90) + "x" + "</a>".repeat(90)
  let outcome_xml = outcome_with(deep_xml)
  let lines_xml = response_lines_for(
    None,
    ResponseState::Received(outcome_xml),
    { view: Some(ResponseView::Body), folds: Map([]), },
  )
  assert_true(lines_xml.length() > 0)
}

///|
/// auth 敏感字段默认遮蔽：Basic 的 password、ApiKey 的 key/value 都要先点
/// `[show secrets]` 才显示明文；用户名与 `in` 位置不算凭据，保持可见。
async test "auth basic and apikey secret fields are masked until revealed" {
  let basic_req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(
    @collection.Auth::make(
      "basic",
      Map([("username", "alice"), ("password", "pa55")]),
    ),
  )
  let basic_collection = @collection.Collection::new(
    "basic-demo",
    [@collection.Item::new("me", Some(basic_req))],
    [],
    Json::object(Map([])),
  )
  let basic_state = AppState::new(basic_collection, start=StartConfig::new())
  basic_state.refresh_details_after_action()
  let basic_details = basic_state.details.unwrap()
  let basic_text = request_lines_for(
      basic_details,
      tab=Some(RequestTab::Auth),
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(basic_text.contains("alice"))
  assert_true(basic_text.contains("password"))
  assert_true(basic_text.contains("****"))
  assert_false(basic_text.contains("pa55"))
  assert_true(basic_text.contains("[show secrets]"))
  let basic_shown = request_lines_for(
      basic_details,
      tab=Some(RequestTab::Auth),
      show_secrets=true,
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(basic_shown.contains("pa55"))
  assert_true(basic_shown.contains("[hide secrets]"))
  let apikey_req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(
    @collection.Auth::make(
      "apikey",
      Map([("key", "X-Key"), ("value", "k1"), ("in", "header")]),
    ),
  )
  let apikey_collection = @collection.Collection::new(
    "apikey-demo",
    [@collection.Item::new("me", Some(apikey_req))],
    [],
    Json::object(Map([])),
  )
  let apikey_state = AppState::new(apikey_collection, start=StartConfig::new())
  apikey_state.refresh_details_after_action()
  let apikey_details = apikey_state.details.unwrap()
  let apikey_text = request_lines_for(
      apikey_details,
      tab=Some(RequestTab::Auth),
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(apikey_text.contains("header"))
  assert_false(apikey_text.contains("X-Key"))
  assert_false(apikey_text.contains("k1"))
  assert_true(apikey_text.contains("*****"))
  assert_true(apikey_text.contains("[show secrets]"))
  let apikey_shown = request_lines_for(
      apikey_details,
      tab=Some(RequestTab::Auth),
      show_secrets=true,
      max_width=80,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(apikey_shown.contains("X-Key"))
  assert_true(apikey_shown.contains("k1"))
}

///|
/// curl 标签默认展示遮蔽后的命令；`show_secrets=true` 或 `y` 复制得到真实命令。
async test "curl tab masks auth credentials by default while copy keeps real command" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(@collection.Auth::make("bearer", Map([("token", "tok-abc")])))
  let collection = @collection.Collection::new(
    "curl-auth",
    [@collection.Item::new("me", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  let masked = request_lines_for(
      details,
      tab=Some(RequestTab::Curl),
      max_width=100,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(masked.contains("Bearer *******"))
  assert_false(masked.contains("tok-abc"))
  let shown = request_lines_for(
      details,
      tab=Some(RequestTab::Curl),
      show_secrets=true,
      max_width=100,
    )
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(shown.contains("Bearer tok-abc"))
  state.copy_current_curl()
  guard state.pending_effect is Some(Effect::CopyText(text)) else {
    fail("expected CopyText effect")
  }
  assert_true(text.contains("Bearer tok-abc"))
}
