///|
/// 导入快照与缓存引用的单测：往返、幂等、hash 变了重导、源没了走快照。

///|
fn sample_collection(name : String) -> @collection.Collection {
  let json : Json = {
    "info": { "name": name },
    "item": [
      {
        "id": "item-1",
        "name": name + "-req",
        "request": { "method": "GET", "url": { "raw": "http://x/" + name } },
      },
    ],
  }
  @collection.parse_collection(json) catch {
    InvalidJson(msg) => abort(msg)
    NotCollection(msg) => abort(msg)
  }
}

///|
fn source_request_ids(source : @workspace.SourceRef) -> Array[String] {
  source.bindings.filter_map(fn(b) {
    if b.node_id.has_prefix("req-") {
      Some(b.node_id)
    } else {
      None
    }
  })
}

///|
/// 计数解析器：把「解析了几次」记下来，好断言「没变就不重解析」。
fn counting_parser(
  calls : Array[Int32],
  collections : Map[String, @collection.Collection],
) -> @workspace.ImportParser {
  fn(text) {
    calls[0] = calls[0] + 1
    match collections.get(text) {
      Some(c) => Ok(c)
      None => Err("unknown text")
    }
  }
}

///|
async test "snapshot: 写→读往返，文本可读可 diff" {
  let root = temp_dir("wsnap")
  defer @async.protect_from_cancel(() => cleanup(root))
  let text = "{\"info\":{\"name\":\"c\"},\"item\":[]}"
  let snap = @workspace.ImportSnapshot::new(
    "api/c.json",
    text,
    sample_collection("c"),
    1766000000000L,
  )
  assert_eq(snap.hash.length(), 64)
  @workspace.save_snapshot(root, snap) catch {
    err => fail(@workspace.error_text(err))
  }
  let path = @workspace.import_snapshot_path(root, snap.hash)
  let raw = @fs.read_file(path).text()
  assert_true(raw.contains("\"text\""))
  assert_true(raw.contains("\"collection\""))
  assert_true(raw.contains("\n"))
  let loaded = @workspace.load_snapshot(root, snap.hash) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.source, "api/c.json")
  assert_eq(loaded.hash, snap.hash)
  assert_eq(loaded.text, text)
  assert_eq(loaded.imported_at, 1766000000000L)
  let back = @collection.parse_collection(loaded.collection) catch {
    InvalidJson(msg) => fail(msg)
    NotCollection(msg) => fail(msg)
  }
  assert_eq(back.info_name, "c")
}

///|
async test "import_source: 写快照 + requests + sources 引用；同源同 hash 幂等" {
  let root = temp_dir("wimp")
  defer @async.protect_from_cancel(() => cleanup(root))
  let text = "doc-v1"
  let c = sample_collection("v1")
  let ws = @workspace.import_source(root, "api.json", text, c) catch {
    err => fail(@workspace.error_text(err))
  }
  let hash = @workspace.sha256_hex(@utf8.encode(text))
  assert_eq(ws.sources.length(), 1)
  assert_eq(ws.sources[0].source, "api.json")
  assert_eq(ws.sources[0].hash, hash)
  assert_eq(source_request_ids(ws.sources[0]).length(), 1)
  assert_eq(ws.tree.length(), 1)
  assert_true(@fs.exists(@workspace.import_snapshot_path(root, hash)))
  let ids = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids.length(), 1)
  // 再来一次：什么都不写，节点 id 不变
  let again = @workspace.import_source(root, "api.json", text, c) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(
    again.sources[0].bindings.map(fn(b) { b.node_id }),
    ws.sources[0].bindings.map(fn(b) { b.node_id }),
  )
  assert_eq(
    again.tree.map(fn(n) { n.node_id() }),
    ws.tree.map(fn(n) { n.node_id() }),
  )
  let ids2 = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids2, ids)
}

