///|
fn find_cookie_header(req : @collection.Request) -> @collection.Header? {
  for header in req.headers {
    if header.key == "Cookie" {
      return Some(header)
    }
  }
  None
}

///|
test "curl: -b <文件> 按目标 URL 匹配展开为 Cookie 头" {
  let netscape = "# Netscape HTTP Cookie File\n" +
    ".example.com\tTRUE\t/\tTRUE\t0\tsid\tabc\n" +
    "other.example.com\tFALSE\t/\tFALSE\t0\tother\txyz\n"
  let files : Map[String, String] = Map([])
  files.set("cookies.txt", netscape)
  let c = @curl.import_curl_with_cookie_files(
    "curl -b cookies.txt https://api.example.com/x", files,
  )
  let req = c.request_items()[0].request.unwrap()
  let cookie = find_cookie_header(req)
  assert_true(cookie is Some(_))
  match cookie {
    Some(h) => {
      assert_eq(h.value, "sid=abc")
      assert_false(h.disabled)
    }
    None => ()
  }
  // https 下 Secure 的 sid 可发；http 下不发
  let http_c = @curl.import_curl_with_cookie_files(
    "curl -b cookies.txt http://api.example.com/x", files,
  )
  let http_req = http_c.request_items()[0].request.unwrap()
  assert_true(find_cookie_header(http_req) is None)
  // 未预读 cookie 文件时显式报错，而不是把文件名当 Cookie 值
  let failed = try {
    ignore(@curl.import_curl("curl -b cookies.txt https://api.example.com/x"))
    false
  } catch {
    _ => true
  } noraise {
    value => value
  }
  assert_true(failed)
}

///|
test "curl: -b name=value 仍与 -H Cookie 合并（行为不变）" {
  let c = @curl.import_curl(
    "curl -b 'a=1' -b 'b=2' -H 'Cookie: c=3' https://api.example.com/x",
  )
  let req = c.request_items()[0].request.unwrap()
  let cookie = find_cookie_header(req).unwrap()
  assert_eq(cookie.value, "a=1; b=2; c=3")
}
