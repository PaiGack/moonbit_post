///|
/// 工作区基础层单测：所有 IO 都落在临时目录（`@fs.tmpdir`），不碰任何全局路径。

///|
async fn temp_dir(prefix : String) -> String {
  @fs.tmpdir(prefix~)
}

///|
async fn cleanup(root : String) -> Unit {
  @fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
async fn touch_dir(path : String) -> Unit {
  @fs.mkdir(path, recursive=true, allow_exist=true) catch {
    err => fail("mkdir " + path + ": " + err.to_string())
  }
}

///|
/// 在工作区根的 `.mpost/` 上打占位目录（模拟已经存在的工作区）。
async fn plant_mpost(root : String) -> Unit {
  touch_dir(@workspace.mpost_dir(root))
}

///|
async fn kind_text(path : String) -> String {
  try @fs.kind(path) catch {
    _ => "missing"
  } noraise {
    kind =>
      match kind {
        Regular => "Regular"
        Directory => "Directory"
        SymLink => "SymLink"
        _ => "Other"
      }
  }
}

///|
async test "find_root: 子目录命中上层 .mpost/" {
  let root = temp_dir("wfind")
  defer @async.protect_from_cancel(() => cleanup(root))
  plant_mpost(root)
  let nested = root + "/a/b/c"
  touch_dir(nested)
  assert_eq(@workspace.find_root(nested), Some(root))
  assert_eq(@workspace.find_root(root), Some(root))
}

///|
async test "find_root: 最近的 .mpost/ 优先" {
  let root = temp_dir("wnear")
  defer @async.protect_from_cancel(() => cleanup(root))
  plant_mpost(root)
  let inner = @path.Path::join(Path(root), Path("sub")).to_string()
  plant_mpost(inner)
  let deep = inner + "/x"
  touch_dir(deep)
  assert_eq(@workspace.find_root(deep), Some(inner))
}

///|
async test "find_root: 一路到根都没有返回 None" {
  let root = temp_dir("wnone")
  defer @async.protect_from_cancel(() => cleanup(root))
  let nested = root + "/a/b"
  touch_dir(nested)
  assert_eq(@workspace.find_root(nested), None)
}

///|
async test "ensure_workspace: 空目录新建出 .mpost/ 与三套子目录" {
  let root = temp_dir("wnew")
  defer @async.protect_from_cancel(() => cleanup(root))
  assert_eq(@workspace.find_root(root), None)
  let ws = @workspace.ensure_workspace(root, name="demo") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.name, "demo")
  assert_true(ws.variables.is_empty())
  assert_true(ws.sources.is_empty())
  assert_true(@fs.exists(@workspace.workspace_json_path(root)))
  assert_eq(kind_text(@workspace.requests_dir(root)), "Directory")
  assert_eq(kind_text(@workspace.imports_dir(root)), "Directory")
  assert_eq(kind_text(@workspace.env_dir(root)), "Directory")
}

///|
async test "ensure_workspace: 已有工作区直接读回来（幂等）" {
  let root = temp_dir("widem")
  defer @async.protect_from_cancel(() => cleanup(root))
  let ws = @workspace.Workspace::new("keep").with_variables([
    @collection.Variable::new("baseUrl", "http://x"),
  ])
  @workspace.save_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  let again = @workspace.ensure_workspace(root, name="ignored") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(again.name, "keep")
  assert_eq(again.variables.length(), 1)
  assert_eq(again.variables[0].key, "baseUrl")
}

///|
async test "workspace.json: 未知字段与 sources 往返" {
  let root = temp_dir("wjson")
  defer @async.protect_from_cancel(() => cleanup(root))
  let ws = @workspace.Workspace::new("json")
    .with_field("recent", Json::array([Json::string("req-1")]))
    .with_tree([
      @workspace.WorkspaceNode::request("req-1"),
      @workspace.WorkspaceNode::request("req-2"),
    ])
    .with_sources([
      @workspace.SourceRef::new(
        "api/petstore.yaml",
        "deadbeef",
        1766000000000L,
        [
          @workspace.SourceBinding::new("id:a", "req-1"),
          @workspace.SourceBinding::new("id:b", "req-2"),
        ],
      ),
    ])
  @workspace.save_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.name, "json")
  assert_eq(loaded.sources.length(), 1)
  assert_eq(loaded.sources[0].source, "api/petstore.yaml")
  assert_eq(loaded.sources[0].hash, "deadbeef")
  assert_eq(loaded.sources[0].imported_at, 1766000000000L)
  assert_eq(loaded.sources[0].bindings.map(fn(b) { b.node_id }), [
    "req-1", "req-2",
  ])
  assert_eq(loaded.tree.map(fn(n) { n.node_id() }), ["req-1", "req-2"])
  match loaded.extra.get("recent") {
    Some(Array(items)) => assert_eq(items.length(), 1)
    _ => fail("unknown field `recent` was dropped")
  }
}

///|
async test "workspace.json: 坏 json 报 InvalidJson 不 panic" {
  let root = temp_dir("wbad")
  defer @async.protect_from_cancel(() => cleanup(root))
  touch_dir(@workspace.mpost_dir(root))
  @fs.write_file(@workspace.workspace_json_path(root), "{not json")
  let got = try {
    ignore(@workspace.load_workspace(root))
    "no error"
  } catch {
    InvalidJson(..) => "InvalidJson"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "InvalidJson")
}

