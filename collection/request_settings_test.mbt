///|
/// 单请求设置（`x-mpost-settings`）：读写 / 未知字段保留 / 非法值容错。
test "request_settings: x-mpost-settings 读写、覆盖与未知字段保留" {
  let doc : Json = {
    "method": Json::string("GET"),
    "url": { "raw": Json::string("https://example.com/demo") },
    "x-mpost-settings": {
      "timeout_ms": Json::number(1500.0),
      "connect_timeout_ms": Json::string("abc"),
      "verify_tls": Json::boolean(false),
      "follow_redirects": Json::boolean(false),
      "note": Json::string("keep me"),
    },
  }
  let req = match @collection.request_from_json(doc) {
    Some(req) => req
    None => fail("request_from_json failed")
  }
  let settings = req.request_settings()
  assert_eq(settings.timeout_ms, Some(1500))
  assert_eq(settings.connect_timeout_ms, None)
  assert_eq(settings.verify_tls, Some(false))
  assert_eq(settings.follow_redirects, Some(false))
  // 改一个字段：其它已知字段与嵌套未知字段原样保留（未设置的字段不显式写出）
  let updated = req.with_request_settings(
    settings.with_timeout(2500).with_verify_tls(true),
  )
  let again = updated.request_settings()
  assert_eq(again.timeout_ms, Some(2500))
  assert_eq(again.verify_tls, Some(true))
  assert_eq(again.follow_redirects, Some(false))
  guard updated.to_json() is Object(m) else {
    fail("request did not serialize to object")
  }
  guard m.get("x-mpost-settings") is Some(Object(nested)) else {
    fail("x-mpost-settings missing after update")
  }
  assert_eq(nested.get("note"), Some(Json::string("keep me")))
  assert_eq(nested.get("timeout_ms"), Some(Json::number(2500.0)))
  assert_eq(nested.get("verify_tls"), Some(Json::boolean(true)))
  // 全部清空：摘掉整个键（没有嵌套未知字段时）
  let bare = @collection.Request::new(
    "GET",
    @collection.Url::make("https://example.com"),
  ).with_request_settings(
    @collection.RequestSettings::empty()
    .with_timeout(10)
    .with_follow_redirects(false),
  )
  let cleared = bare.with_request_settings(@collection.RequestSettings::empty())
  assert_true(cleared.extra.get("x-mpost-settings") is None)
  assert_true(cleared.request_settings().is_empty())
}
