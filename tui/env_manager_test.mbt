///|
/// 环境管理器（`V`）、环境编辑器（target/baseline）、环境 effect 回执的 TUI 单测。

///|
fn env_outcome(op : EnvOp, info : EnvInfo?) -> EnvOutcome {
  { op, info, }
}

///|
fn list_envs_outcome(info : EnvInfo) -> EffectOutcome {
  EffectOutcome::done(envs=Some(env_outcome(EnvOp::ListOp, Some(info))))
}

///|
fn sample_env_info() -> EnvInfo {
  EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("baseUrl", "http://dev")]),
    EnvEntry::new("prod", [("baseUrl", "http://prod")]),
  ])
}

///|
fn open_manager_with(state : AppState, info : EnvInfo) -> Unit {
  ignore(apply_action(Action::ManageEnvs, state))
  state.apply_effect_outcome(list_envs_outcome(info))
}

///|
/// `V` 打开管理器先发 ListEnvs；首次加载完成前显示 loading、不响应激活/编辑。
async test "V opens env manager, blocks actions until loaded" {
  let state = workspace_state()
  ignore(apply_action(Action::ManageEnvs, state))
  assert_true(state.env_busy)
  assert_eq(state.pending_effect, Some(Effect::ListEnvs))
  let manager = state.env_manager.unwrap()
  assert_false(manager.envs.loaded)
  // 模拟 run_app 消费掉 pending_effect
  state.pending_effect = None
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.pending_effect is None)
  assert_true(state.env_manager is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  assert_true(state.env_editor is None)
  // loading 状态的渲染
  let text = draw_text_of(state)
  assert_true(text.contains("loading environments"))
  // 首次 ListEnvs 回执：loaded=true，光标落到 active 行
  state.apply_effect_outcome(list_envs_outcome(sample_env_info()))
  assert_false(state.env_busy)
  let loaded = state.env_manager.unwrap()
  assert_true(loaded.envs.loaded)
  assert_eq(loaded.selected_row(), EnvRow::Env("dev"))
}

///|
/// 光标范围覆盖 `(none)` 到最后一个环境；`active_env` 缺失时插入 `[missing]` 行，
/// 该行 Enter/e 只报错、d 可以删引用。
async test "env manager rows include missing env and move clamps to last row" {
  let state = workspace_state()
  let info = EnvInfo::new(Some("old"), [
    EnvEntry::new("dev", [("baseUrl", "http://dev")]),
    EnvEntry::new("prod", []),
  ])
  open_manager_with(state, info)
  let rows = state.env_manager.unwrap().rows()
  assert_eq(rows, [
    EnvRow::NoEnv,
    EnvRow::MissingEnv("old"),
    EnvRow::Env("dev"),
    EnvRow::Env("prod"),
  ])
  // 首次加载光标落 active 行（missing）
  assert_eq(
    state.env_manager.unwrap().selected_row(),
    EnvRow::MissingEnv("old"),
  )
  // 移到末尾再多按也停住
  for _i = 0; _i < 10; _i = _i + 1 {
    ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  }
  assert_eq(state.env_manager.unwrap().selected_row(), EnvRow::Env("prod"))
  // 回到 missing 行
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(
    state.env_manager.unwrap().selected_row(),
    EnvRow::MissingEnv("old"),
  )
  state.pending_effect = None
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.pending_effect is None)
  assert_true(state.env_manager is Some(_))
  assert_true(state.status.unwrap().contains("missing"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  assert_true(state.env_editor is None)
  assert_true(state.env_manager is Some(_))
  // d + y 发 DeleteEnv
  ignore(handle_text_mode(key(@input.KeyCode::Char('d')), state))
  assert_true(
    state.env_manager.unwrap().mode is EnvManagerMode::ConfirmDelete("old"),
  )
  ignore(handle_text_mode(key(@input.KeyCode::Char('y')), state))
  assert_true(state.env_busy)
  assert_eq(state.pending_effect, Some(Effect::DeleteEnv("old")))
  assert_true(state.env_manager.unwrap().mode is EnvManagerMode::Browse)
  // render 标记 missing
  state.env_manager = Some(EnvManagerState::from_info(info))
  state.env_busy = false
  let text = draw_text_of(state)
  assert_true(text.contains("[missing]"))
  assert_true(text.contains("(active)"))
}

///|
/// 激活：Enter 在环境行发 ActivateEnv(Some)，在 (none) 发 ActivateEnv(None)；
/// 在途期间重复提交被忽略；回执清 busy 并刷新缓存。
async test "env manager activates selected env and clears active on (none)" {
  let state = workspace_state()
  open_manager_with(state, sample_env_info())
  // 光标在 active 的 dev 行
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.env_manager is None)
  assert_true(state.env_busy)
  assert_eq(state.pending_effect, Some(Effect::ActivateEnv(Some("dev"))))
  // 回执（activation）
  let next = workspace_collection_after(
    [("req-1", "one", "http://127.0.0.1:1/one")],
    [("baseUrl", "http://dev")],
  )
  let info = EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("baseUrl", "http://dev")]),
  ])
  state.apply_effect_outcome(
    EffectOutcome::done(
      collection=Some(next),
      envs=Some(env_outcome(EnvOp::ActivateOp, Some(info))),
      message="active env: dev",
    ),
  )
  assert_false(state.env_busy)
  assert_eq(state.status, Some("active env: dev"))
  assert_eq(state.env_info.active, Some("dev"))
  // 再次打开：缓存立即可见，但刷新期间 busy，Enter 被忽略并提示
  ignore(apply_action(Action::ManageEnvs, state))
  state.pending_effect = None
  assert_true(state.env_manager.unwrap().envs.loaded)
  assert_true(state.env_busy)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.pending_effect is None)
  assert_true(state.env_manager is Some(_))
  assert_eq(state.status, Some("env operation in progress"))
  // ListEnvs 回执回来后才能操作；选中 (none) 发 ActivateEnv(None)
  state.apply_effect_outcome(list_envs_outcome(info))
  assert_false(state.env_busy)
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(state.env_manager.unwrap().selected_row(), EnvRow::NoEnv)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_eq(state.pending_effect, Some(Effect::ActivateEnv(None)))
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some(
        env_outcome(
          EnvOp::ActivateOp,
          Some(EnvInfo::new(None, [EnvEntry::new("dev", [])])),
        ),
      ),
      message="env: none",
    ),
  )
  assert_eq(state.status, Some("env: none"))
  assert_false(state.env_busy)
}

