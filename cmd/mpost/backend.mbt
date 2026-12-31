///|
/// 工作区后端（#40）：把 TUI 挂出来的 `Effect` 落成真的磁盘动作，做完把新的
/// `Collection` 带回去。
///
/// 与发送器 `Sender` 一个路子：`tui` 包不碰 IO，这里拿根目录（`$MPOST_WORKSPACE`
/// 已解析过）干活。每个动作的失败都折成 `EffectOutcome::failed` 的一句话，
/// 由状态行标红显示，不 panic、不改主循环。

///|
/// 造一个绑定到工作区根目录的后端。
fn workspace_backend(root : String) -> @tui.Backend {
  async fn(effect) { handle_effect(root, effect) }
}

///|
async fn handle_effect(
  root : String,
  effect : @tui.Effect,
) -> @tui.EffectOutcome {
  match effect {
    ListFiles(dir) =>
      list_import_candidates(root, dir) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    ListBodyFiles(dir) => list_body_candidates(dir)
    SaveRequest(draft) =>
      save_draft(root, draft) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    DeleteRequest(id) =>
      delete_request(root, id) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    CreateFolder(parent_id, name) =>
      create_folder(root, parent_id, name) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    RenameFolder(id, name) =>
      rename_folder(root, id, name) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    MoveNode(id, parent_id) =>
      move_node(root, id, parent_id) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    DeleteFolder(id) =>
      delete_folder(root, id) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    ImportFile(path) =>
      import_into_workspace(root, path) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    ImportCurl(text) =>
      import_curl_text(root, text) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    SaveVariables(pairs, baseline) =>
      save_variables(root, pairs, baseline) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    SaveVariableEntries(entries, baseline) =>
      save_variable_entries(root, entries, baseline) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    ListEnvs =>
      list_envs(root) catch {
        err =>
          @tui.EffectOutcome::env_failed(ListOp, @workspace.error_text(err))
      }
    ActivateEnv(name) =>
      activate_env(root, name) catch {
        err =>
          @tui.EffectOutcome::env_failed(ActivateOp, @workspace.error_text(err))
      }
    SaveEnv(name, pairs, baseline) =>
      save_env_file(root, name, pairs, baseline) catch {
        err =>
          @tui.EffectOutcome::env_failed(SaveOp, @workspace.error_text(err))
      }
    SaveEnvEntries(name, entries, baseline) =>
      save_env_entries_file(root, name, entries, baseline) catch {
        err =>
          @tui.EffectOutcome::env_failed(SaveOp, @workspace.error_text(err))
      }
    DeleteEnv(name) =>
      delete_env_file(root, name) catch {
        err =>
          @tui.EffectOutcome::env_failed(
            DeleteOp(name),
            @workspace.error_text(err),
          )
      }
    SaveSettings(draft) =>
      save_settings(root, draft) catch {
        err => @tui.EffectOutcome::failed(@workspace.error_text(err))
      }
    // 剪贴板由 `run_app` 就地消费，不会送到后端；真到了这里当无事发生
    CopyText(_) => @tui.EffectOutcome::done()
    LoadHistory(request_id) => load_history(root, request_id)
    LoadAllHistory => load_all_history(root)
    RecordHistory(request_id, entry) =>
      record_history(root, request_id, entry) catch {
        err =>
          @tui.EffectOutcome::history_failed(
            RecordOp,
            request_id,
            @workspace.error_text(err),
          )
      }
  }
}

