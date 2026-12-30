///|
/// 环境后端 effect 的白盒测试：ListEnvs / ActivateEnv / SaveEnv / DeleteEnv
/// 以及 SaveVariables 的 baseline 合并语义。

///|
async fn env_test_root(prefix : String) -> String {
  let root = @async_fs.tmpdir(prefix~)
  let _ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  root
}

///|
async fn env_test_cleanup(root : String) -> Unit {
  @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
async fn env_test_write(root : String, name : String, json : Json) -> Unit {
  @async_fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  @async_fs.write_file(
    @workspace.env_file_path(root, name),
    json.stringify(indent=2),
  ) catch {
    err => fail(err.to_string())
  }
}

///|
async fn env_test_set_active(root : String, active : String?) -> Unit {
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_workspace(root, ws.with_active_env(active)) catch {
    err => fail(@workspace.error_text(err))
  }
}

///|
async fn env_test_run(
  root : String,
  effect : @tui.Effect,
) -> @tui.EffectOutcome {
  handle_effect(root, effect) catch {
    err => fail(err.to_string())
  }
}

///|
fn env_test_info(
  outcome : @tui.EffectOutcome,
  op : @tui.EnvOp,
) -> @tui.EnvInfo? raise {
  guard outcome.envs is Some(result) else { fail("expected env outcome") }
  assert_eq(result.op, op)
  result.info
}

///|
async test "env backend: ListEnvs lists enabled pairs and load_error text" {
  let root = env_test_root("mpostenvi")
  defer @async.protect_from_cancel(() => env_test_cleanup(root))
  env_test_set_active(root, Some("dev"))
  env_test_write(root, "dev", {
    "name": "dev",
    "values": [
      { "key": "baseUrl", "value": "http://dev" },
      { "key": "token", "value": "s", "disabled": true },
    ],
  })
  @async_fs.write_file(@workspace.env_file_path(root, "prod"), "{ broken json") catch {
    err => fail(err.to_string())
  }
  let outcome = env_test_run(root, @tui.Effect::ListEnvs)
  assert_true(outcome.error is None)
  let info = env_test_info(outcome, @tui.EnvOp::ListOp).unwrap()
  assert_true(info.loaded)
  assert_eq(info.active, Some("dev"))
  assert_eq(info.active_file, Some(@workspace.env_file_path(root, "dev")))
  assert_eq(info.entries.length(), 2)
  assert_eq(info.entries[0].name, "dev")
  assert_eq(info.entries[0].values, [("baseUrl", "http://dev")])
  assert_eq(info.entries[0].load_error, None)
  assert_eq(info.entries[1].name, "prod")
  let msg = info.entries[1].load_error.unwrap()
  assert_true(msg.contains("prod.json"))
}

///|
async test "env backend: ActivateEnv writes active_env and refreshes collection" {
  let root = env_test_root("mpostact")
  defer @async.protect_from_cancel(() => env_test_cleanup(root))
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_workspace(
    root,
    ws.with_variables([@collection.Variable::new("baseUrl", "http://ws")]),
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  env_test_write(root, "dev", {
    "name": "dev",
    "values": [{ "key": "baseUrl", "value": "http://dev" }],
  })
  let outcome = env_test_run(root, @tui.Effect::ActivateEnv(Some("dev")))
  assert_true(outcome.error is None)
  let info = env_test_info(outcome, @tui.EnvOp::ActivateOp).unwrap()
  assert_eq(info.active, Some("dev"))
  assert_eq(info.active_file, Some(@workspace.env_file_path(root, "dev")))
  assert_eq(outcome.message, "active env: dev")
  let collection = outcome.collection.unwrap()
  assert_eq(collection.env_variables.length(), 1)
  assert_eq(collection.env_variables[0].value, "http://dev")
  let loaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.active_env, Some("dev"))
  // 清除 active_env
  let cleared = env_test_run(root, @tui.Effect::ActivateEnv(None))
  assert_true(cleared.error is None)
  let cleared_info = env_test_info(cleared, @tui.EnvOp::ActivateOp).unwrap()
  assert_eq(cleared_info.active, None)
  assert_eq(cleared_info.active_file, None)
  assert_eq(cleared.message, "env: none")
  assert_true(cleared.collection.unwrap().env_variables.is_empty())
  let loaded2 = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded2.active_env, None)
  // 缺失 / 非法 / 坏文件都失败并带 op
  env_test_write(root, "broken", { "name": "broken", "values": [] })
  @async_fs.write_file(@workspace.env_file_path(root, "broken"), "{ bad") catch {
    _ => ()
  }
  for bad in ["missing", "Bad", "broken"] {
    let failed = env_test_run(root, @tui.Effect::ActivateEnv(Some(bad)))
    assert_true(failed.error is Some(_))
    guard failed.envs is Some(result) else {
      fail("failed activate should carry env outcome")
    }
    assert_eq(result.op, @tui.EnvOp::ActivateOp)
    assert_true(result.info is None)
  }
}

