///|
/// 从 fixture 建请求树：文件夹行 + 请求行，层级 indent 从 1 起。
async test "list view flattens collection items into rows" {
  let view = ListView::from_collection(test_collection())
  assert_eq(view.visible.length(), 5)
  assert_eq(view.visible.map(fn(r) { r.name }), [
    "auth", "login", "users", "list users", "health",
  ])
  assert_eq(view.visible.map(fn(r) { r.depth }), [1, 2, 1, 2, 1])
  assert_true(view.visible[0].is_folder)
  assert_false(view.visible[1].is_folder)
  assert_eq(view.visible[1].http_method, "POST")
  assert_eq(view.visible[4].http_method, "GET")
}

///|
/// 路径是父/子拼接，请求行的 path 能在 `index_of_path` 里反查。
async test "list view builds hierarchical paths" {
  let view = ListView::from_collection(test_collection())
  assert_eq(view.visible[0].path, "auth")
  assert_eq(view.visible[1].path, "auth/login")
  assert_eq(view.visible[2].path, "users")
  assert_eq(view.visible[3].path, "users/list users")
  assert_eq(view.index_of_path("users/list users"), Some(3))
  assert_eq(view.index_of_path("nope"), None)
}

///|
/// 走行：上下夹取、到顶到底、翻页。
async test "list view cursor navigation" {
  let view = ListView::from_collection(test_collection())
  view.move_down()
  assert_eq(view.cursor, 1)
  view.move_up()
  assert_eq(view.cursor, 0)
  view.move_up()
  assert_eq(view.cursor, 0)
  view.move_to_end()
  assert_eq(view.cursor, 4)
  view.move_down()
  assert_eq(view.cursor, 4)
  view.move_to_home()
  assert_eq(view.cursor, 0)
  view.page_height = 2
  view.page_down(2)
  assert_eq(view.cursor, 2)
  view.page_up(2)
  assert_eq(view.cursor, 0)
}

///|
/// 折叠文件夹：子行隐藏，光标落在原地；再展开就回来。
async test "list view folds and unfolds folders" {
  let view = ListView::from_collection(test_collection())
  view.move_to(0)
  view.toggle()
  assert_true(view.collapsed.contains("auth"))
  assert_eq(view.visible.length(), 4)
  assert_false(view.visible.map(fn(r) { r.name }).contains("login"))
  view.toggle()
  assert_eq(view.visible.length(), 5)
  assert_true(view.visible.map(fn(r) { r.name }).contains("login"))
}

///|
/// 在请求行上按折叠键不动。
async test "list view ignores fold on a request row" {
  let view = ListView::from_collection(test_collection())
  view.move_to(1)
  view.toggle()
  assert_false(view.collapsed.contains("auth/login"))
  assert_eq(view.visible.length(), 5)
}

///|
/// `←` 收起文件夹、再按跳到父文件夹；`→` 展开、再按下移。
async test "list view collapse and expand follow the tree" {
  let view = ListView::from_collection(test_collection())
  view.move_to(2)
  view.collapse()
  assert_true(view.collapsed.contains("users"))
  assert_eq(view.visible.length(), 4)
  // 已收起的文件夹上再按 ← 跳到父（顶层不动）
  view.collapse()
  assert_eq(view.cursor, 2)
  view.expand()
  assert_false(view.collapsed.contains("users"))
  assert_eq(view.visible.length(), 5)
}

///|
/// 全折叠 / 全展开幂等：按一次全折，再按一次全展。
async test "list view toggles collapse all" {
  let view = ListView::from_collection(test_collection())
  view.toggle_collapse_all()
  assert_true(view.collapsed.contains("auth"))
  assert_true(view.collapsed.contains("users"))
  assert_eq(view.visible.length(), 3)
  view.toggle_collapse_all()
  assert_true(view.collapsed.is_empty())
  assert_eq(view.visible.length(), 5)
}

///|
/// 折叠后光标所在子行消失：光标退到合法位置，不越界。
async test "list view keeps cursor in range after folding" {
  let view = ListView::from_collection(test_collection())
  view.move_to(1)
  view.collapsed.set("auth", ())
  view.refresh()
  assert_true(view.cursor >= 0)
  assert_true(view.cursor < view.visible.length())
}

///|
/// 同名 item 自动加 `#2` 后缀，路径不撞。
async test "list view dedups duplicate names" {
  let text = "{\"info\":{\"name\":\"d\"},\"item\":[{\"name\":\"x\",\"request\":{\"method\":\"GET\",\"url\":{\"raw\":\"http://a/x\"}}},{\"name\":\"x\",\"request\":{\"method\":\"GET\",\"url\":{\"raw\":\"http://a/y\"}}}]}"
  let json = @json.parse(text) catch { _ => abort("bad json") }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad collection")
  }
  let view = ListView::from_collection(collection)
  assert_eq(view.visible.length(), 2)
  assert_eq(view.visible[0].path, "x")
  assert_eq(view.visible[1].path, "x#2")
}

///|
/// 坐标反查：面板内容区相对行 → 可见行下标；空白处给 None。
async test "list view maps screen rows to indices" {
  let view = ListView::from_collection(test_collection())
  view.page_height = 3
  assert_eq(view.index_at_screen_row(0), Some(0))
  assert_eq(view.index_at_screen_row(2), Some(2))
  assert_eq(view.index_at_screen_row(3), None)
  assert_eq(view.index_at_screen_row(-1), None)
  // 滚动后 base 是 offset
  view.move_to(4)
  view.clamp_offset()
  assert_eq(view.offset, 2)
  assert_eq(view.index_at_screen_row(0), Some(2))
}

///|
/// 点击落点：选中 + 切焦点；点在空白不选。
async test "list view select and fold at screen row" {
  let view = ListView::from_collection(test_collection())
  view.page_height = 5
  assert_true(view.select_at_screen_row(1))
  assert_eq(view.cursor, 1)
  assert_true(view.toggle_fold_at_screen_row(0))
  assert_true(view.collapsed.contains("auth"))
  assert_false(view.select_at_screen_row(99))
}
