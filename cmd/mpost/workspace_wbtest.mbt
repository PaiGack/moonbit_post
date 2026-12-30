///|
/// 公共样例：postmanlabs/newman
/// `test/integration/multi-level-folders-v2.postman_collection.json`
/// （Apache-2.0，develop@8fbb2eb）。
/// 导入后重建给 TUI 的 Collection 必须保留原目录树（含空文件夹 F4），
/// 多个公共样例文件都走同一套层级断言。
async test "workspace: 公共 Postman 样例保留多级目录与空文件夹" {
  let root = @async_fs.tmpdir(prefix="mposttree")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let fixtures : Array[String] = [
    "nested-v2-collection.json", "multi-level-folders-v2.postman_collection.json",
  ]
  for name in fixtures {
    let text = @async_fs.read_file("collection/fixtures/" + name).text()
    let collection = @collection.parse_collection_json(text[:]) catch {
      InvalidJson(msg) => fail(msg)
      NotCollection(msg) => fail(msg)
    }
    ignore(@workspace.import_source(root, "postman/" + name, text, collection)) catch {
      err => fail(@workspace.error_text(err))
    }
  }
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let tree = collection_of_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(tree.items.length(), 2)
  assert_eq(tree.items.map(fn(i) { i.name }), fixtures)
  for source_folder in tree.items {
    assert_true(source_folder.is_folder())
    assert_eq(source_folder.items.map(fn(i) { i.name }), ["F1", "F2", "R1"])
    let f1 = source_folder.items[0]
    assert_true(f1.is_folder())
    assert_eq(f1.items.map(fn(i) { i.name }), ["F1.R1", "F1.R2", "F1.R3"])
    let f2 = source_folder.items[1]
    assert_true(f2.is_folder())
    assert_eq(f2.items.map(fn(i) { i.name }), ["F2.F3", "F4", "F2.R1"])
    let f2f3 = f2.items[0]
    assert_true(f2f3.is_folder())
    assert_eq(f2f3.items.map(fn(i) { i.name }), ["F2.F3.R1"])
    let f4 = f2.items[1]
    assert_true(f4.is_folder())
    assert_true(f4.items.is_empty())
    let f2r1 = f2.items[2]
    assert_false(f2r1.is_folder())
    let r1 = source_folder.items[2]
    assert_false(r1.is_folder())
    // 叶子挂回的 id 能找回最新的 workspace 请求
    match f2f3.items[0].id {
      Some(id) => {
        let native = @workspace.load_request(root, id) catch {
          err => fail(@workspace.error_text(err))
        }
        assert_eq(native.name, "F2.F3.R1")
        assert_eq(native.source, Some("postman/" + source_folder.name))
      }
      None => fail("imported leaf lost its workspace request id")
    }
  }
  // 侧栏拍平后层级与顺序（F2.F3 下一层，空文件夹 F4 仍然出现）
  let view = @tui.ListView::from_collection(tree)
  assert_eq(view.visible.map(fn(r) { r.name }), [
    fixtures[0],
    "F1",
    "F1.R1",
    "F1.R2",
    "F1.R3",
    "F2",
    "F2.F3",
    "F2.F3.R1",
    "F4",
    "F2.R1",
    "R1",
    fixtures[1],
    "F1",
    "F1.R1",
    "F1.R2",
    "F1.R3",
    "F2",
    "F2.F3",
    "F2.F3.R1",
    "F4",
    "F2.R1",
    "R1",
  ])
  assert_eq(view.visible.map(fn(r) { r.depth }), [
    1, 2, 3, 3, 3, 2, 3, 4, 3, 3, 2, 1, 2, 3, 3, 3, 2, 3, 4, 3, 3, 2,
  ])
  assert_eq(view.visible.map(fn(r) { r.is_folder }), [
    true, true, false, false, false, true, true, false, true, false, false, true,
    true, false, false, false, true, true, false, true, false, false,
  ])
  // 折叠深层文件夹只影响它自己的后代
  view.move_to(5)
  view.toggle()
  assert_eq(view.visible.length(), 18)
  // 第一个源的 F2 收起后，紧跟它的变成顶层 R1；第二个源的同名行还在
  assert_eq(view.visible[5].name, "F2")
  assert_true(view.collapsed.contains(view.visible[5].path))
  assert_eq(view.visible[6].name, "R1")
  assert_eq(view.visible[7].name, fixtures[1])
  assert_eq(view.visible.filter(fn(r) { r.name == "F2.F3.R1" }).length(), 1)
  assert_eq(view.visible.filter(fn(r) { r.name == "F2.R1" }).length(), 1)
}

