///|
test "run flags: cookie 选项解析" {
  let flags = parse_run_flags(
    [
      "doc.json", "--cookie-jar", "jar.txt", "--cookie", "a=1", "--cookie", "b.txt",
      "--workspace-cookies",
    ][:],
  ).unwrap()
  assert_eq(flags.path, Some("doc.json"))
  assert_eq(flags.cookie_jar, Some("jar.txt"))
  assert_eq(flags.cookie_args, ["a=1", "b.txt"])
  assert_true(flags.workspace_cookies)
  assert_false(flags.no_cookies)
  let flags2 = parse_run_flags(["--no-cookies"][:]).unwrap()
  assert_true(flags2.no_cookies)
  // 缺参数 / 未知 flag 仍按解析失败处理
  assert_true(parse_run_flags(["--cookie-jar"][:]) is Err(_))
  assert_true(parse_run_flags(["--cookie"][:]) is Err(_))
  assert_true(parse_run_flags(["--bogus"][:]) is Err(_))
}

///|
async test "run cookie jar: JSON 与 Netscape 文件往返 + --cookie 种子" {
  let root = @async_fs.tmpdir(prefix="mpost-cookie-") catch {
    err => fail("tmpdir: " + err.to_string())
  }
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let jar = @cookie.CookieJar::new()
  let now = 1_000_000L
  assert_true(
    jar.store(
      @cookie.Cookie::new(
        "sid",
        "abc",
        "example.com",
        "/",
        expires_at=Some(9_000_000L),
        secure=true,
        http_only=true,
        same_site=Some("Lax"),
        host_only=false,
        created_at=now,
      ),
      now,
    ),
  )
  let json_path = root + "/cookies.json"
  match save_cookie_jar_file(json_path, jar) {
    Ok(_) => ()
    Err(message) => fail(message)
  }
  let (loaded, warnings) = match load_cookie_jar_file(json_path, now) {
    Ok(pair) => pair
    Err(message) => fail(message)
  }
  assert_eq(warnings.length(), 0)
  assert_eq(loaded.length(), 1)
  assert_eq(loaded.cookies()[0].name, "sid")
  let txt_path = root + "/cookies.txt"
  match save_cookie_jar_file(txt_path, jar) {
    Ok(_) => ()
    Err(message) => fail(message)
  }
  let text = @async_fs.read_file(txt_path).text() catch {
    err => fail(err.to_string())
  }
  assert_true(text.contains("#HttpOnly_.example.com"))
  let (loaded_txt, warnings_txt) = match load_cookie_jar_file(txt_path, now) {
    Ok(pair) => pair
    Err(message) => fail(message)
  }
  assert_eq(warnings_txt.length(), 0)
  assert_eq(loaded_txt.length(), 1)
  assert_true(loaded_txt.cookies()[0].secure)
  // --cookie name=value 作为额外请求头，--cookie <file> 合并 Netscape
  let seeded = @cookie.CookieJar::new()
  match apply_cookie_arg(seeded, "seed=1", now) {
    Ok(_) => ()
    Err(message) => fail(message)
  }
  match apply_cookie_arg(seeded, txt_path, now) {
    Ok(_) => ()
    Err(message) => fail(message)
  }
  let header = seeded
    .header_value(@cookie.CookieUrl::new("https", "sub.example.com", "/"), now)
    .unwrap()
  assert_true(header.contains("seed=1"))
  assert_true(header.contains("sid=abc"))
  // 嵌套深度 > 128：返回 warning 而不是无限递归解析
  let deep_path = root + "/deep.json"
  let deep = "{\"cookies\":" + "[".repeat(150) + "]".repeat(150) + "}"
  @async_fs.write_file(deep_path, deep) catch {
    err => fail(err.to_string())
  }
  let (deep_jar, deep_warnings) = match load_cookie_jar_file(deep_path, now) {
    Ok(pair) => pair
    Err(message) => fail(message)
  }
  assert_eq(deep_jar.length(), 0)
  assert_true(deep_warnings.any(fn(w) { w.contains("nesting depth") }))
}