///|
async test "env backend: SaveEnv baseline, metadata, disk-new and bad file" {
  let root = env_test_root("mpostsaveenv")
  defer @async.protect_from_cancel(() => env_test_cleanup(root))
  env_test_set_active(root, Some("dev"))
  env_test_write(root, "dev", {
    "name": "dev",
    "values": [
      { "key": "baseUrl", "value": "http://old", "type": "default", "x_k": 1 },
      { "key": "old", "value": "gone" },
      { "key": "secret", "value": "s", "type": "secret", "disabled": true },
      { "key": "disk", "value": "d" },
    ],
    "x-env-extra": { "a": 1 },
  })
  let outcome = env_test_run(
    root,
    @tui.Effect::SaveEnv("dev", [("baseUrl", "http://new"), ("newKey", "v")], [
      "baseUrl", "old",
    ]),
  )
  assert_true(outcome.error is None)
  let info = env_test_info(outcome, @tui.EnvOp::SaveOp).unwrap()
  assert_eq(info.active, Some("dev"))
  let dev_entry = info.entries[0]
  assert_eq(dev_entry.name, "dev")
  assert_eq(dev_entry.values, [
    ("baseUrl", "http://new"),
    ("disk", "d"),
    ("newKey", "v"),
  ])
  assert_true(outcome.message.contains("saved env dev (3 variables)"))
  let loaded = @workspace.load_env(root, "dev") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.values.length(), 4)
  assert_eq(loaded.values[0].key, "baseUrl")
  assert_eq(loaded.values[0].value, "http://new")
  assert_eq(loaded.values[0].type_, Some("default"))
  assert_true(loaded.values[0].extra.get("x_k") is Some(_))
  assert_eq(loaded.values[1].key, "secret")
  assert_true(loaded.values[1].disabled)
  assert_eq(loaded.values[2].key, "disk")
  assert_eq(loaded.values[3].key, "newKey")
  assert_true(loaded.extra.get("x-env-extra") is Some(_))
  // active 环境保存后 collection.env_variables 立刻反映新值
  let collection = outcome.collection.unwrap()
  assert_true(
    collection.env_variables.any(fn(v) {
      v.key == "baseUrl" && v.value == "http://new"
    }),
  )
  // 新建环境
  let created = env_test_run(
    root,
    @tui.Effect::SaveEnv("stage", [("a", "1")], []),
  )
  assert_true(created.error is None)
  let created_info = env_test_info(created, @tui.EnvOp::SaveOp).unwrap()
  assert_true(created_info.entries.any(fn(e) { e.name == "stage" }))
  let stage = @workspace.load_env(root, "stage") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(stage.values.length(), 1)
  assert_eq(stage.values[0].value, "1")
  // 坏文件不覆盖
  env_test_write(root, "bad", { "name": "bad", "values": [] })
  @async_fs.write_file(@workspace.env_file_path(root, "bad"), "{ bad") catch {
    _ => ()
  }
  let bad_out = env_test_run(
    root,
    @tui.Effect::SaveEnv("bad", [("a", "1")], []),
  )
  assert_true(bad_out.error is Some(_))
  guard bad_out.envs is Some(result) else {
    fail("failed save should carry env outcome")
  }
  assert_eq(result.op, @tui.EnvOp::SaveOp)
  assert_true(result.info is None)
  let bad_text = @async_fs.read_file(@workspace.env_file_path(root, "bad")).text() catch {
    _ => ""
  }
  assert_eq(bad_text, "{ bad")
  // 非法名字
  let invalid = env_test_run(
    root,
    @tui.Effect::SaveEnv("Bad", [("a", "1")], []),
  )
  assert_true(invalid.error is Some(_))
}