///|
/// 删除导入的一条请求后，树里对应叶子消失，同层其它节点和空文件夹保留。
async test "workspace: 删除导入请求后保留周围目录结构" {
  let root = @async_fs.tmpdir(prefix="mposttreedel")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let text = @async_fs.read_file(
    "collection/fixtures/multi-level-folders-v2.postman_collection.json",
  ).text()
  let collection = @collection.parse_collection_json(text[:]) catch {
    InvalidJson(msg) => fail(msg)
    NotCollection(msg) => fail(msg)
  }
  let ws = @workspace.import_source(root, "nested.json", text, collection) catch {
    err => fail(@workspace.error_text(err))
  }
  let view = @tui.ListView::from_collection(
    collection_of_workspace(root, ws) catch {
      err => fail(@workspace.error_text(err))
    },
  )
  let leaf_id = match view.visible[2].item_id {
    Some(id) => id
    None => fail("F1.R1 row has no request id")
  }
  @workspace.remove_request(root, leaf_id) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws2 = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let after = collection_of_workspace(root, ws2.without_request_id(leaf_id)) catch {
    err => fail(@workspace.error_text(err))
  }
  let source_folder = after.items[0]
  assert_eq(source_folder.items.map(fn(i) { i.name }), ["F1", "F2", "R1"])
  let f1 = source_folder.items[0]
  assert_eq(f1.items.map(fn(i) { i.name }), ["F1.R2", "F1.R3"])
  let f2 = source_folder.items[1]
  assert_eq(f2.items.map(fn(i) { i.name }), ["F2.F3", "F4", "F2.R1"])
  assert_true(f2.items[1].items.is_empty())
}

///|
/// TUI 新建请求可以带 `folder` 路径：backend 保存后重建的侧栏是嵌套文件夹，
/// 请求文件持久化 folder，ListView 行带 is_native/folder 供下一次新建继承目录。
async test "workspace: save_draft 新请求按 folder 路径落盘并还原树" {
  let root = @async_fs.tmpdir(prefix="mpostnewtree")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let _ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let editor = @tui.EditorState::blank(name_prefix="auth/admin")
  editor.name.set_text("auth/admin/login")
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/login")
  let draft = editor.to_request_draft()
  assert_eq(draft.folder, ["auth", "admin"])
  assert_eq(draft.name, "login")
  let outcome = save_draft(root, draft) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_false(outcome.error is Some(_))
  let saved_id = match outcome.focus_id {
    Some(id) => id
    None => fail("save_draft did not return focus_id")
  }
  let saved = @workspace.load_request(root, saved_id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(saved.name, "login")
  assert_eq(saved.folder, ["auth", "admin"])
  assert_eq(saved.source, None)
  let collection = match outcome.collection {
    Some(collection) => collection
    None => fail("save_draft did not return collection")
  }
  assert_eq(collection.items.map(fn(i) { i.name }), ["auth"])
  let auth = collection.items[0]
  assert_true(auth.extra.contains(@collection.native_item_marker))
  assert_eq(auth.items.map(fn(i) { i.name }), ["admin"])
  let admin = auth.items[0]
  assert_eq(admin.items.map(fn(i) { i.name }), ["login"])
  let view = @tui.ListView::from_collection(collection)
  assert_eq(view.visible.map(fn(r) { r.name }), ["auth", "admin", "login"])
  assert_eq(view.visible.map(fn(r) { r.depth }), [1, 2, 3])
  assert_eq(view.visible.map(fn(r) { r.is_native }), [true, true, true])
  assert_eq(view.visible[1].folder, ["auth", "admin"])
  assert_eq(view.visible[2].folder, ["auth", "admin"])
  assert_eq(view.visible[2].item_id, Some(saved_id))
  // 再建一条同目录请求：复用现有目录而不是重复建 auth/admin
  let editor2 = @tui.EditorState::blank(name_prefix="auth/admin")
  editor2.name.set_text("auth/admin/second")
  editor2.url.move_end()
  editor2.url.insert_text("127.0.0.1:1/second")
  let outcome2 = save_draft(root, editor2.to_request_draft()) catch {
    err => fail(@workspace.error_text(err))
  }
  let collection2 = match outcome2.collection {
    Some(collection) => collection
    None => fail("save_draft did not return collection")
  }
  assert_eq(collection2.items.map(fn(i) { i.name }), ["auth"])
  let admin2 = collection2.items[0].items[0]
  assert_eq(admin2.name, "admin")
  assert_eq(admin2.items.length(), 2)
  let names = admin2.items.map(fn(i) { i.name })
  assert_true(names.contains("login"))
  assert_true(names.contains("second"))
}
