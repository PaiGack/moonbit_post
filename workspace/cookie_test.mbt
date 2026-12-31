///|
async fn cookie_test_exists(path : String) -> Bool {
  try @fs.exists(path) catch {
    _ => false
  } noraise {
    exists => exists
  }
}

///|
async test "cookie: 工作区 cookies.json 读写往返、缺失/损坏容错与空 jar 删除文件" {
  let root = temp_dir("wcookie")
  defer @async.protect_from_cancel(() => cleanup(root))
  let (empty, empty_warnings) = @workspace.load_cookie_jar(root)
  assert_eq(empty.length(), 0)
  assert_eq(empty_warnings.length(), 0)
  let jar = @cookie.CookieJar::new()
  assert_true(
    jar.store(
      @cookie.Cookie::new(
        "sid",
        "abc",
        "example.com",
        "/",
        expires_at=Some(9999999999999L),
        secure=true,
        http_only=true,
        same_site=Some("Lax"),
        host_only=true,
        created_at=1000L,
      ),
      1000L,
    ),
  )
  @workspace.save_cookie_jar(root, jar) catch {
    err => fail(@workspace.error_text(err))
  }
  let path = @workspace.cookies_path(root)
  assert_true(cookie_test_exists(path))
  let (loaded, warnings) = @workspace.load_cookie_jar(root)
  assert_eq(warnings.length(), 0)
  assert_eq(loaded.length(), 1)
  let cookie = loaded.cookies()[0]
  assert_eq(cookie.name, "sid")
  assert_eq(cookie.value, "abc")
  assert_eq(cookie.same_site, Some("Lax"))
  // 损坏文件：空 jar + warning，不抛异常、不影响启动
  @fs.write_file(path, "{ not json") catch {
    _ => ()
  }
  let (broken, broken_warnings) = @workspace.load_cookie_jar(root)
  assert_eq(broken.length(), 0)
  assert_true(broken_warnings.length() > 0)
  // 空 jar 保存会删除文件
  @workspace.save_cookie_jar(root, @cookie.CookieJar::new()) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_false(cookie_test_exists(path))
  // 删除前先备份：损坏内容不会被静默抹掉
  let backup = @workspace.backups_dir(root) + "/cookies.json.1"
  assert_true(cookie_test_exists(backup))
  let backed = @fs.read_file(backup).text() catch { _ => "" }
  assert_true(backed.contains("not json"))
  // 嵌套深度 > 128：空 jar + warning
  let deep = "{\"cookies\":" + "[".repeat(150) + "]".repeat(150) + "}"
  @fs.write_file(path, deep) catch {
    _ => ()
  }
  let (deep_jar, deep_warnings) = @workspace.load_cookie_jar(root)
  assert_eq(deep_jar.length(), 0)
  assert_true(
    deep_warnings.any(fn(w) { w.contains("nesting depth") }),
  )
}
