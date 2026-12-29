///|
async test "error: error_text 把 HttpError 渲染成人话而不是 Debug 包装" {
  let (server, port) = start_server()
  // 端口关掉，保证连接被拒绝
  server.close()
  let url = @http_client.HttpUrl::parse(
    "http://127.0.0.1:" + port.to_string() + "/",
  )
  let caught : Error? = try {
    ignore(@http_client.send(@http_client.HttpRequest::new("GET", url)))
    None
  } catch {
    e => Some(e)
  }
  guard caught is Some(err) else { fail("expected a connect error") }
  let text = @http_client.error_text(err)
  assert_true(text.has_prefix("connect failed: "))
  assert_false(text.contains("HttpError"))
  assert_true(text.contains("127.0.0.1:"))
}