///|
async test "import_source: 同源换内容 → 重导保留请求 id 并刷新源字段" {
  let root = temp_dir("wrein")
  defer @async.protect_from_cancel(() => cleanup(root))
  let first = @workspace.import_source(
    root,
    "api.json",
    "v1",
    sample_collection("v1"),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  let old_ids = source_request_ids(first.sources[0])
  let old_id = old_ids[0]
  let second = @workspace.import_source(
    root,
    "api.json",
    "v2",
    sample_collection("v2"),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(second.sources.length(), 1)
  assert_eq(second.sources[0].hash, @workspace.sha256_hex(@utf8.encode("v2")))
  assert_eq(source_request_ids(second.sources[0]), old_ids)
  let loaded = @workspace.load_request(root, old_id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.name, "v2-req")
  assert_eq(loaded.source_key, Some("id:item-1"))
  let ids = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids, old_ids)
}

///|
async test "sync_sources: 没变不重解析 / 变了重导 / 没了走快照" {
  let root = temp_dir("wsync")
  defer @async.protect_from_cancel(() => cleanup(root))
  let src = root + "/api.json"
  @fs.write_file(src, "doc-v1")
  let v1 = sample_collection("v1")
  ignore(@workspace.import_source(root, "api.json", "doc-v1", v1)) catch {
    err => fail(@workspace.error_text(err))
  }
  let calls = [0]
  let parser = counting_parser(
    calls,
    Map([("doc-v1", v1), ("doc-v2", sample_collection("v2"))]),
  )
  // 一次：hash 没变 → 跳过解析
  let r1 = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(calls[0], 0)
  assert_eq(r1.cached, ["api.json"])
  assert_true(r1.reimported.is_empty())
  assert_true(r1.warnings().is_empty())
  // 源改了 → 重导
  @fs.write_file(src, "doc-v2")
  let r2 = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(calls[0], 1)
  assert_eq(r2.reimported, ["api.json"])
  let ws = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.sources[0].hash, @workspace.sha256_hex(@utf8.encode("doc-v2")))
  // 源删了 → warning + 快照仍在，工作区照开
  @fs.remove(src, allow_missing=true) catch {
    _ => ()
  }
  let r3 = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(calls[0], 1)
  assert_eq(r3.missing, ["api.json"])
  assert_eq(r3.warnings().length(), 1)
  let snap = @workspace.load_snapshot(root, ws.sources[0].hash) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(snap.text, "doc-v2")
  let collection = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(collection.sources.length(), 1)
}

///|
async test "sync_sources: 源在但解析失败 → 保留旧缓存并报 warning" {
  let root = temp_dir("wsyncbad")
  defer @async.protect_from_cancel(() => cleanup(root))
  let src = root + "/api.json"
  @fs.write_file(src, "doc-v1")
  ignore(
    @workspace.import_source(
      root,
      "api.json",
      "doc-v1",
      sample_collection("v1"),
    ),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  @fs.write_file(src, "broken")
  let parser : @workspace.ImportParser = fn(_text) { Err("nope") }
  let report = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(report.failed.length(), 1)
  assert_eq(report.warnings().length(), 1)
  let ws = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.sources[0].hash, @workspace.sha256_hex(@utf8.encode("doc-v1")))
  let ids = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids.length(), 1)
}

///|
/// 公共样例：postmanlabs/postman-collection
/// `examples/nested-v2-collection.json`（Apache-2.0，develop@42072b6）。
/// 导入后权威树直接保留多级文件夹、顺序和空文件夹 F4；删请求只摘叶子，
/// 空文件夹仍在，源绑定进入 tombstone。
async test "import_source: 公共 Postman 样例的多级目录树" {
  let root = temp_dir("wtree")
  defer @async.protect_from_cancel(() => cleanup(root))
  let text = @fs.read_file("collection/fixtures/nested-v2-collection.json").text()
  let collection = @collection.parse_collection_json(text[:]) catch {
    InvalidJson(msg) => fail(msg)
    NotCollection(msg) => fail(msg)
  }
  let ws = @workspace.import_source(
    root, "postman/nested.json", text, collection,
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.sources.length(), 1)
  let source = ws.sources[0]
  assert_eq(source_request_ids(source).length(), 6)
  assert_eq(ws.tree.length(), 3)
  let f1 = ws.tree[0]
  let f2 = ws.tree[1]
  let r1 = ws.tree[2]
  assert_true(f1.is_folder())
  assert_true(is_valid_dir_id_for_test(f1))
  assert_eq(f1.name, "F1")
  assert_eq(f1.children.length(), 3)
  assert_true(f2.is_folder())
  assert_eq(f2.name, "F2")
  assert_eq(f2.children.length(), 3)
  let f2f3 = f2.children[0]
  assert_true(f2f3.is_folder())
  assert_eq(f2f3.name, "F2.F3")
  assert_eq(f2f3.children.length(), 1)
  let f4 = f2.children[1]
  assert_true(f4.is_folder())
  assert_eq(f4.name, "F4")
  assert_true(f4.children.is_empty())
  let r1_id = match r1.request_id {
    Some(id) => {
      let loaded = @workspace.load_request(root, id) catch {
        err => fail(@workspace.error_text(err))
      }
      assert_eq(loaded.name, "R1")
      assert_eq(loaded.source, Some("postman/nested.json"))
      assert_true(loaded.source_key is Some(_))
      id
    }
    None => fail("top-level request R1 is not a leaf")
  }
  assert_true(source_request_ids(source).contains(r1_id))
  let f1_first = f1.children[0]
  let f1_first_id = match f1_first.request_id {
    Some(id) => id
    None => fail("F1.R1 is not a leaf")
  }
  let loaded_first = @workspace.load_request(root, f1_first_id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded_first.name, "F1.R1")
  // workspace.json 往返后节点 id 与结构不变
  let reloaded = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(
    reloaded.tree.map(fn(n) { n.node_id() }),
    ws.tree.map(fn(n) { n.node_id() }),
  )
  assert_eq(reloaded.tree[1].children.map(fn(n) { n.name }), ["F2.F3", "F4", ""])
  // 删一条请求：只摘对应叶子，空文件夹 F4 仍保留，源键进入 tombstone
  let (pruned, removed_ids) = reloaded.remove_node(f1_first_id)
  assert_eq(removed_ids, [f1_first_id])
  assert_eq(pruned.tree.length(), 3)
  assert_eq(pruned.tree[0].children.length(), 2)
  assert_eq(pruned.tree[1].children[0].name, "F2.F3")
  assert_true(pruned.tree[1].children[1].children.is_empty())
  assert_eq(pruned.sources[0].removed.length(), 1)
  assert_eq(source_request_ids(pruned.sources[0]).length(), 5)
}

