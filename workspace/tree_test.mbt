///|
/// 工作区节点树：严格解码、限额、重导合并、文件夹操作、原子写与恢复。

///|
async fn tree_temp_dir(prefix : String) -> String {
  @fs.tmpdir(prefix~)
}

///|
async fn tree_cleanup(root : String) -> Unit {
  @fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
fn tree_collection_two(
  items : Array[(String, String, String)],
  with_folder : Bool,
) -> @collection.Collection {
  let reqs : Array[Json] = []
  for entry in items {
    reqs.push({
      "id": entry.0,
      "name": entry.1,
      "request": { "method": "GET", "url": { "raw": entry.2 } },
    })
  }
  let items_json : Array[Json] = if with_folder {
    [{ "name": "api", "item": reqs }]
  } else {
    reqs
  }
  let json : Json = { "info": { "name": "doc" }, "item": items_json }
  @collection.parse_collection(json) catch {
    InvalidJson(msg) => abort(msg)
    NotCollection(msg) => abort(msg)
  }
}

///|
async test "tree: roundtrip with folder ids, request nodes and extra" {
  let root = tree_temp_dir("wtreetree")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  let ws = @workspace.Workspace::new("tree")
  let ws = ws.create_folder(None, "dir/with/slash") catch {
    err => fail(@workspace.error_text(err))
  }
  let folder_id = ws.tree[0].node_id()
  let ws = ws.insert_request("req-1", Some(folder_id)) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.tree.length(), 1)
  assert_eq(loaded.tree[0].name, "dir/with/slash")
  assert_eq(loaded.tree[0].node_id(), folder_id)
  assert_eq(loaded.tree[0].children[0].node_id(), "req-1")
}

///|
async test "tree: strict decode rejects missing tree / bad types / duplicate ids" {
  let root = tree_temp_dir("wtreestrict")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  @fs.mkdir(@workspace.mpost_dir(root), recursive=true, allow_exist=true)
  let path = @workspace.workspace_json_path(root)
  let cases : Array[(Json, String)] = [
    ({ "name": "x" }, "InvalidJson"),
    ({ "name": 1, "tree": [] }, "InvalidJson"),
    (
      {
        "tree": [
          { "kind": "request", "request_id": "req-1" },
          { "kind": "request", "request_id": "req-1" },
        ],
      },
      "InvalidJson",
    ),
    (
      {
        "tree": [
          { "kind": "folder", "id": "bad-id", "name": "x", "children": [] },
        ],
      },
      "InvalidId",
    ),
  ]
  for pair in cases {
    let (json, expected) = pair
    @fs.write_file(path, json.stringify())
    let got = try {
      ignore(@workspace.load_workspace(root))
      "ok"
    } catch {
      err => @workspace.error_text(err)
    }
    let got_kind = if got.contains("invalid json") {
      "InvalidJson"
    } else if got.contains("invalid id") {
      "InvalidId"
    } else {
      got
    }
    assert_eq(got_kind, expected)
  }
}

///|
async test "tree: limits reject too deep tree and overlong names" {
  let root = tree_temp_dir("wtreelimit")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let long_name = "x".repeat(@workspace.max_name_bytes + 1)
  let got = try {
    ignore(ws.create_folder(None, long_name))
    "ok"
  } catch {
    LimitExceeded(..) => "limit"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "limit")
  let mut node = @workspace.WorkspaceNode::request("req-deep")
  for i = 0; i < @workspace.max_tree_depth; i = i + 1 {
    node = @workspace.WorkspaceNode::folder("dir-" + i.to_string(), "d", [node])
  }
  let deep = ws.with_tree([node])
  let got2 = try {
    @workspace.save_workspace(root, deep)
    "ok"
  } catch {
    TooDeep(..) => "deep"
    err => @workspace.error_text(err)
  }
  assert_eq(got2, "deep")
}

///|
async test "tree: atomic save keeps backup, detects external conflict, restores" {
  let root = tree_temp_dir("wtreeatomic")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws1 = ws.with_name("first")
  @workspace.save_workspace(root, ws1) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws2 = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws2 = ws2.with_name("second")
  @workspace.save_workspace(root, ws2) catch {
    err => fail(@workspace.error_text(err))
  }
  let backup = @fs.read_file(
    @workspace.mpost_dir(root) + "/backups/workspace.json.1",
  ).text()
  assert_true(backup.contains("first"))
  let stale = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let current = @fs.read_file(@workspace.workspace_json_path(root)).text()
  @fs.write_file(
    @workspace.workspace_json_path(root),
    current.replace(old="\"second\"", new="\"extern\""),
  )
  let got = try {
    @workspace.save_workspace(root, stale.with_name("third"))
    "ok"
  } catch {
    Conflict(..) => "conflict"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "conflict")
  @fs.write_file(@workspace.workspace_json_path(root), "{broken")
  let recovered = @workspace.restore_backup_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_true(recovered.name == "first" || recovered.name == "second")
  // 再次损坏后仍能从最新有效备份恢复（损坏文件不会把有效备份挤掉）
  @fs.write_file(@workspace.workspace_json_path(root), "{broken again")
  let recovered2 = @workspace.restore_backup_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(recovered2.name, recovered.name)
  let reloaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(reloaded.name, recovered.name)
}