///|
async test "workspace.json: 嵌套超过 128 层报 InvalidJson" {
  let root = temp_dir("wdeep")
  defer @async.protect_from_cancel(() => cleanup(root))
  touch_dir(@workspace.mpost_dir(root))
  let nested = "[".repeat(200) + "0" + "]".repeat(200)
  @fs.write_file(
    @workspace.workspace_json_path(root),
    "{\"name\":\"deep\",\"tree\":[],\"extra\":" + nested + "}",
  )
  let got = try {
    ignore(@workspace.load_workspace(root))
    "no error"
  } catch {
    InvalidJson(path~, message~) =>
      if message.contains("nesting depth") {
        "deep"
      } else {
        path + ": " + message
      }
    err => @workspace.error_text(err)
  }
  assert_eq(got, "deep")
}

///|
async test "workspace.json: 缺文件报 ReadFailed" {
  let root = temp_dir("wmiss")
  defer @async.protect_from_cancel(() => cleanup(root))
  let got = try {
    ignore(@workspace.load_workspace(root))
    "no error"
  } catch {
    ReadFailed(..) => "ReadFailed"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "ReadFailed")
}

///|
async test "workspace.json: 缺 tree 报 InvalidJson" {
  let root = temp_dir("wnotree")
  defer @async.protect_from_cancel(() => cleanup(root))
  touch_dir(@workspace.mpost_dir(root))
  let json : Json = { "name": "no tree" }
  @fs.write_file(@workspace.workspace_json_path(root), json.stringify())
  let got = try {
    ignore(@workspace.load_workspace(root))
    "no error"
  } catch {
    InvalidJson(..) => "InvalidJson"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "InvalidJson")
}

///|
async test "find_root: 相对路径也能命中上层 .mpost/" {
  let rel_root = "_build/workspace_rel_find"
  defer @async.protect_from_cancel(() => cleanup(rel_root))
  touch_dir(rel_root + "/a/b")
  plant_mpost(rel_root)
  let rel_root_norm = @path.Path::normalize(Path(rel_root)).to_string()
  let hit = @workspace.find_root(rel_root + "/a/b")
  match hit {
    Some(root) => {
      assert_true(root.has_suffix(rel_root_norm))
      assert_true(@path.Path(root).is_absolute())
    }
    None => fail("relative path did not resolve to the real parent")
  }
}

///|
test "settings: 小数或超大数值按缺省处理，不静默截断成整数" {
  let json : Json = {
    "timeout_ms": Json::number(1.5),
    "connect_timeout_ms": Json::number(1.0e20),
    "max_body_bytes": Json::number(2048.0),
  }
  let s = @workspace.WorkspaceSettings::from_json(json)
  assert_eq(s.timeout_ms, None)
  assert_eq(s.connect_timeout_ms, None)
  assert_eq(s.max_body_bytes, Some(2048))
}

///|
test "settings: verify_tls 与 follow_redirects 只认布尔值并往返保留未知字段" {
  let json : Json = {
    "timeout_ms": Json::string("30000"),
    "verify_tls": Json::boolean(false),
    "follow_redirects": Json::boolean(true),
    "note": Json::string("keep me"),
  }
  let settings = @workspace.WorkspaceSettings::from_json(json)
  assert_eq(settings.timeout_ms, None)
  assert_eq(settings.verify_tls, Some(false))
  assert_eq(settings.follow_redirects, Some(true))
  guard settings.to_json() is Object(m) else {
    fail("settings did not serialize to an object")
  }
  assert_eq(m.get("verify_tls"), Some(Json::boolean(false)))
  assert_eq(m.get("follow_redirects"), Some(Json::boolean(true)))
  assert_eq(m.get("note"), Some(Json::string("keep me")))
  let again = @workspace.WorkspaceSettings::from_json(settings.to_json())
  assert_eq(again.to_json().stringify(), settings.to_json().stringify())
  // 非布尔值按缺省处理，不静默当成 false
  let bad = @workspace.WorkspaceSettings::from_json({
    "verify_tls": Json::string("false"),
    "follow_redirects": Json::number(0),
  })
  assert_eq(bad.verify_tls, None)
  assert_eq(bad.follow_redirects, None)
  // builder 写入显式值
  let built = @workspace.WorkspaceSettings::empty()
    .with_verify_tls(false)
    .with_follow_redirects(false)
  guard built.to_json() is Object(bm) else {
    fail("builder settings did not serialize")
  }
  assert_eq(bm.get("verify_tls"), Some(Json::boolean(false)))
  assert_eq(bm.get("follow_redirects"), Some(Json::boolean(false)))
}

///|
async test "save_workspace: 加载后 workspace.json 被删除或替换成非常规文件时报 Conflict" {
  let root = temp_dir("wconflict")
  defer @async.protect_from_cancel(() => cleanup(root))
  let ws = @workspace.ensure_workspace(root, name="orig") catch {
    err => fail(@workspace.error_text(err))
  }
  let path = @workspace.workspace_json_path(root)
  // 1) 加载后被外部删除 → Conflict，不静默跳过冲突检测
  @fs.remove(path) catch {
    err => fail(err.to_string())
  }
  let removed_err = try {
    @workspace.save_workspace(root, ws)
    "none"
  } catch {
    Conflict(message~, ..) => "Conflict:" + message
    err => @workspace.error_text(err)
  }
  assert_true(removed_err.has_prefix("Conflict:"))
  // 2) 加载后被替换成目录（非常规文件）→ Conflict
  touch_dir(path)
  let dir_err = try {
    @workspace.save_workspace(root, ws)
    "none"
  } catch {
    Conflict(message~, ..) => "Conflict:" + message
    err => @workspace.error_text(err)
  }
  assert_true(dir_err.has_prefix("Conflict:"))
}