///|
/// `e` 编辑环境：target 为 EnvFile，baseline 是展示 key；Ctrl+S 发 SaveEnv；
/// 坏文件行只报错不关管理器。
async test "env manager e edits env file with baseline; corrupt row reports error" {
  let state = workspace_state()
  let info = EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("baseUrl", "http://dev"), ("token", "t")]),
    EnvEntry::new("prod", [], load_error=Some("invalid json in prod.json")),
  ])
  open_manager_with(state, info)
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  assert_true(state.env_manager is None)
  let editor = state.env_editor.unwrap()
  assert_eq(editor.target, EnvTarget::EnvFile("dev"))
  assert_eq(editor.baseline, ["baseUrl", "token"])
  assert_true(editor.buf.text().contains("baseUrl=http://dev"))
  // 追加一行并保存
  editor.add_row()
  ignore(handle_text_mode(key(@input.KeyCode::Char('p')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('g')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Tab), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('2')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.env_editor is None)
  assert_true(state.env_busy)
  guard state.pending_effect
    is Some(Effect::SaveEnvEntries(name, items, baseline)) else {
    fail("expected SaveEnvEntries effect")
  }
  assert_eq(name, "dev")
  assert_eq(items.map(fn(it) { (it.key, it.value) }), [
    ("baseUrl", "http://dev"),
    ("token", "t"),
    ("page", "2"),
  ])
  assert_eq(baseline, ["baseUrl", "token"])
  // 打开有 load_error 的行：e 报错留在管理器
  let state2 = workspace_state()
  open_manager_with(state2, info)
  ignore(handle_text_mode(key(@input.KeyCode::Down), state2))
  assert_eq(state2.env_manager.unwrap().selected_row(), EnvRow::Env("prod"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state2))
  assert_true(state2.env_editor is None)
  assert_true(state2.env_manager is Some(_))
  assert_eq(state2.status, Some("invalid json in prod.json"))
  assert_true(state2.status_error)
}

///|
/// `a` 新建名字：非法 / 重名留错误，不关闭；合法名字打开空编辑器。
async test "env manager a validates lowercase name and opens empty editor" {
  let state = workspace_state()
  open_manager_with(state, sample_env_info())
  // 非法大写
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  for ch in ["D", "e", "v"] {
    ignore(handle_text_mode(key(@input.KeyCode::Char(ch.to_array()[0])), state))
  }
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.env_manager is Some(_))
  assert_true(
    state.env_manager.unwrap().error.unwrap().contains("name must match"),
  )
  assert_true(state.env_editor is None)
  // 取消后重开，重名
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  for ch in ["d", "e", "v"] {
    ignore(handle_text_mode(key(@input.KeyCode::Char(ch.to_array()[0])), state))
  }
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.env_manager is Some(_))
  assert_true(
    state.env_manager.unwrap().error.unwrap().contains("already exists"),
  )
  // 取消后重开，合法
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  for ch in ["s", "t", "a", "g", "e"] {
    ignore(handle_text_mode(key(@input.KeyCode::Char(ch.to_array()[0])), state))
  }
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(state.env_manager is None)
  let editor = state.env_editor.unwrap()
  assert_eq(editor.target, EnvTarget::EnvFile("stage"))
  assert_eq(editor.baseline, [])
  assert_eq(editor.buf.text(), "")
}