///|
/// 保存一条请求：`id` 有值就改原文件（保留 assertions / source / extra），
/// 为空就新建一条。
async fn save_draft(
  root : String,
  draft : @tui.RequestDraft,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let (id, name) = match draft.id {
    Some(id) => {
      let existing = @workspace.load_request(root, id)
      // 以原请求为基底：编辑器只管 method / url / headers / query / body / auth，
      // `description`、请求级 `extra`、禁用项的原样带走（否则保存一次就丢）
      let request = build_request(draft, base=Some(existing.request))
      @workspace.save_request(root, existing.updated(draft.name, request))
      (id, draft.name)
    }
    None => {
      let ws = @workspace.ensure_workspace(root)
      match draft.parent_id {
        Some(parent_id) =>
          match ws.find_node(parent_id) {
            Some(node) if node.is_folder() => ()
            _ =>
              return @tui.EffectOutcome::failed(
                "folder not found: " + parent_id,
              )
          }
        None => ()
      }
      let request = build_request(draft)
      let id = @workspace.new_id()
      let native = @workspace.NativeRequest::new(id, draft.name, request)
      @workspace.save_request(root, native)
      let next = ws.insert_request(id, draft.parent_id)
      // workspace.json 保存失败（冲突/限额）时清掉刚写的孤立请求文件，不留垃圾
      errdefer ignore(
        @async.protect_from_cancel(() => {
          @workspace.remove_request(root, id) catch {
            _ => ()
          }
        }) catch {
          _ => ()
        },
      )
      @workspace.save_workspace(root, next)
      (id, draft.name)
    }
  }
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="saved \{name} (\{id}) · enter to send",
    focus_id=Some(id),
  )
}

///|
/// 编辑器字段 → `collection.Request`：query 参数与 `url.raw` 同步写入，
/// body 支持 `none` / `raw` / `urlencoded` / `formdata` / `file`。
fn build_request(
  draft : @tui.RequestDraft,
  base~ : @collection.Request? = None,
) -> @collection.Request {
  let headers : Array[@collection.Header] = []
  if !draft.header_items.is_empty() {
    for item in draft.header_items {
      headers.push(
        @collection.Header::make(item.key, item.value, disabled=!item.enabled),
      )
    }
  } else {
    for (key, value) in draft.headers {
      headers.push(@collection.Header::make(key, value))
    }
  }
  let query : Array[@collection.Param] = []
  for (key, value) in draft.query_params {
    query.push(@collection.Param::make(key, value))
  }
  let body : @collection.Body? = match draft.body_config.to_collection_body() {
    Some(body) => Some(body)
    None =>
      match draft.body {
        Some(body) if body != "" =>
          Some(@collection.Body::make("raw", raw=body))
        _ => None
      }
  }
  let request = match base {
    Some(prev) =>
      prev.with_editor_fields(
        http_method=draft.http_method,
        url_raw=draft.url,
        headers~,
        query~,
        body~,
        auth=draft.auth.to_collection_auth(),
        header_baseline=draft.header_baseline,
      )
    None => {
      let request = @collection.Request::new(
        draft.http_method,
        @collection.Url::make(draft.url, query~),
      ).with_headers(headers)
      let request = match draft.auth.to_collection_auth() {
        Some(auth) => request.with_auth(auth)
        None => request
      }
      match body {
        Some(body) => request.with_body(body)
        None => request
      }
    }
  }
  // WebSocket 的发送输入行与预设消息存在 `x-mpost-ws` 里（两样都空就不写）；
  // 禁用的内置请求头存在 `x-mpost-disabled-headers` 里（空列表不写）
  request
  .with_ws_message(draft.ws_message)
  .with_ws_presets(draft.ws_presets)
  .with_disabled_builtins(draft.disabled_builtins)
  .with_request_settings(draft.request_settings)
}

///|
/// 删一条请求：先从工作区树摘掉节点并保存（tombstone 源绑定），再删请求文件。
async fn delete_request(
  root : String,
  id : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let (next, removed_ids) = ws.remove_node(id)
  @workspace.save_workspace(root, next)
  if removed_ids.is_empty() {
    @workspace.remove_request(root, id) catch {
      _ => ()
    }
    @workspace.remove_history(root, id) catch {
      _ => ()
    }
  } else {
    for req_id in removed_ids {
      @workspace.remove_request(root, req_id) catch {
        _ => ()
      }
      @workspace.remove_history(root, req_id) catch {
        _ => ()
      }
    }
  }
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(collection=Some(collection), message="deleted \{id}")
}

///|
async fn create_folder(
  root : String,
  parent_id : String?,
  name : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let next = ws.create_folder(parent_id, name)
  @workspace.save_workspace(root, next)
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="created folder \{name}",
  )
}

///|
async fn rename_folder(
  root : String,
  id : String,
  name : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let next = ws.rename_folder(id, name)
  @workspace.save_workspace(root, next)
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="renamed folder to \{name}",
  )
}

///|
async fn move_node(
  root : String,
  id : String,
  parent_id : String?,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let next = ws.move_node(id, parent_id)
  @workspace.save_workspace(root, next)
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(collection=Some(collection), message="moved node")
}

