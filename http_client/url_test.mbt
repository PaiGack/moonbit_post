///|
test "url: plain http with port and path" {
  let u = @http_client.HttpUrl::parse("http://example.com:8080/a/b?x=1&y=2")
  assert_eq(u.scheme, "http")
  assert_eq(u.host, "example.com")
  assert_eq(u.port, 8080)
  assert_true(u.port_explicit)
  assert_eq(u.path, "/a/b")
  assert_eq(u.query.length(), 2)
  assert_eq(u.query[0].key, "x")
  assert_eq(u.query[0].value, "1")
  assert_eq(u.request_target(), "/a/b?x=1&y=2")
  assert_eq(u.host_header(), "example.com:8080")
}

///|
test "url: default ports are omitted from Host" {
  let a = @http_client.HttpUrl::parse("http://example.com/")
  assert_eq(a.port, 80)
  assert_eq(a.host_header(), "example.com")
  let b = @http_client.HttpUrl::parse("https://example.com/")
  assert_eq(b.port, 443)
  assert_eq(b.host_header(), "example.com")
  assert_true(b.is_tls())
}

///|
test "url: missing scheme defaults to http, empty path becomes /" {
  let u = @http_client.HttpUrl::parse("example.com/get")
  assert_eq(u.scheme, "http")
  assert_eq(u.host, "example.com")
  assert_eq(u.path, "/get")
  let v = @http_client.HttpUrl::parse("http://example.com")
  assert_eq(v.path, "/")
}

///|
test "url: IPv6 host keeps brackets in Host header" {
  let u = @http_client.HttpUrl::parse("http://[::1]:8080/x")
  assert_eq(u.host, "::1")
  assert_eq(u.port, 8080)
  assert_eq(u.host_header(), "[::1]:8080")
}

///|
test "url: percent encoding of path and query round-trips" {
  let u = @http_client.HttpUrl::parse("https://h/p/a b?q=a+b&r=%E4%B8%AD")
  assert_eq(u.path, "/p/a%20b")
  assert_eq(u.query[0].value, "a b")
  assert_eq(u.query[1].value, "中")
  // 拼回 target 时重新编码，空格要变成 %20 而不是 +
  assert_eq(u.request_target(), "/p/a%20b?q=a%20b&r=%E4%B8%AD")
}

///|
test "url: userinfo is decoded and not leaked by to_string" {
  let u = @http_client.HttpUrl::parse("http://us%40er:p%3Ass@example.com/x")
  assert_eq(u.username, Some("us@er"))
  assert_eq(u.password, Some("p:ss"))
  assert_eq(u.to_string(), "http://example.com/x")
}

///|
test "url: errors" {
  assert_eq(url_err_of("http://example.com:99999/"), "invalid-url")
  assert_eq(url_err_of("ftp://example.com/"), "scheme")
  assert_eq(url_err_of("http:///path"), "invalid-url")
  assert_eq(url_err_of(""), "invalid-url")
}

///|
fn url_err_of(text : String) -> String {
  let _ = ignore(@http_client.HttpUrl::parse(text)) catch {
    @http_client.InvalidUrl(_) => return "invalid-url"
    @http_client.UnsupportedScheme(_) => return "scheme"
    _ => return "other"
  }
  "no-error"
}

///|
test "url: from_collection uses raw when present" {
  let json : Json = {
    "info": { "name": "u" },
    "item": [
      { "name": "r", "request": { "url": "http://api.example.com/v1/users" } },
    ],
  }
  let u = @collection.parse_collection(json).request_items()[0].request.unwrap().url
  let h = @http_client.HttpUrl::from_collection(u)
  assert_eq(h.host, "api.example.com")
  assert_eq(h.path, "/v1/users")
}

///|
test "url: from_collection rebuilds an url that has no raw" {
  let json : Json = {
    "info": { "name": "u" },
    "item": [
      {
        "name": "r",
        "request": {
          "url": {
            "protocol": "http",
            "host": ["api", "example", "com"],
            "port": "8080",
            "path": ["v1", "users"],
            "query": [{ "key": "q", "value": "1" }],
          },
        },
      },
    ],
  }
  let u = @collection.parse_collection(json).request_items()[0].request.unwrap().url
  let h = @http_client.HttpUrl::from_collection(u)
  assert_eq(h.host, "api.example.com")
  assert_eq(h.port, 8080)
  assert_eq(h.request_target(), "/v1/users?q=1")
}
