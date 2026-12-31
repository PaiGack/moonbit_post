///|
test "redirect: 拒绝 HTTPS -> HTTP 降级重定向" {
  let https_url = HttpUrl::parse("https://example.com/start")
  let outcome = try {
    ignore(resolve_redirect_url(https_url, "http://example.com/plain"))
    "ok"
  } catch {
    UnsupportedScheme(msg) => msg
    other => error_text(other)
  }
  assert_true(outcome.contains("HTTPS to HTTP downgrade"))
  // 同协议与 HTTP -> HTTPS 升迁正常放行
  let http_url = HttpUrl::parse("http://example.com/start")
  assert_eq(
    resolve_redirect_url(http_url, "https://example.com/secure").scheme,
    "https",
  )
  assert_eq(
    resolve_redirect_url(https_url, "/relative").to_string(),
    "https://example.com/relative",
  )
}