///|
fn is_valid_dir_id_for_test(node : @workspace.WorkspaceNode) -> Bool {
  node.is_folder() && node.id.has_prefix("dir-")
}

///|
async test "import_source: 校验失败时不留下孤儿快照与请求文件" {
  let root = temp_dir("wimportorphan")
  defer @async.protect_from_cancel(() => cleanup(root))
  ignore(@workspace.ensure_workspace(root))
  let bad_name = "x".repeat(@workspace.max_name_bytes + 1)
  let json : Json = {
    "info": { "name": "bad" },
    "item": [
      {
        "id": "ok-1",
        "name": "ok",
        "request": { "method": "GET", "url": { "raw": "http://x/ok" } },
      },
      {
        "id": "bad-2",
        "name": bad_name,
        "request": { "method": "GET", "url": { "raw": "http://x/bad" } },
      },
    ],
  }
  let col = @collection.parse_collection(json)
  let outcome = try {
    ignore(@workspace.import_source(root, "bad.json", json.stringify(), col))
    "ok"
  } catch {
    LimitExceeded(_) => "limit"
    other => @workspace.error_text(other)
  }
  assert_eq(outcome, "limit")
  assert_eq(@workspace.list_request_ids(root).length(), 0)
  let imports_dir = @workspace.imports_dir(root)
  let has_imports = try (@fs.kind(imports_dir) is Directory) catch {
    _ => false
  } noraise {
    ok => ok
  }
  if has_imports {
    assert_eq(@fs.readdir(imports_dir).length(), 0)
  }
}

///|
async test "sync_sources: import_source 失败写入 report.failed 且不中断其它源" {
  let root = temp_dir("wsyncimpfail")
  defer @async.protect_from_cancel(() => cleanup(root))
  let src_bad = root + "/bad.json"
  let src_ok = root + "/ok.json"
  @fs.write_file(src_bad, "bad-v1")
  @fs.write_file(src_ok, "ok-v1")
  ignore(
    @workspace.import_source(
      root,
      "bad.json",
      "bad-v1",
      sample_collection("bad-v1"),
    ),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  ignore(
    @workspace.import_source(
      root,
      "ok.json",
      "ok-v1",
      sample_collection("ok-v1"),
    ),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  @fs.write_file(src_bad, "bad-v2")
  @fs.write_file(src_ok, "ok-v2")
  let bad_name = "x".repeat(@workspace.max_name_bytes + 1)
  let bad_col = sample_collection(bad_name)
  let ok_col = sample_collection("ok-v2")
  let parser : @workspace.ImportParser = fn(text) {
    if text == "bad-v2" {
      Ok(bad_col)
    } else if text == "ok-v2" {
      Ok(ok_col)
    } else {
      Err("unexpected: " + text)
    }
  }
  let report = @workspace.sync_sources(root, parser) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(report.failed.length(), 1)
  assert_eq(report.failed[0].0, "bad.json")
  assert_true(report.failed[0].1.contains("limit exceeded"))
  assert_eq(report.reimported, ["ok.json"])
  assert_eq(report.warnings().length(), 1)
  let ws = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.sources[0].hash, @workspace.sha256_hex(@utf8.encode("bad-v1")))
  assert_eq(ws.sources[1].hash, @workspace.sha256_hex(@utf8.encode("ok-v2")))
}