///|
/// 删除确认只认 `y`；其他键取消；apply_info 不改当前 mode。
async test "env manager delete confirm and refresh keeps mode" {
  let state = workspace_state()
  let info = sample_env_info()
  open_manager_with(state, info)
  ignore(handle_text_mode(key(@input.KeyCode::Char('d')), state))
  assert_true(
    state.env_manager.unwrap().mode is EnvManagerMode::ConfirmDelete("dev"),
  )
  // 刷新回执不重置确认框
  state.apply_effect_outcome(list_envs_outcome(sample_env_info()))
  assert_true(
    state.env_manager.unwrap().mode is EnvManagerMode::ConfirmDelete("dev"),
  )
  // 非 y 取消
  ignore(handle_text_mode(key(@input.KeyCode::Char('n')), state))
  assert_true(state.env_manager.unwrap().mode is EnvManagerMode::Browse)
  assert_true(state.pending_effect is None)
  // y 确认
  ignore(handle_text_mode(key(@input.KeyCode::Char('d')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('y')), state))
  assert_true(state.env_busy)
  assert_eq(state.pending_effect, Some(Effect::DeleteEnv("dev")))
}

///|
/// 环境类失败回执清 busy、保留旧缓存；首次 ListEnvs 失败关闭管理器。
async test "env failures clear busy and keep cache" {
  let state = workspace_state()
  open_manager_with(state, sample_env_info())
  let before = state.env_info
  // 已有缓存时 V 刷新失败：管理器保留、缓存不变、错误标红
  ignore(apply_action(Action::ManageEnvs, state))
  state.apply_effect_outcome(
    EffectOutcome::env_failed(EnvOp::ListOp, "cannot list"),
  )
  assert_false(state.env_busy)
  assert_true(state.env_manager is Some(_))
  assert_eq(state.env_info, before)
  assert_eq(state.status, Some("cannot list"))
  assert_true(state.status_error)
  // 首次加载失败：关闭管理器
  let fresh = workspace_state()
  ignore(apply_action(Action::ManageEnvs, fresh))
  fresh.apply_effect_outcome(
    EffectOutcome::env_failed(EnvOp::ListOp, "cannot list"),
  )
  assert_false(fresh.env_busy)
  assert_true(fresh.env_manager is None)
  // SaveEnv 失败也清 busy
  let state2 = workspace_state()
  open_manager_with(state2, sample_env_info())
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state2))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state2))
  assert_true(state2.env_busy)
  state2.apply_effect_outcome(EffectOutcome::env_failed(EnvOp::SaveOp, "boom"))
  assert_false(state2.env_busy)
  assert_true(state2.status.unwrap().contains("boom"))
}

///|
/// 粘贴与鼠标：Browse 模式吞掉粘贴（不触发 curl 导入）；NewName 去换行插入；
/// 鼠标不穿透。
async test "env manager swallows paste and mouse in browse mode" {
  let state = workspace_state()
  open_manager_with(state, sample_env_info())
  state.pending_effect = None
  state.handle_paste("curl http://128.0.0.1/x")
  assert_true(state.importer is None)
  assert_true(state.pending_effect is None)
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  state.handle_paste("a\nb\r\nc")
  assert_eq(
    state.env_manager.unwrap().mode,
    EnvManagerMode::NewName(TextBuffer::from_string("abc")),
  )
  let click = @input.MouseEvent::MouseEvent(
    @input.MouseEventKind::Press(@input.MouseButton::Left),
    4,
    4,
  )
  assert_false(handle_mouse(click, state))
}

///|
/// 环境回执带 collection 时只更新 collection/vars，不清响应、折叠等状态。
async test "env activation preserves folds and updates interpolation" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  state.folds.set("one", ())
  let next = workspace_collection_after(
    [
      ("req-1", "one", "{{baseUrl}}/one"),
      ("req-2", "two", "http://127.0.0.1:1/two"),
    ],
    [("baseUrl", "http://new-base")],
  )
  let info = EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("baseUrl", "http://new-base")]),
  ])
  state.apply_effect_outcome(
    EffectOutcome::done(
      collection=Some(next),
      envs=Some(env_outcome(EnvOp::ActivateOp, Some(info))),
    ),
  )
  assert_true(state.folds.contains("one"))
  assert_eq(state.view.cursor_path_from_visible(), Some("one"))
  let resolved = @collection.interpolate("{{baseUrl}}/x", state.vars)
  assert_eq(resolved.text, "http://new-base/x")
  assert_eq(state.details.unwrap().request.unwrap().url, "http://new-base/one")
}

