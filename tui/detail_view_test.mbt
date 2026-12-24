///|
/// P3 详情 / 响应渲染单测。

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
/// 响应区展开后的所有行文本。
fn response_texts(state : AppState) -> Array[String] {
  let details = state.details.unwrap()
  detail_lines_for(details, state.response, {
    view: state.response_view,
    folds: state.folds,
  }).map(fn(line) { line.text() })
}

///|
/// JSON 响应默认格式化：key / string / number 各自着色，且带缩进。
async test "json body is formatted with syntax colors" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1,\"b\":\"x\"}")),
  )
  let lines = detail_lines_for(state.details.unwrap(), state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let texts = lines.map(fn(line) { line.text() })
  assert_true(texts.contains("- {"))
  assert_true(texts.contains("    \"a\": 1,"))
  assert_true(texts.contains("    \"b\": \"x\""))
  // 着色：key 行里分别有 key / number 样式的片段
  let key_line = lines.filter(fn(l) { l.text() == "    \"a\": 1," })[0]
  let styles = key_line.spans.map(fn(sp) { sp.style })
  assert_true(styles.contains(style_key))
  assert_true(styles.contains(style_number))
  let str_line = lines.filter(fn(l) { l.text() == "    \"b\": \"x\"" })[0]
  assert_true(str_line.spans.map(fn(sp) { sp.style }).contains(style_string))
}

///|
/// 折叠：`←` / `Space` 在详情光标所在的可折叠节点上切折叠态，子行消失。
async test "collapsing a json node hides its children" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1,\"b\":[1,2]}")),
  )
  ignore(apply_action(Action::NextFocus, state))
  assert_eq(state.focus, Focus::Detail)
  state.detail_scroll.window = 20
  // 光标落在顶层对象那一行（响应区第一行是状态行、空行 + 视图提示）
  let details = state.details.unwrap()
  let lines = detail_lines_for(details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let fold_row = match lines.search_by(fn(l) { l.fold_path == Some("$") }) {
    Some(index) => index
    None => fail("top-level object is not foldable")
  }
  state.detail_cursor = fold_row
  ignore(apply_action(Action::Toggle, state))
  assert_true(state.folds.contains("$"))
  let after = response_texts(state)
  assert_true(after.join("\n").contains("+ { ... }"))
  assert_false(after.join("\n").contains("\"a\": 1,"))
  // 再按一次展开
  ignore(apply_action(Action::Toggle, state))
  assert_false(state.folds.contains("$"))
  assert_true(response_texts(state).contains("    \"a\": 1,"))
}

///|
/// `s` 切换响应视图：body → headers → raw → body。
async test "s cycles the response view" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1}")),
  )
  assert_eq(state.response_view, ResponseView::Body)
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, ResponseView::Headers)
  let headers_text = response_texts(state).join("\n")
  assert_true(headers_text.contains("Content-Type: application/json"))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, ResponseView::Raw)
  let raw_text = response_texts(state).join("\n")
  assert_true(raw_text.contains("HTTP/1.1 200 OK"))
  assert_true(raw_text.contains("{\"a\":1}"))
  ignore(apply_action(Action::SwitchView, state))
  assert_eq(state.response_view, ResponseView::Body)
}

///|
/// 状态码着色：2xx 绿、3xx 黄、4xx/5xx 红；耗时与大小写在状态行。
async test "status line shows elapsed, size and status color" {
  let state = detail_state(
    response=ResponseState::Received(
      outcome_with("hello", content_type="text/plain"),
    ),
  )
  let lines = detail_lines_for(state.details.unwrap(), state.response, {
    view: ResponseView::Body,
    folds: state.folds,
  })
  let status_line = lines.filter(fn(l) { l.text().contains("200 OK") })[0]
  assert_true(status_line.text().contains("12ms"))
  assert_true(status_line.text().contains("5 B"))
  assert_eq(status_line.spans[0].style, style_added)
  assert_eq(
    response_style(ResponseState::Received(outcome_with("", status=500))),
    style_removed,
  )
}

///|
/// 大响应：只解析前 64KB，尾部给「…截断，共 N 字节」。
async test "large response is truncated at 64KB with a notice" {
  let big = "{\"pad\":\"" + spaces(200 * 1024) + "\"}"
  let outcome = outcome_with(big, truncated=true, total=Some(big.length()))
  let state = detail_state(response=ResponseState::Received(outcome))
  let text = response_texts(state).join("\n")
  assert_true(text.contains("…截断，共"))
  // 只解析了前 64KB：超出部分没有被整段吐出来
  assert_true(text.length() < big.length())
  let lines = detail_lines_for(state.details.unwrap(), state.response, {
    view: ResponseView::Body,
    folds: state.folds,
  })
  let last = lines[lines.length() - 1].text()
  assert_true(last.has_prefix("…截断，共"))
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
  // 超过 512 字节只 dump 512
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
  let lines = detail_lines_for(details, state.response, {
    view: ResponseView::Body,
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
  assert_false(text.contains("--- response ---"))
}

///|
/// 请求区按「一行 `[方法] 协议://uri` + `- headers` 表 + `- body` + `- response`」摊开。
async test "request pane renders method+url line, headers table and sections" {
  let state = detail_state(
    response=ResponseState::Received(outcome_with("{\"a\":1}")),
  )
  let details = state.details.unwrap()
  let lines = detail_lines_for(details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let texts = lines.map(fn(line) { line.text() })
  // 第一行：请求方式与协议://uri 同行
  assert_eq(texts[0], "[POST] http://127.0.0.1:8080/auth/login")
  assert_eq(lines[0].spans[0].text, "[POST] ")
  assert_eq(lines[0].spans[0].style, style_active)
  // headers 一节：标题带计数，表里 key / value 分两段、key 列对齐
  assert_true(texts.contains("- headers (1)"))
  let header_row = lines.filter(fn(l) { l.text().contains("Content-Type") })[0]
  assert_eq(header_row.spans[0].style, style_key)
  assert_eq(header_row.spans[0].text, "Content-Type  ")
  assert_eq(header_row.spans[1].text, "application/json")
  // body 一节
  assert_true(texts.contains("- body"))
  assert_true(texts.contains("{ \"user\": \"a\" }"))
  // response 一节：标题 + 视图提示在同一行，状态行 / 响应体在下面
  let response_header = lines.filter(fn(l) { l.text().has_prefix("- response") })[0]
  assert_true(response_header.text().contains("[view: body]"))
  let status = lines.filter(fn(l) { l.text().contains("200 OK") })[0]
  assert_eq(status.spans[0].style, style_added)
}

///|
/// 两列表格：key 列按最长的键补齐宽度（超长截断到 24 列），空 headers 给 `(none)`。
async test "headers table aligns the key column" {
  let rows = table_lines([
    ("Host", "example.com"),
    ("X-Very-Long-Header-Name-Here", "1"),
  ])
  assert_eq(rows.length(), 2)
  // key 列宽 = min(最长的键 28, 24) + 2 空格
  assert_eq(rows[0].spans[0].text, "Host" + spaces(24 - 4 + 2))
  // 超长键截断到 24 列（末尾 `...`，不会撑歪值那一列）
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
  let texts = detail_lines_for(state.details.unwrap(), state.response, {
    view: ResponseView::Body,
    folds: state.folds,
  }).map(fn(line) { line.text() })
  assert_eq(texts[0], "[GET] https://example.com/bare")
  assert_true(texts.contains("- headers"))
  assert_true(texts.contains("(none)"))
  assert_true(texts.contains("- body (empty)"))
}
