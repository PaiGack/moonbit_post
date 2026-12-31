///|
/// 公共样例：postmanlabs/newman
/// `test/integration/multi-level-folders-v2.postman_collection.json`
/// （Apache-2.0，develop@8fbb2eb）。
/// 导入后重建给 TUI 的 Collection 必须保留原目录树（含空文件夹 F4），
/// 且工作区是唯一的根：不出现导入源文件名这一层根节点。
async test "workspace: 公共 Postman 样例保留多级目录与空文件夹" {
  let root = @async_fs.tmpdir(prefix="mposttree")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let name = "multi-level-folders-v2.postman_collection.json"
  let text = @async_fs.read_file("collection/fixtures/" + name).text()
  let collection = @collection.parse_collection_json(text[:]) catch {
    InvalidJson(msg) => fail(msg)
    NotCollection(msg) => fail(msg)
  }
  ignore(@workspace.import_source(root, "postman/" + name, text, collection)) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let tree = collection_of_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  // 唯一根：顶层直接是导入文档里的 F1 / F2 / R1，没有源文件名节点
  assert_eq(tree.items.map(fn(i) { i.name }), ["F1", "F2", "R1"])
  assert_false(tree.items.any(fn(i) { i.name == name }))
  let f1 = tree.items[0]
  assert_true(f1.is_folder())
  assert_eq(f1.items.map(fn(i) { i.name }), ["F1.R1", "F1.R2", "F1.R3"])
  let f2 = tree.items[1]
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
  let r1 = tree.items[2]
  assert_false(r1.is_folder())
  // 叶子挂回的 id 能找回最新的 workspace 请求，source 仍记着导入源
  match f2f3.items[0].id {
    Some(id) => {
      let native = @workspace.load_request(root, id) catch {
        err => fail(@workspace.error_text(err))
      }
      assert_eq(native.name, "F2.F3.R1")
      assert_eq(native.source, Some("postman/" + name))
    }
    None => fail("imported leaf lost its workspace request id")
  }
  // 侧栏拍平后层级从工作区根起算（F2.F3 下一层，空文件夹 F4 仍然出现）
  let view = @tui.ListView::from_collection(tree)
  assert_eq(view.visible.map(fn(r) { r.name }), [
    "F1", "F1.R1", "F1.R2", "F1.R3", "F2", "F2.F3", "F2.F3.R1", "F4", "F2.R1", "R1",
  ])
  assert_eq(view.visible.map(fn(r) { r.depth }), [1, 2, 2, 2, 1, 2, 3, 2, 2, 1])
  assert_eq(view.visible.map(fn(r) { r.is_folder }), [
    true, false, false, false, true, true, false, true, false, false,
  ])
  // 工作区树里的节点都带工作区标记：新建请求能继承任意目录（含导入目录）
  assert_false(view.visible.any(fn(r) { !r.is_native }))
  // 折叠深层文件夹只影响它自己的后代
  view.move_to(4)
  view.toggle()
  assert_eq(view.visible.length(), 6)
  assert_eq(view.visible[4].name, "F2")
  assert_true(view.collapsed.contains(view.visible[4].stable_key()))
  assert_eq(view.visible[5].name, "R1")
}

