///|
test "cookie manager: 新增校验/保存/编辑/删除/清空" {
  let jar = @cookie.CookieJar::new()
  let manager = @tui.CookieManagerState::new(jar.cookies())
  manager.begin_new()
  match manager.mode {
    Edit(editor) => {
      editor.fields[0].set_text("sid")
      editor.fields[1].set_text("abc")
      editor.fields[2].set_text("example.com")
      editor.fields[3].set_text("/")
    }
    _ => fail("expected edit mode")
  }
  manager.save_edit(jar, 1000L)
  assert_eq(jar.length(), 1)
  assert_true(manager.mode is Browse)
  assert_eq(jar.cookies()[0].name, "sid")
  assert_true(jar.cookies()[0].host_only)
  // 校验失败留在编辑态且不写 jar
  manager.begin_edit()
  match manager.mode {
    Edit(editor) => {
      editor.fields[0].set_text("bad name")
      manager.mode = Edit(editor)
    }
    _ => fail("expected edit mode")
  }
  manager.save_edit(jar, 2000L)
  assert_true(manager.mode is Edit(_))
  assert_eq(jar.length(), 1)
  manager.cancel_mode()
  // 编辑改 key 为 domain cookie
  manager.begin_edit()
  match manager.mode {
    Edit(editor) => {
      editor.fields[0].set_text("sid2")
      editor.fields[2].set_text(".example.com")
      editor.fields[5].set_text("true")
      manager.mode = Edit(editor)
    }
    _ => fail("expected edit mode")
  }
  manager.save_edit(jar, 3000L)
  let entries = jar.cookies()
  assert_eq(entries.length(), 1)
  assert_eq(entries[0].name, "sid2")
  assert_eq(entries[0].domain, "example.com")
  assert_false(entries[0].host_only)
  assert_true(entries[0].secure)
  // 删除
  manager.begin_delete()
  manager.confirm_delete(jar)
  assert_eq(jar.length(), 0)
  // 清空
  let jar2 = @cookie.CookieJar::new()
  ignore(
    jar2.store(
      @cookie.Cookie::new("a", "1", "example.com", "/", created_at=1L),
      1L,
    ),
  )
  let manager2 = @tui.CookieManagerState::new(jar2.cookies())
  manager2.begin_clear()
  manager2.confirm_clear(jar2)
  assert_eq(jar2.length(), 0)
}