///|
/// 编辑器文本往返：空格 / 引号 / 换行 / 制表符 / 反斜杠 / 等号 / 空值；
/// 不可表示的 key 被跳过。
async test "env editor format and parse roundtrip preserves values" {
  let pairs : Array[(String, String)] = [
    ("plain", "value"),
    ("space", "  padded  "),
    ("quote", "\"hi\""),
    ("single", "'quoted'"),
    ("newline", "line1\nline2"),
    ("tab", "a\tb"),
    ("backslash", "a\\b"),
    ("eq", "x=y"),
    ("empty", ""),
  ]
  let text = format_env_lines(pairs)
  assert_eq(parse_env_lines(text), pairs)
  let shown = format_env_lines([
    ("bad=key", "1"),
    ("ok", "2"),
    ("#comment", "3"),
    (" padded", "4"),
    ("", "5"),
  ])
  assert_eq(shown, "ok=2")
  let editor = EnvEditorState::from_env_pairs("dev", [
    ("bad=key", "skip"),
    ("ok", "v"),
  ])
  assert_eq(editor.baseline, ["ok"])
  assert_eq(editor.buf.text(), "ok=v")
}

///|
/// `v` 工作区变量编辑器的 baseline 只含展示出来的启用 key，保存发 SaveVariables(pairs, baseline)。
async test "v workspace variables carry baseline" {
  let state = workspace_state()
  state.open_env_editor()
  let editor = state.env_editor.unwrap()
  assert_eq(editor.target, EnvTarget::Workspace)
  assert_eq(editor.baseline, ["baseUrl", "token"])
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  guard state.pending_effect
    is Some(Effect::SaveVariableEntries(items, baseline)) else {
    fail("expected SaveVariableEntries effect")
  }
  assert_eq(items.map(fn(it) { (it.key, it.value) }), [
    ("baseUrl", "http://127.0.0.1:8080"),
    ("token", "t0ken"),
  ])
  assert_eq(baseline, ["baseUrl", "token"])
}

///|
/// 管理器浮层渲染：标题、行、[active]/[error]、新建输入、删除确认、编辑器标题。
async test "env manager and editor overlays are painted" {
  let state = workspace_state()
  open_manager_with(state, sample_env_info())
  let text = draw_text_of(state)
  assert_true(text.contains("Environments"))
  assert_true(text.contains("(none)"))
  assert_true(text.contains("dev"))
  assert_true(text.contains("prod"))
  assert_true(text.contains("(active)"))
  assert_true(text.contains("enter activate"))
  // 新建名字输入
  ignore(handle_text_mode(key(@input.KeyCode::Char('a')), state))
  let new_text = draw_text_of(state)
  assert_true(new_text.contains("New env name: "))
  assert_true(new_text.contains("enter create"))
  // 删除确认
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('d')), state))
  let del_text = draw_text_of(state)
  assert_true(del_text.contains("Delete env \"dev\"?"))
  assert_true(del_text.contains("y delete"))
  // 环境编辑器标题
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  let ed_text = draw_text_of(state)
  assert_true(ed_text.contains("Variables · dev"))
  assert_true(ed_text.contains("baseUrl"))
  // 坏文件行 [error]
  let state2 = workspace_state()
  open_manager_with(
    state2,
    EnvInfo::new(None, [
      EnvEntry::new("broken", [], load_error=Some("bad json")),
    ]),
  )
  assert_true(draw_text_of(state2).contains("[error]"))
}

///|
/// 切换环境后命令带的 active env 文件路径跟着更新 / 清空。
async test "env outcome updates the active env config path" {
  let state = AppState::new(
    workspace_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
    workspace_paths=WorkspacePaths::new(
      config=Some("/ws/.mpost/workspace.json"),
    ),
  )
  assert_eq(state.workspace_paths.env, None)
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some({
        op: EnvOp::ActivateOp,
        info: Some(
          EnvInfo::new(
            Some("dev"),
            [],
            active_file=Some("/ws/.mpost/env/dev.json"),
          ),
        ),
      }),
    ),
  )
  assert_eq(state.workspace_paths.config, Some("/ws/.mpost/workspace.json"))
  assert_eq(state.workspace_paths.env, Some("/ws/.mpost/env/dev.json"))
  // 清除 active env
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some({ op: EnvOp::ActivateOp, info: Some(EnvInfo::new(None, [])), }),
    ),
  )
  assert_eq(state.workspace_paths.env, None)
}
