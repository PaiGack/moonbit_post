///|
/// 目录列举基础：`../` 在最前，子目录带 `/`，文件按过滤条件与名称排序。
async test "list_entries_in lists parent, directories and filtered files" {
  let root = @async_fs.tmpdir(prefix="mpostlist")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.mkdir("\{root}/docs", recursive=true, allow_exist=true)
  @async_fs.write_file("\{root}/a.json", "{}")
  @async_fs.write_file("\{root}/b.txt", "x")
  @async_fs.write_file("\{root}/.hidden.json", "{}")
  @async_fs.write_file("\{root}/noext", "x")
  let entries = list_entries_in(root, fn(name) { name.has_suffix(".json") })
  assert_eq(entries, ["../", "docs/", "a.json"])
  let body_entries = list_entries_in(root, fn(_name) { true })
  // readdir(sort=true) 是 SHORTLEX 序：长度优先，再按码点
  assert_eq(body_entries, ["../", "docs/", "b.txt", "noext", "a.json"])
}

///|
/// 导入候选按 `dir` 相对工作区根列目录，子目录仍按后缀过滤且不追加根来源。
async test "list_import_candidates lists subdirectories and files" {
  let root = @async_fs.tmpdir(prefix="mpostimp")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.mkdir("\{root}/docs/nested", recursive=true, allow_exist=true)
  @async_fs.write_file("\{root}/a.json", "{}")
  @async_fs.write_file("\{root}/b.yaml", "a: 1")
  @async_fs.write_file("\{root}/skip.bin", "x")
  @async_fs.write_file("\{root}/docs/api.yaml", "a: 1")
  @async_fs.write_file("\{root}/docs/readme.md", "hi")
  let at_root = list_import_candidates(root, "") catch {
    err => fail("root listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(at_root.files, ["../", "docs/", "a.json", "b.yaml"])
  assert_eq(at_root.directory, resolve_picker_dir(root, "").to_string())
  let in_docs = list_import_candidates(root, "docs") catch {
    err => fail("docs listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(in_docs.files, ["../", "nested/", "api.yaml"])
  assert_eq(in_docs.directory, resolve_picker_dir(root, "docs").to_string())
  let missing = list_import_candidates(root, "missing") catch {
    err => fail("missing listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(missing.files, ["../"])
}

///|
#cfg(platform="windows")
async test "list_entries_in exposes Windows drive roots" {
  let roots = platform_root_entries()
  assert_true(roots.contains("C:/"))
  let entries = list_entries_in("C:\\", fn(_name) { false })
  assert_true(entries.contains("C:/"))
  assert_eq(resolve_picker_dir("D:\\proj", "C:/").to_string(), "C:\\")
  assert_eq(
    resolve_picker_dir("D:\\proj", "docs").to_string(),
    "D:\\proj\\docs",
  )
}

///|
test "parse_positive_int rejects sign, underscore, zero and overflow" {
  assert_eq(parse_positive_int("1500"), Some(1500))
  assert_eq(parse_positive_int("2147483647"), Some(2147483647))
  assert_eq(parse_positive_int("0"), None)
  assert_eq(parse_positive_int("-10"), None)
  assert_eq(parse_positive_int("+10"), None)
  assert_eq(parse_positive_int("1_000"), None)
  assert_eq(parse_positive_int("2147483648"), None)
  assert_eq(parse_positive_int("abc"), None)
}

///|
async test "read_import_file reads valid files and reports missing files" {
  let root = @async_fs.tmpdir(prefix="mpostimpf")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.write_file("\{root}/ok.json", "{}")
  match read_import_file("\{root}/ok.json") {
    Ok(text) => assert_eq(text, "{}")
    Err(msg) => fail("unexpected err: \{msg}")
  }
  match read_import_file("\{root}/missing.json") {
    Ok(_) => fail("expected missing file error")
    Err(msg) => assert_true(msg.contains("cannot read"))
  }
}

///|
/// 导入文件上限：超过 `max_import_file_bytes`（32MB）在读文件之前就报错，
/// 不读进内存（对齐请求体文件 8MB 的读前查大小）。
async test "read_import_file rejects oversized files before reading" {
  let root = @async_fs.tmpdir(prefix="mpostimpbig")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let path = "\{root}/big.json"
  @async_fs.write_file(path, "x".repeat(32 * 1024 * 1024 + 1))
  match read_import_file(path) {
    Ok(_) => fail("expected oversized import file error")
    Err(msg) => {
      assert_true(msg.contains("import file too large"))
      assert_true(msg.contains("33554432"))
    }
  }
}

///|
async test "save_draft: 编辑保存后所有字段完整保留" {
  let root = @async_fs.tmpdir(prefix="mpostsaved")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let _ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let id = "req-full000000000001"
  let rich : Json = {
    "id": Json::string(id),
    "name": Json::string("old"),
    "assertions": Json::array([Json::string("status == 200")]),
    "source": Json::string("api/spec.json"),
    "x_top": { "k": Json::number(1) },
    "request": {
      "method": Json::string("POST"),
      "description": Json::string("keep desc"),
      "header": Json::array([
        {
          "key": Json::string("X-Keep"),
          "value": Json::string("1"),
          "description": Json::string("h-desc"),
          "x_h": Json::boolean(true),
        },
        {
          "key": Json::string("X-Off"),
          "value": Json::string("2"),
          "disabled": Json::boolean(true),
        },
      ]),
      "url": {
        "raw": Json::string("http://example.test/old?q=1"),
        "host": Json::string("example.test"),
        "path": Json::array([Json::string("old")]),
        "query": Json::array([
          {
            "key": Json::string("q"),
            "value": Json::string("1"),
            "description": Json::string("q-desc"),
            "x_q": Json::number(1),
          },
          {
            "key": Json::string("off"),
            "value": Json::string("x"),
            "disabled": Json::boolean(true),
          },
        ]),
        "x_url": Json::string("u"),
      },
      "body": {
        "mode": Json::string("urlencoded"),
        "urlencoded": Json::array([
          {
            "key": Json::string("a"),
            "value": Json::string("1"),
            "description": Json::string("a-desc"),
            "x_p": Json::number(2),
          },
          {
            "key": Json::string("secret"),
            "value": Json::string("s"),
            "disabled": Json::boolean(true),
          },
        ]),
        "options": { "keep": Json::boolean(true) },
      },
      "auth": {
        "type": Json::string("oauth2"),
        "oauth2": Json::array([
          { "key": Json::string("accessToken"), "value": Json::string("tok") },
        ]),
      },
      "x_req": Json::string("keep"),
    },
  }
  let native = match @workspace.NativeRequest::from_json(rich) {
    Some(native) => native
    None => fail("rich request json did not parse")
  }
  @workspace.save_request(root, native) catch {
    err => fail(@workspace.error_text(err))
  }
  let body_cfg = @tui.BodyConfig::from_collection(
    Some(
      @collection.Body::make("urlencoded", urlencoded=[
        @collection.Param::make("a", "2"),
      ]),
    ),
  )
  let draft : @tui.RequestDraft = {
    id: Some(id),
    parent_id: None,
    name: "renamed",
    http_method: "POST",
    url: "http://example.test/new?q=2",
    query_params: [("q", "2")],
    headers: [("X-Keep", "9")],
    header_items: [{ key: "X-Keep", value: "9", enabled: true, }],
    header_baseline: [],
    disabled_builtins: ["user-agent"],
    body: Some("a=2"),
    body_config: body_cfg,
    auth: @tui.AuthConfig::none(),
    ws_message: "{\"ping\":1}",
    ws_presets: ["{\"ping\":1}", "hello"],
    request_settings: @collection.RequestSettings::empty(),
  }
  let outcome = save_draft(root, draft) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_false(outcome.error is Some(_))
  let saved = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(saved.id, id)
  assert_eq(saved.name, "renamed")
  assert_eq(saved.assertions, ["status == 200"])
  assert_eq(saved.source, Some("api/spec.json"))
  assert_true(saved.extra.get("x_top") is Some(_))
  let req = saved.request
  assert_eq(req.http_method, "POST")
  assert_eq(req.description, Some("keep desc"))
  assert_true(req.extra.get("x_req") is Some(_))
  assert_eq(req.url.raw, "http://example.test/new?q=2")
  assert_eq(req.url.host, "example.test")
  assert_eq(req.url.path, ["old"])
  assert_eq(req.url.extra.get("x_url"), Some(Json::string("u")))
  assert_eq(req.headers.length(), 2)
  assert_eq(req.headers[0].key, "X-Keep")
  assert_eq(req.headers[0].value, "9")
  assert_eq(req.headers[0].description, Some("h-desc"))
  assert_true(req.headers[0].extra.get("x_h") is Some(_))
  assert_eq(req.headers[1].key, "X-Off")
  assert_true(req.headers[1].disabled)
  assert_eq(req.url.query.length(), 2)
  assert_eq(req.url.query[0].key, "q")
  assert_eq(req.url.query[0].value, "2")
  assert_eq(req.url.query[0].description, Some("q-desc"))
  assert_true(req.url.query[0].extra.get("x_q") is Some(_))
  assert_eq(req.url.query[1].key, "off")
  assert_true(req.url.query[1].disabled)
  let body = match req.body {
    Some(body) => body
    None => fail("body missing after save")
  }
  assert_eq(body.mode, "urlencoded")
  assert_true(body.extra.get("options") is Some(_))
  assert_eq(body.urlencoded.length(), 2)
  assert_eq(body.urlencoded[0].key, "a")
  assert_eq(body.urlencoded[0].value, "2")
  assert_eq(body.urlencoded[0].description, Some("a-desc"))
  assert_true(body.urlencoded[0].extra.get("x_p") is Some(_))
  assert_eq(body.urlencoded[1].key, "secret")
  assert_true(body.urlencoded[1].disabled)
  match req.auth {
    Some(auth) => assert_eq(auth.type_, "oauth2")
    None => fail("auth missing after save")
  }
  assert_eq(req.ws_message(), "{\"ping\":1}")
  assert_eq(req.ws_presets(), ["{\"ping\":1}", "hello"])
  assert_eq(req.disabled_builtins(), ["user-agent"])
}

///|
test "resolve_limits: CLI > 环境变量 > workspace settings > 默认值" {
  let cli : LimitsLayer = {
    timeout_ms: Some(11),
    connect_timeout_ms: Some(12),
    max_body_bytes: Some(13),
    verify_tls: Some(false),
    follow_redirects: Some(false),
    extra: Map([]),
  }
  let env : LimitsLayer = {
    timeout_ms: Some(21),
    connect_timeout_ms: Some(22),
    max_body_bytes: Some(23),
    verify_tls: Some(true),
    follow_redirects: Some(true),
    extra: Map([]),
  }
  let ws : LimitsLayer = {
    timeout_ms: Some(31),
    connect_timeout_ms: Some(32),
    max_body_bytes: Some(33),
    verify_tls: Some(false),
    follow_redirects: Some(false),
    extra: Map([]),
  }
  let from_cli = resolve_limits([cli, env, ws])
  assert_eq(from_cli.timeout_ms, 11)
  assert_eq(from_cli.connect_timeout_ms, 12)
  assert_eq(from_cli.max_body_bytes, 13)
  assert_false(from_cli.verify_tls)
  assert_false(from_cli.follow_redirects)
  let from_env = resolve_limits([LimitsLayer::empty(), env, ws])
  assert_eq(from_env.timeout_ms, 21)
  assert_eq(from_env.connect_timeout_ms, 22)
  assert_eq(from_env.max_body_bytes, 23)
  assert_true(from_env.verify_tls)
  assert_true(from_env.follow_redirects)
  let from_ws = resolve_limits([LimitsLayer::empty(), LimitsLayer::empty(), ws])
  assert_eq(from_ws.timeout_ms, 31)
  assert_false(from_ws.verify_tls)
  assert_false(from_ws.follow_redirects)
  let defaults = resolve_limits([])
  assert_eq(defaults.timeout_ms, 30_000)
  assert_eq(defaults.connect_timeout_ms, 10_000)
  assert_eq(defaults.max_body_bytes, 4 * 1024 * 1024)
  assert_true(defaults.verify_tls)
  assert_true(defaults.follow_redirects)
}

///|
test "parse_bool_value accepts common spellings and rejects junk" {
  assert_eq(parse_bool_value("true"), Some(true))
  assert_eq(parse_bool_value(" TRUE "), Some(true))
  assert_eq(parse_bool_value("1"), Some(true))
  assert_eq(parse_bool_value("yes"), Some(true))
  assert_eq(parse_bool_value("on"), Some(true))
  assert_eq(parse_bool_value("false"), Some(false))
  assert_eq(parse_bool_value("0"), Some(false))
  assert_eq(parse_bool_value("no"), Some(false))
  assert_eq(parse_bool_value("off"), Some(false))
  assert_eq(parse_bool_value(""), None)
  assert_eq(parse_bool_value("abc"), None)
  assert_eq(parse_bool_value("2"), None)
}

///|
async test "save_settings writes verify_tls and follow_redirects, keeping unknown fields" {
  let root = @async_fs.tmpdir(prefix="mpostsetsave")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let dir = @workspace.mpost_dir(root)
  @async_fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    err => fail("mkdir failed: \{err.to_string()}")
  }
  let initial : Json = {
    "name": Json::string("settings ws"),
    "variables": Json::array([]),
    "sources": Json::array([]),
    "tree": Json::array([]),
    "settings": Json::object({ "note": Json::string("keep me") }),
  }
  @async_fs.write_file(
    @workspace.workspace_json_path(root),
    initial.stringify(),
  )
  let draft : @tui.SettingsDraft = {
    timeout_ms: 1234,
    connect_timeout_ms: 567,
    max_body_bytes: 4321,
    verify_tls: false,
    follow_redirects: false,
    path_mode: Auto,
  }
  let outcome = save_settings(root, draft) catch {
    err => fail("save_settings failed: \{@workspace.error_text(err)}")
  }
  assert_false(outcome.error is Some(_))
  assert_true(outcome.message.contains("verify_tls=false"))
  assert_true(outcome.message.contains("follow_redirects=false"))
  let loaded = @workspace.load_workspace(root) catch {
    err => fail("load_workspace failed: \{@workspace.error_text(err)}")
  }
  assert_eq(loaded.settings.timeout_ms, Some(1234))
  assert_eq(loaded.settings.connect_timeout_ms, Some(567))
  assert_eq(loaded.settings.max_body_bytes, Some(4321))
  assert_eq(loaded.settings.verify_tls, Some(false))
  assert_eq(loaded.settings.follow_redirects, Some(false))
  guard loaded.settings.to_json() is Object(m) else {
    fail("settings is not an object")
  }
  assert_eq(m.get("note"), Some(Json::string("keep me")))
}

///|
async test "save_draft writes request x-mpost-settings and preserves other fields" {
  let root = @async_fs.tmpdir(prefix="mpostreqset")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let _ws = @workspace.ensure_workspace(root) catch {
    err => fail("ensure_workspace failed: \{@workspace.error_text(err)}")
  }
  let id = "req-reqset000000001"
  let path = @workspace.request_path(root, id) catch {
    err => fail("request_path failed: \{@workspace.error_text(err)}")
  }
  let native_json : Json = {
    "id": Json::string(id),
    "name": Json::string("demo"),
    "x_top": Json::string("keep top"),
    "request": {
      "method": Json::string("POST"),
      "url": { "raw": Json::string("https://example.test/api") },
      "description": Json::string("keep desc"),
      "x_req": Json::string("keep req"),
    },
  }
  @async_fs.write_file(path, native_json.stringify())
  let draft : @tui.RequestDraft = {
    id: Some(id),
    parent_id: None,
    name: "demo",
    http_method: "POST",
    url: "https://example.test/api",
    query_params: [],
    headers: [],
    header_items: [],
    header_baseline: [],
    disabled_builtins: [],
    body: None,
    body_config: @tui.BodyConfig::none(),
    auth: @tui.AuthConfig::none(),
    ws_message: "",
    ws_presets: [],
    request_settings: @collection.RequestSettings::empty()
    .with_timeout(1234)
    .with_verify_tls(false),
  }
  let outcome = save_draft(root, draft) catch {
    err => fail("save_draft failed: \{@workspace.error_text(err)}")
  }
  assert_false(outcome.error is Some(_))
  assert_eq(outcome.focus_id, Some(id))
  let loaded = @workspace.load_request(root, id) catch {
    err => fail("load_request failed: \{@workspace.error_text(err)}")
  }
  assert_eq(loaded.name, "demo")
  assert_true(loaded.extra.get("x_top") is Some(_))
  assert_eq(loaded.request.description, Some("keep desc"))
  assert_true(loaded.request.extra.get("x_req") is Some(_))
  let settings = loaded.request.request_settings()
  assert_eq(settings.timeout_ms, Some(1234))
  assert_eq(settings.verify_tls, Some(false))
  assert_eq(settings.connect_timeout_ms, None)
  assert_eq(settings.max_body_bytes, None)
  assert_eq(settings.follow_redirects, None)
}

///|
/// §8.5 版本号与 `moon.mod` 一致；空工作区判定区分全新自动初始化与已有请求/环境。
async test "app_version matches moon.mod and fresh empty workspace routing detects pristine dir" {
  let raw = @async_fs.read_file("moon.mod").text() catch {
    _ => @async_fs.read_file("/workspace/moon.mod").text()
  }
  assert_true(raw.contains("version = \"\{@tui.app_version}\""))
  let root = @async_fs.tmpdir(prefix="mpostfresh")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail("ensure_workspace failed: \{@workspace.error_text(err)}")
  }
  let col = @collection.Collection::new("", [], [], Json::object(Map([])))
  assert_true(is_fresh_empty_workspace(root, ws, col))
  let populated = @collection.Collection::new(
    "named",
    [
      @collection.Item::new(
        "ping",
        Some(
          @collection.Request::new(
            "GET",
            @collection.Url::make("https://a.test"),
          ),
        ),
      ),
    ],
    [],
    Json::object(Map([])),
  )
  assert_false(is_fresh_empty_workspace(root, ws, populated))
}