///|
/// 删文件夹：保存去掉子树后的工作区，再删除被删子树里的请求文件。
async fn delete_folder(
  root : String,
  id : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let (next, removed_ids) = ws.remove_node(id)
  @workspace.save_workspace(root, next)
  for req_id in removed_ids {
    @workspace.remove_request(root, req_id) catch {
      _ => ()
    }
    @workspace.remove_history(root, req_id) catch {
      _ => ()
    }
  }
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="deleted folder (\{removed_ids.length()} requests)",
  )
}

///|
/// 统计导入后的结构化摘要：请求数、文件夹数、已转断言数、跳过脚本警告。
fn build_import_summary(
  collection : @collection.Collection,
) -> @tui.ImportSummary {
  let mut requests : Int32 = 0
  let mut folders : Int32 = 0
  let mut assertions : Int32 = 0
  let warnings : Array[String] = []
  fn walk(items : Array[@collection.Item]) -> Unit {
    for item in items {
      if item.is_folder() {
        folders = folders + 1
        walk(item.items)
      } else if item.request is Some(_) {
        requests = requests + 1
        let lines = @collection.test_script_lines(item.extra)
        if !lines.is_empty() {
          let parsed = @collection.parse_script(lines)
          assertions = assertions + parsed.assertions.length()
          for w in parsed.warnings {
            warnings.push("\{item.name}: \{w}")
          }
        }
      }
    }
  }
  walk(collection.items)
  { requests, folders, environments: 0, assertions, warnings, }
}

///|
/// 导入一份文件进工作区：读原文 → `import_text` → 与 `mpost <file>` 走同一条
/// 缓存路径（`imports/<hash>.json` 快照 + 一请求一文件 + `sources` 引用）。
async fn import_into_workspace(
  root : String,
  path : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let full = resolve_input_path(root, path)
  let text = match read_import_file(full) {
    Ok(t) => t
    Err(msg) => return @tui.EffectOutcome::failed(msg)
  }
  let collection = import_text_async(text[:]) catch {
    err =>
      return @tui.EffectOutcome::failed(
        "cannot parse " + full + ": " + import_error_text(err),
      )
  }
  cache_import_at(root, full, text, collection)
  let reloaded = reload_collection(root)
  let summary = build_import_summary(collection)
  @tui.EffectOutcome::done(
    collection=Some(reloaded),
    message="imported \{full} (\{summary.requests} requests)",
    import_summary=Some(summary),
  )
}

///|
/// 粘贴进来的 curl 命令直接落成原生请求：解析后逐条 `save_request`，
/// **不写** `imports/<hash>.json` 快照与 `sources[]`（没有磁盘源文件可对账）。
async fn import_curl_text(
  root : String,
  text : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let collection = import_text_async(text[:]) catch {
    err => return @tui.EffectOutcome::failed(import_error_text(err))
  }
  let items = collection.request_items()
  let mut last_id = ""
  let mut ws = @workspace.ensure_workspace(root)
  for item in items {
    let request = match item.request {
      Some(request) => request
      None => continue
    }
    let id = @workspace.new_id()
    @workspace.save_request(
      root,
      @workspace.NativeRequest::new(id, item.name, request),
    )
    ws = ws.insert_request(id, None)
    last_id = id
  }
  if !items.is_empty() {
    @workspace.save_workspace(root, ws)
  }
  let reloaded = reload_collection(root)
  let summary = build_import_summary(collection)
  @tui.EffectOutcome::done(
    collection=Some(reloaded),
    message="imported \{items.length()} curl request(s)",
    focus_id=if last_id == "" { None } else { Some(last_id) },
    import_summary=Some(summary),
  )
}

///|
/// 文件路径相对工作区根解释；已经是绝对路径就用原样。
fn resolve_input_path(root : String, path : String) -> String {
  let raw : @path.Path = path
  if raw.is_absolute() {
    return raw.to_string()
  }
  @path.Path::join(Path(root), raw).to_string()
}