///|
async test "tree: reimport preserves ids/positions, localizes vanished, honors tombstones" {
  let root = tree_temp_dir("wtreereimport")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  let c1 = tree_collection_two(
    [("op-1", "list", "http://x/a"), ("op-2", "gone", "http://x/gone")],
    true,
  )
  let ws = @workspace.import_source(root, "doc.json", "text-a", c1) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.tree.length(), 1)
  let api_id = ws.tree[0].node_id()
  assert_eq(ws.tree[0].children.length(), 2)
  let req1 = ws.tree[0].children[0].node_id()
  let req2 = ws.tree[0].children[1].node_id()
  assert_true(
    ws.sources[0].bindings.any(fn(b) { b.node_id == req1 && b.key == "id:op-1" }),
  )
  let ws = ws.create_folder(None, "mine") catch {
    err => fail(@workspace.error_text(err))
  }
  let mine_id = ws.tree[1].node_id()
  let ws = ws.move_node(req1, Some(mine_id)) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  let c2 = tree_collection_two(
    [("op-1", "list-b", "http://x/b"), ("op-3", "added", "http://x/new")],
    true,
  )
  let ws2 = @workspace.import_source(root, "doc.json", "text-b", c2) catch {
    err => fail(@workspace.error_text(err))
  }
  let saved1 = @workspace.load_request(root, req1) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(saved1.name, "list-b")
  assert_eq(saved1.source_key, Some("id:op-1"))
  let mine = ws2.tree[1]
  assert_eq(mine.name, "mine")
  assert_true(mine.children.any(fn(n) { n.node_id() == req1 }))
  let api = ws2.tree[0]
  assert_eq(api.node_id(), api_id)
  assert_eq(api.children.length(), 2)
  assert_true(api.children.any(fn(n) { n.node_id() == req2 }))
  let saved2 = @workspace.load_request(root, req2) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(saved2.source, None)
  assert_eq(saved2.source_key, None)
  let (ws3, removed) = ws2.remove_node(req1)
  assert_eq(removed, [req1])
  assert_true(ws3.sources[0].removed.contains("id:op-1"))
  @workspace.save_workspace(root, ws3) catch {
    err => fail(@workspace.error_text(err))
  }
  let c3 = tree_collection_two(
    [("op-1", "list-c", "http://x/c"), ("op-3", "added", "http://x/new")],
    true,
  )
  let ws4 = @workspace.import_source(root, "doc.json", "text-c", c3) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_false(
    ws4.tree.any(fn(n) {
      n.is_folder() && n.children.any(fn(c) { c.node_id() == req1 })
    }),
  )
  assert_true(ws4.sources[0].removed.contains("id:op-1"))
}

///|
async test "tree: folder rename/move cycle/delete with tombstones" {
  let root = tree_temp_dir("wtreefold")
  defer @async.protect_from_cancel(() => tree_cleanup(root))
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws = ws.create_folder(None, "a/b") catch {
    err => fail(@workspace.error_text(err))
  }
  let parent_id = ws.tree[0].node_id()
  let ws = ws.create_folder(Some(parent_id), "child") catch {
    err => fail(@workspace.error_text(err))
  }
  let child_id = ws.tree[0].children[0].node_id()
  let ws = ws.insert_request("req-x", Some(child_id)) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws = ws.rename_folder(parent_id, "renamed") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.tree[0].name, "renamed")
  let got = try {
    ignore(ws.move_node(parent_id, Some(child_id)))
    "ok"
  } catch {
    InvalidTree(..) => "cycle"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "cycle")
  let (deleted, removed_ids) = ws.remove_node(parent_id)
  assert_eq(removed_ids, ["req-x"])
  assert_true(deleted.tree.is_empty())
}

///|
async test "tree: external source skipped by sync; salvage and reset work" {
  let root = tree_temp_dir("wtreeext")
  let ext = tree_temp_dir("wtreeextsrc")
  defer @async.protect_from_cancel(() => {
    tree_cleanup(root)
    tree_cleanup(ext)
  })
  let ext_file = ext + "/doc.json"
  @fs.write_file(ext_file, "text-a")
  let c = tree_collection_two([("op-1", "list", "http://x/a")], false)
  let ws = @workspace.import_source(root, ext_file, "text-a", c) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.sources.length(), 1)
  assert_true(@workspace.is_external_source(root, ws.sources[0].source))
  @fs.write_file(ext_file, "text-b")
  let calls = [0]
  let parser : @workspace.ImportParser = fn(_text) {
    calls[0] = calls[0] + 1
    Ok(c)
  }
  let report = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(calls[0], 0)
  assert_eq(report.external.length(), 1)
  assert_true(report.reimported.is_empty())
  @fs.write_file(@workspace.workspace_json_path(root), "{broken")
  let salvaged = @workspace.salvage_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(salvaged.tree.length(), 1)
  assert_true(salvaged.tree[0].is_request())
  assert_eq(salvaged.sources.length(), 1)
  assert_eq(salvaged.sources[0].bindings.length(), 1)
  assert_true(salvaged.sources[0].bindings[0].key == "id:op-1")
  @workspace.save_workspace(root, salvaged) catch {
    err => fail(@workspace.error_text(err))
  }
  let reset = @workspace.reset_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_true(reset.tree.is_empty())
  let reloaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_true(reloaded.tree.is_empty())
}
