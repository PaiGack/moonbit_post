///|
/// XML 响应体渲染成可折叠树形，支持按节点路径折叠与展开。
async test "xml response body renders foldable tree and respects folds" {
  let xml = "<?xml version=\"1.0\"?><root><user id=\"1\"><name>Alice</name><empty/></user></root>"
  let outcome = outcome_with(xml, content_type="application/xml")
  let state = detail_state(response=Received(outcome))
  let lines = response_lines_for(state.details, state.response, {
    view: Some(Body),
    folds: state.folds,
  })
  let texts = lines.map(fn(line) { line.text() })
  assert_true(texts.contains("  <?xml version=\"1.0\"?>"))
  assert_true(texts.contains("- <root>"))
  assert_true(texts.contains("  - <user id=\"1\">"))
  assert_true(texts.contains("      <name>Alice</name>"))
  assert_true(texts.contains("      <empty />"))
  assert_true(texts.contains("    </user>"))
  assert_true(texts.contains("  </root>"))
  state.folds.set("$/0", ())
  let folded = response_lines_for(state.details, state.response, {
    view: Some(Body),
    folds: state.folds,
  })
  let folded_texts = folded.map(fn(line) { line.text() })
  assert_true(folded_texts.contains("  + <user id=\"1\">...</user>"))
  assert_false(folded_texts.contains("      <name>Alice</name>"))
}

///|
/// 请求体为 XML 时同样支持节点折叠，且与响应区折叠互不干扰。
async test "xml request body renders foldable tree" {
  let xml = "<order><item sku=\"A1\">book</item></order>"
  let details : DetailSource = {
    name: "create order",
    path: "orders/create",
    id: None,
    request: Some({
      http_method: "POST",
      url: "https://example.com/orders",
      redacted_url: "https://example.com/orders",
      query_params: [],
      headers: [],
      header_items: [],
      disabled_builtins: [],
      body: Some(xml),
      body_config: BodyConfig::none(),
      auth: AuthConfig::none(),
      description: None,
      ws_message: "",
      ws_presets: [],
      request_settings: @collection.RequestSettings::empty(),
    }),
    undefined_vars: [],
    message: None,
    curl_text: None,
    masked_curl_text: None,
    revealed_curl_text: None,
    effective_limits: RequestLimits::default(),
  }
  let folds : Map[String, Unit] = Map([])
  let lines = request_lines_for(details, tab=Some(Body), folds~, max_width=80)
  let texts = lines.map(fn(line) { line.text() })
  // raw body 的只读语言徽标：第 0 行 URL，第 1 行 Tab，第 2 行徽标
  assert_eq(texts[2], "[xml]")
  assert_eq(texts[3], "- <order>")
  assert_eq(texts[4], "    <item sku=\"A1\">book</item>")
  assert_eq(texts[5], "  </order>")
  folds.set("req:$", ())
  let folded = request_lines_for(details, tab=Some(Body), folds~, max_width=80)
  assert_eq(folded[3].text(), "+ <order>...</order>")
  assert_eq(folded.length(), 4)
}

///|
/// JSON / XML 请求体未显式配置 Content-Type 时自动推断请求头，显式配置时不覆盖。
async test "json and xml bodies auto-configure Content-Type header" {
  let json_req : PreparedRequest = {
    http_method: "POST",
    url: "https://example.com/items",
    redacted_url: "https://example.com/items",
    query_params: [],
    headers: [],
    header_items: [],
    disabled_builtins: [],
    body: Some("{\"a\":1}"),
    body_config: BodyConfig::none(),
    auth: AuthConfig::none(),
    description: None,
    ws_message: "",
    ws_presets: [],
    request_settings: @collection.RequestSettings::empty(),
  }
  assert_true(
    json_req.effective_headers().contains(("Content-Type", "application/json")),
  )
  assert_true(
    json_req.to_send_request().headers.contains(
      ("Content-Type", "application/json"),
    ),
  )
  let xml_req : PreparedRequest = {
    http_method: "POST",
    url: "https://example.com/items",
    redacted_url: "https://example.com/items",
    query_params: [],
    headers: [],
    header_items: [],
    disabled_builtins: [],
    body: Some("<root><a/></root>"),
    body_config: BodyConfig::none(),
    auth: AuthConfig::none(),
    description: None,
    ws_message: "",
    ws_presets: [],
    request_settings: @collection.RequestSettings::empty(),
  }
  assert_true(
    xml_req.effective_headers().contains(("Content-Type", "application/xml")),
  )
  assert_true(
    xml_req.to_send_request().headers.contains(
      ("Content-Type", "application/xml"),
    ),
  )
  let explicit_req : PreparedRequest = {
    http_method: "POST",
    url: "https://example.com/items",
    redacted_url: "https://example.com/items",
    query_params: [],
    headers: [("content-type", "application/soap+xml")],
    header_items: [],
    disabled_builtins: [],
    body: Some("<root><a/></root>"),
    body_config: BodyConfig::none(),
    auth: AuthConfig::none(),
    description: None,
    ws_message: "",
    ws_presets: [],
    request_settings: @collection.RequestSettings::empty(),
  }
  let ct_headers = explicit_req
    .effective_headers()
    .filter(fn(h) { h.0.to_lower() == "content-type" })
  assert_eq(ct_headers.length(), 1)
  assert_eq(ct_headers[0].1, "application/soap+xml")
}