///|
/// 写工作区变量（env 编辑器）：替换 `workspace.json` 的 `variables`。
async fn save_variables(
  root : String,
  pairs : Array[(String, String)],
  baseline : Array[String],
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  // 按 key 基线合并：已有条目的 `type_` / `disabled` / `extra` 留着；
  // 基线里有但本次没提交的启用变量才删除，磁盘新增/未展示的保留
  let variables = @collection.merge_variables(ws.variables, pairs, baseline~)
  @workspace.save_workspace(root, ws.with_variables(variables))
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="saved \{variables.length()} variables",
  )
}

///|
/// 写工作区变量（结构化条目，含 `secret` 标记）。
async fn save_variable_entries(
  root : String,
  items : Array[@tui.EnvVarItem],
  baseline : Array[String],
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let entries = items.map(fn(item) { (item.key, item.value, item.secret) })
  let variables = @collection.merge_variable_entries(
    ws.variables,
    entries,
    baseline~,
  )
  @workspace.save_workspace(root, ws.with_variables(variables))
  let collection = reload_collection(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    message="saved \{variables.length()} variables",
  )
}

///|
/// 启用变量 → (key, value) 展示对（disabled 不展示）。
fn enabled_pairs(
  values : Array[@collection.Variable],
) -> Array[(String, String)] {
  let pairs : Array[(String, String)] = []
  for variable in values {
    if variable.disabled {
      continue
    }
    pairs.push((variable.key, variable.value))
  }
  pairs
}

///|
/// 启用且标记为 secret 的变量键名列表。
fn enabled_secrets(values : Array[@collection.Variable]) -> Array[String] {
  let out : Array[String] = []
  for variable in values {
    if !variable.disabled && variable.type_ == Some("secret") {
      out.push(variable.key)
    }
  }
  out
}

///|
/// 读环境列表快照：active + 每个环境文件的启用变量 / 读取错误。
/// 不用 `load_env_opt`（它把错误吞成 None，填不了 load_error 文案）。
async fn env_info(
  root : String,
) -> @tui.EnvInfo raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let names = @workspace.list_env_names(root)
  let entries : Array[@tui.EnvEntry] = []
  for name in names {
    let loaded : @workspace.EnvFile? = try
      Some(@workspace.load_env(root, name))
    catch {
      err => {
        entries.push(
          @tui.EnvEntry::new(
            name,
            [],
            load_error=Some(@workspace.error_text(err)),
          ),
        )
        None
      }
    } noraise {
      ok => ok
    }
    match loaded {
      Some(env_file) =>
        entries.push(
          @tui.EnvEntry::new(
            name,
            enabled_pairs(env_file.values),
            secrets=enabled_secrets(env_file.values),
          ),
        )
      None => ()
    }
  }
  let active_file = match ws.active_env {
    Some(name) => Some(@workspace.env_file_path(root, name))
    None => None
  }
  @tui.EnvInfo::new(ws.active_env, entries, active_file~)
}

///|
/// `ListEnvs`：列环境文件与 active。
async fn list_envs(
  root : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let info = env_info(root)
  @tui.EffectOutcome::done(envs=Some({ op: ListOp, info: Some(info), }))
}

///|
/// `ActivateEnv`：校验并写 `workspace.json` 的 `active_env`，再重读 collection。
async fn activate_env(
  root : String,
  name : String?,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let next = match name {
    Some(name) => {
      // 激活前确认名字合法且文件可读；缺失/坏文件直接报错
      ignore(@workspace.load_env(root, name))
      ws.with_active_env(Some(name))
    }
    None => ws.with_active_env(None)
  }
  @workspace.save_workspace(root, next)
  let collection = reload_collection(root)
  let info = env_info(root)
  let message = match name {
    Some(name) => "active env: " + name
    None => "env: none"
  }
  @tui.EffectOutcome::done(
    collection=Some(collection),
    envs=Some({ op: ActivateOp, info: Some(info), }),
    message~,
  )
}

///|
/// `SaveEnv`：带 baseline 保存环境文件，返回刷新后的 collection 与列表。
async fn save_env_file(
  root : String,
  name : String,
  pairs : Array[(String, String)],
  baseline : Array[String],
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let saved = @workspace.save_env_variables(root, name, pairs, baseline~)
  let collection = reload_collection(root)
  let info = env_info(root)
  let enabled_count = saved.values
    .filter(fn(variable) { !variable.disabled })
    .length()
  @tui.EffectOutcome::done(
    collection=Some(collection),
    envs=Some({ op: SaveOp, info: Some(info), }),
    message="saved env \{name} (\{enabled_count} variables)",
  )
}

