///|
/// 导入快照与缓存引用的单测：往返、幂等、hash 变了重导、源没了走快照。

///|
fn sample_collection(name : String) -> @collection.Collection {
  let json : Json = {
    "info": { "name": name },
    "item": [
      {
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
  assert_eq(ws.sources[0].ids.length(), 1)
  assert_true(@fs.exists(@workspace.import_snapshot_path(root, hash)))
  let ids = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids.length(), 1)
  // 再来一次：什么都不写，id 不变
  let again = @workspace.import_source(root, "api.json", text, c) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(again.sources[0].ids, ws.sources[0].ids)
  let ids2 = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids2, ids)
}

///|
async test "import_source: 同源换内容 → 重导，旧请求文件删掉" {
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
  let old_ids = first.sources[0].ids
  let stale_path = @workspace.request_path(root, old_ids[0]) catch {
    err => fail(@workspace.error_text(err))
  }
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
  assert_false(second.sources[0].ids == old_ids)
  assert_false(@fs.exists(stale_path))
  let ids = @workspace.list_request_ids(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ids.length(), 1)
  assert_eq(ids[0], second.sources[0].ids[0])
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