///|
/// 多个导入源按顺序追加到工作区树顶层：同名文件夹保持独立节点、各有稳定 id，
/// 不再按名字递归合并。
async test "workspace: 多个导入源保持独立目录节点" {
  let root = @async_fs.tmpdir(prefix="mpostmerge")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let doc1 =
    #|{"info":{"name":"one"},"item":[{"name":"api","item":[{"name":"list","request":{"method":"GET","url":{"raw":"http://x/list"}}},{"name":"shared","request":{"method":"GET","url":{"raw":"http://x/one"}}}]},{"name":"ping","request":{"method":"GET","url":{"raw":"http://x/ping"}}}]}
  let doc2 =
    #|{"info":{"name":"two"},"item":[{"name":"api","item":[{"name":"detail","request":{"method":"GET","url":{"raw":"http://x/detail"}}},{"name":"shared","request":{"method":"GET","url":{"raw":"http://x/two"}}}]},{"name":"admin","item":[{"name":"me","request":{"method":"GET","url":{"raw":"http://x/me"}}}]}]}
  for pair in [("one.json", doc1), ("two.json", doc2)] {
    let (source, text) = pair
    let collection = @collection.parse_collection_json(text[:]) catch {
      InvalidJson(msg) => fail(msg)
      NotCollection(msg) => fail(msg)
    }
    ignore(@workspace.import_source(root, source, text, collection)) catch {
      err => fail(@workspace.error_text(err))
    }
  }
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let tree = collection_of_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(tree.items.map(fn(i) { i.name }), ["api", "ping", "api", "admin"])
  assert_eq(tree.items[0].items.map(fn(i) { i.name }), ["list", "shared"])
  assert_eq(tree.items[2].items.map(fn(i) { i.name }), ["detail", "shared"])
  assert_eq(tree.items[3].items.map(fn(i) { i.name }), ["me"])
  assert_true(tree.items[0].id is Some(_))
  assert_true(tree.items[2].id is Some(_))
  assert_true(tree.items[0].id != tree.items[2].id)
  assert_false(
    tree.items.any(fn(i) { i.name == "one.json" || i.name == "two.json" }),
  )
  let view = @tui.ListView::from_collection(tree)
  assert_eq(view.visible.map(fn(r) { r.path }), [
    "api", "api/list", "api/shared", "ping", "api#2", "api#2/detail", "api#2/shared",
    "admin", "admin/me",
  ])
  // 显示路径只用于展示/过滤；每条请求有自己的请求 id
  let shared_one = tree.items[0].items[1].id
  let shared_two = tree.items[2].items[1].id
  assert_true(shared_one is Some(_))
  assert_true(shared_two is Some(_))
  assert_true(shared_one != shared_two)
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
  let leaf_id = match view.visible[1].item_id {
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
  assert_eq(after.items.map(fn(i) { i.name }), ["F1", "F2", "R1"])
  let f1 = after.items[0]
  assert_eq(f1.items.map(fn(i) { i.name }), ["F1.R2", "F1.R3"])
  let f2 = after.items[1]
  assert_eq(f2.items.map(fn(i) { i.name }), ["F2.F3", "F4", "F2.R1"])
  assert_true(f2.items[1].items.is_empty())
}

///|
/// 工作区文件夹节点有稳定 id；新建请求通过 `parent_id` 挂到当前文件夹节点，
/// 重建侧栏保留节点 id，复制/新建不再依赖名字路径拆分。
async test "workspace: create_folder 与 save_draft 按 parent_id 落盘" {
  let root = @async_fs.tmpdir(prefix="mpostnewtree")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws1 = ws.create_folder(None, "auth") catch {
    err => fail(@workspace.error_text(err))
  }
  let auth_id = ws1.tree[0].node_id()
  let ws2 = ws1.create_folder(Some(auth_id), "admin") catch {
    err => fail(@workspace.error_text(err))
  }
  let admin_id = ws2.tree[0].children[0].node_id()
  @workspace.save_workspace(root, ws2) catch {
    err => fail(@workspace.error_text(err))
  }
  let editor = @tui.EditorState::blank(parent_id=Some(admin_id))
  editor.name.set_text("login")
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/login")
  let draft = editor.to_request_draft()
  assert_eq(draft.parent_id, Some(admin_id))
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
  assert_eq(saved.source, None)
  assert_eq(saved.source_key, None)
  let collection = match outcome.collection {
    Some(collection) => collection
    None => fail("save_draft did not return collection")
  }
  assert_eq(collection.items.map(fn(i) { i.name }), ["auth"])
  let auth = collection.items[0]
  assert_true(auth.extra.contains(@collection.native_item_marker))
  assert_eq(auth.id, Some(auth_id))
  assert_eq(auth.items.map(fn(i) { i.name }), ["admin"])
  let admin = auth.items[0]
  assert_eq(admin.id, Some(admin_id))
  assert_eq(admin.items.map(fn(i) { i.name }), ["login"])
  let view = @tui.ListView::from_collection(collection)
  assert_eq(view.visible.map(fn(r) { r.name }), ["auth", "admin", "login"])
  assert_eq(view.visible.map(fn(r) { r.depth }), [1, 2, 3])
  assert_eq(view.visible.map(fn(r) { r.is_native }), [true, true, true])
  assert_eq(view.visible[0].node_id, Some(auth_id))
  assert_eq(view.visible[2].item_id, Some(saved_id))
  // 再建一条同目录请求：复用现有文件夹节点（不按名字重新建目录）
  let editor2 = @tui.EditorState::blank(parent_id=Some(admin_id))
  editor2.name.set_text("second")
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
  assert_eq(admin2.id, Some(admin_id))
  assert_eq(admin2.items.length(), 2)
  let names = admin2.items.map(fn(i) { i.name })
  assert_true(names.contains("login"))
  assert_true(names.contains("second"))
}