///|
/// `SaveEnvEntries`：带 Secret 标记保存环境文件，返回刷新后的 collection 与列表。
async fn save_env_entries_file(
  root : String,
  name : String,
  items : Array[@tui.EnvVarItem],
  baseline : Array[String],
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let entries = items.map(fn(item) { (item.key, item.value, item.secret) })
  let saved = @workspace.save_env_variable_entries(
    root,
    name,
    entries,
    baseline~,
  )
  let collection = reload_collection(root)
  let info = env_info(root)
  let enabled_count = saved.values
    .filter(fn(variable) { !variable.disabled })
    .length()
  @tui.EffectOutcome::done(
    collection=Some(collection),
    envs=Some({ op: SaveOp, info: Some(info), }),
    message="saved env \{name} (\{enabled_count} variables)",
  )
}

///|
/// `DeleteEnv`：先删文件；若删的是 active 环境再清 `active_env`，最后重读。
async fn delete_env_file(
  root : String,
  name : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  @workspace.remove_env(root, name)
  if ws.active_env == Some(name) {
    @workspace.save_workspace(root, ws.with_active_env(None))
  }
  let collection = reload_collection(root)
  let info = env_info(root)
  @tui.EffectOutcome::done(
    collection=Some(collection),
    envs=Some({ op: DeleteOp(name), info: Some(info), }),
    message="deleted env \{name}",
  )
}

///|
/// 写 workspace 默认请求限制与安全选项（`S` 设置浮层）：只换 `settings` 段的已知字段，未知字段原样带走。
async fn save_settings(
  root : String,
  draft : @tui.SettingsDraft,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let settings = ws.settings
    .with_timeout(draft.timeout_ms)
    .with_connect_timeout(draft.connect_timeout_ms)
    .with_max_body_bytes(draft.max_body_bytes)
    .with_verify_tls(draft.verify_tls)
    .with_follow_redirects(draft.follow_redirects)
  @workspace.save_workspace(root, ws.with_settings(settings))
  @tui.EffectOutcome::done(
    message="saved settings: timeout=\{draft.timeout_ms}ms connect_timeout=\{draft.connect_timeout_ms}ms max_body=\{draft.max_body_bytes} verify_tls=\{draft.verify_tls} follow_redirects=\{draft.follow_redirects}",
  )
}

///|
/// 把选择器的 `dir` 解析成实际路径：空串用 `base`，绝对路径（如 `C:/`）用原样，
/// 其余相对 `base` 拼。
fn resolve_picker_dir(base : String, dir : String) -> @path.Path {
  if dir == "" {
    return @path.Path::normalize(Path(base))
  }
  let raw : @path.Path = Path(dir)
  if raw.is_absolute() {
    @path.Path::normalize(raw)
  } else {
    @path.Path::normalize(@path.Path::join(Path(base), raw))
  }
}

///|
/// 文件系统根的额外入口：Windows 下列出可用盘符（`C:/`、`D:/` …），
/// 其它平台没有。
#cfg(platform="windows")
async fn platform_root_entries() -> Array[String] noraise {
  let drives : Array[String] = []
  for ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".to_array() {
    let root = ch.to_string() + ":/"
    let kind = @async_fs.kind(root) catch { _ => @async_fs.FileKind::Unknown }
    if kind == @async_fs.FileKind::Directory {
      drives.push(root)
    }
  }
  drives
}

///|
#cfg(not(platform="windows"))
fn platform_root_entries() -> Array[String] noraise {
  []
}