///|
async test "env backend: DeleteEnv removes file and clears active_env if needed" {
  let root = env_test_root("mpostdelenv")
  defer @async.protect_from_cancel(() => env_test_cleanup(root))
  env_test_set_active(root, Some("dev"))
  env_test_write(root, "dev", {
    "name": "dev",
    "values": [{ "key": "baseUrl", "value": "http://dev" }],
  })
  env_test_write(root, "prod", {
    "name": "prod",
    "values": [{ "key": "baseUrl", "value": "http://prod" }],
  })
  // 删非 active：不影响 active
  let del_prod = env_test_run(root, @tui.Effect::DeleteEnv("prod"))
  assert_true(del_prod.error is None)
  let prod_info = env_test_info(del_prod, @tui.EnvOp::DeleteOp("prod")).unwrap()
  assert_eq(prod_info.active, Some("dev"))
  assert_eq(del_prod.message, "deleted env prod")
  assert_true(!@workspace.list_env_names(root).contains("prod"))
  // 删 active：清 active_env 并刷新 collection
  let del_dev = env_test_run(root, @tui.Effect::DeleteEnv("dev"))
  assert_true(del_dev.error is None)
  let dev_info = env_test_info(del_dev, @tui.EnvOp::DeleteOp("dev")).unwrap()
  assert_eq(dev_info.active, None)
  assert_true(del_dev.collection.unwrap().env_variables.is_empty())
  let ws = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.active_env, None)
  // 缺失文件不报错
  let missing = env_test_run(root, @tui.Effect::DeleteEnv("gone"))
  assert_true(missing.error is None)
  let missing_info = env_test_info(missing, @tui.EnvOp::DeleteOp("gone")).unwrap()
  assert_eq(missing_info.active, None)
}

///|
async test "env backend: SaveVariables merges with baseline" {
  let root = env_test_root("mpostsavevars")
  defer @async.protect_from_cancel(() => env_test_cleanup(root))
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let json : Json = {
    "version": 1,
    "name": "w",
    "variables": [
      { "key": "a", "value": "1", "type": "default", "x_k": 1 },
      { "key": "b", "value": "2" },
      { "key": "off", "value": "o", "disabled": true, "x_note": "keep" },
    ],
    "sources": [],
  }
  @async_fs.write_file(
    @workspace.workspace_json_path(root),
    json.stringify(indent=2),
  ) catch {
    err => fail(err.to_string())
  }
  ignore(ws)
  let outcome = env_test_run(
    root,
    @tui.Effect::SaveVariables([("a", "10"), ("off", "on")], ["a", "b"]),
  )
  assert_true(outcome.error is None)
  let saved = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(saved.variables.length(), 2)
  assert_eq(saved.variables[0].key, "a")
  assert_eq(saved.variables[0].value, "10")
  assert_eq(saved.variables[0].type_, Some("default"))
  assert_true(saved.variables[0].extra.get("x_k") is Some(_))
  assert_eq(saved.variables[1].key, "off")
  assert_eq(saved.variables[1].value, "on")
  assert_false(saved.variables[1].disabled)
  assert_true(saved.variables[1].extra.get("x_note") is Some(_))
}