///|
/// 列一个目录的选择器候选：`../` 在最前，处于文件系统根时再列出可用盘符，
/// 随后是子目录（`name/`）与满足 `accept_file` 的普通文件，各自按名字排序。
/// 跳过隐藏条目与 `_build`，最多 50 条（含 `../` 与目录项）。
/// 目录读不了时只返回 `../`（根上再带盘符）。
async fn list_entries_in(
  target : String,
  accept_file : (String) -> Bool,
) -> Array[String] noraise {
  let target_path : @path.Path = Path(target)
  let entries : Array[String] = ["../"]
  if target_path.is_absolute() &&
    @path.Path::dirname(target_path) == target_path {
    for root_entry in platform_root_entries() {
      if entries.length() >= max_import_candidates {
        break
      }
      entries.push(root_entry)
    }
  }
  let names = @async_fs.readdir(target, sort=true) catch { _ => [] }
  let dir_names : Array[String] = []
  let file_names : Array[String] = []
  for name in names {
    if name.has_prefix(".") || name == "_build" {
      continue
    }
    let child = @path.Path::join(target_path, Path(name)).to_string()
    let kind = @async_fs.kind(child) catch { _ => Unknown }
    if kind == Directory {
      dir_names.push(name)
    } else if kind == Regular && accept_file(name) {
      file_names.push(name)
    }
  }
  for name in dir_names {
    if entries.length() >= max_import_candidates {
      break
    }
    entries.push(name + "/")
  }
  for name in file_names {
    if entries.length() >= max_import_candidates {
      break
    }
    entries.push(name)
  }
  entries
}

///|
/// `LoadHistory`：读取单个请求的历史文件；坏文件/超限返回空列表 + warning。
async fn load_history(root : String, request_id : String) -> @tui.EffectOutcome {
  let (entries, warnings) = @workspace.load_history(root, request_id)
  let warning = if warnings.is_empty() {
    None
  } else {
    Some(warnings.join("; "))
  }
  @tui.EffectOutcome::done(
    history=Some({ op: LoadOp, request_id, ok: true, entries, warning, }),
  )
}

///|
/// `LoadAllHistory`：读取工作区全部请求的历史并合并为按时间倒序。
async fn load_all_history(root : String) -> @tui.EffectOutcome {
  let (entries, warnings) = @workspace.load_all_history(root)
  let warning = if warnings.is_empty() {
    None
  } else {
    Some(warnings.join("; "))
  }
  @tui.EffectOutcome::done(
    history=Some({ op: LoadAllOp, request_id: "", ok: true, entries, warning, }),
  )
}

///|
/// `RecordHistory`：追加一条历史记录并原子写回。
async fn record_history(
  root : String,
  request_id : String,
  entry : @history.HistoryEntry,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  @workspace.append_history_entry(root, request_id, entry)
  @tui.EffectOutcome::done(
    history=Some({
      op: RecordOp,
      request_id,
      ok: true,
      entries: [],
      warning: None,
    }),
  )
}

///|
/// 列导入候选：`dir`（相对工作区根，`""` 为根；也可是 `C:/` 这类绝对目录）下的
/// 子目录与可导入文件（`.json` / `.yaml` / `.yml` / `.curl` / `.sh` / `.txt`），
/// 根目录再加 `imports/` 里已有快照的源路径（方便重导）。最多 50 条。
async fn list_import_candidates(
  root : String,
  dir : String,
) -> @tui.EffectOutcome raise @workspace.WorkspaceError {
  let target = resolve_picker_dir(root, dir)
  let target_text = target.to_string()
  let files = list_entries_in(target_text, fn(name) {
    let lower = name.to_lower()
    lower.has_suffix(".json") ||
    lower.has_suffix(".yaml") ||
    lower.has_suffix(".yml") ||
    lower.has_suffix(".curl") ||
    lower.has_suffix(".sh") ||
    lower.has_suffix(".txt")
  })
  if dir == "" {
    let ws = @workspace.ensure_workspace(root)
    for source in ws.sources {
      if !files.contains(source.source) &&
        files.length() < max_import_candidates {
        files.push(source.source)
      }
    }
  }
  @tui.EffectOutcome::listing_in(target_text, files)
}

///|
/// 列 `file` / `formdata` 候选：`dir`（相对当前工作目录，`""` 为 cwd；也可是
/// `C:/` 这类绝对目录）下的普通文件与子目录（跳过隐藏文件与 `_build`），
/// 带 `../` 入口，最多 50 条。
async fn list_body_candidates(dir : String) -> @tui.EffectOutcome {
  let cwd = @env.current_dir().unwrap_or(".")
  let target = resolve_picker_dir(cwd, dir)
  let target_text = target.to_string()
  @tui.EffectOutcome::listing_in(
    target_text,
    list_entries_in(target_text, fn(_name) { true }),
  )
}

///|
let max_import_candidates : Int32 = 50
