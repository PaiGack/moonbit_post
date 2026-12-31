///|
/// 工作区入口（#39）：`mpost` 无参启动时定位（或新建）工作区。
///
/// 定位规则只有一条，`$MPOST_WORKSPACE` 是唯一旁路（给测试 / CI 用）：
///
/// ```
/// $MPOST_WORKSPACE 有值 → 直接用
/// 否则 → 从当前目录逐级向上找 `.mpost/`（同 git 语义）
/// 一路到根都没有 → 就在当前目录建一个空工作区
/// ```
///
/// 这里只管「工作区 → 一个能吃进 TUI 的 `Collection`」这一段：
/// 原生请求一条一行排进请求树，工作区变量照旧走 `VarScope`。
/// 导入落盘只有一条路：TUI 里的 `i`（`mpost <file>` 只读打开，不偷偷写工作区）。

///|
/// 工作区定位的旁路环境变量：给了就不再向上找。
let workspace_env_var : String = "MPOST_WORKSPACE"

///|
/// `$MPOST_WORKSPACE` 给了就用它（取绝对路径），没给返回 `None`。
fn env_workspace_root() -> String? {
  match @env.get_env_var(workspace_env_var) {
    Some(configured) => {
      let trimmed = configured.trim()
      if trimmed == "" {
        None
      } else {
        let path = @path.Path(normalize_dir(trimmed.to_owned()))
        Some(resolve_path(path))
      }
    }
    None => None
  }
}

///|
/// 空串当 `.`；其余归一化（`./a`、`a/../b` 收成规范形）。
fn normalize_dir(dir : String) -> String {
  let raw : @path.Path = if dir == "" { "." } else { dir }
  @path.Path::normalize(raw).to_string()
}

///|
/// 相对路径取绝对；拿不到当前目录就退回归一化后的相对形。
fn resolve_path(path : @path.Path) -> String {
  if path.is_absolute() {
    return path.to_string()
  }
  try path.resolve() catch {
    _ => path.to_string()
  } noraise {
    resolved => resolved.to_string()
  }
}

///|
/// 工作区根目录（绝对路径）。拿不到当前目录时返回一句话错误。
///
/// 只算路径、不碰磁盘：建不建 `.mpost/` 由 `@workspace.ensure_workspace` 定。
async fn resolve_workspace_root() -> Result[String, String] {
  match env_workspace_root() {
    Some(root) => Ok(root)
    None =>
      match @env.current_dir() {
        None =>
          Err(
            "cannot locate the workspace: the current directory is unavailable",
          )
        Some(cwd) =>
          match @workspace.find_root(cwd) {
            Some(root) => Ok(root)
            // 没有就地在当前目录建（`ensure_workspace` 会把 `.mpost/` 建出来）
            None => Ok(resolve_path(Path(normalize_dir(cwd))))
          }
      }
  }
}

///|
/// 找一个**已经存在**的工作区根目录（`mpost run` 无参用）：定位规则与
/// `resolve_workspace_root` 完全一样（`$MPOST_WORKSPACE` → 逐级向上找），
/// 差别只在「一路到根都没有」时不就地新建，而是返回一句话错误——
/// 批量跑是只读动作，不该顺手在当前目录留一个空 `.mpost/`。
async fn existing_workspace_root() -> Result[String, String] {
  match env_workspace_root() {
    Some(root) => Ok(root)
    None =>
      match @env.current_dir() {
        None =>
          Err(
            "cannot locate the workspace: the current directory is unavailable",
          )
        Some(cwd) =>
          match @workspace.find_root(cwd) {
            Some(root) => Ok(root)
            None =>
              Err(
                "no workspace found (no .mpost/ from " +
                cwd +
                "); run `mpost` here first, or pass a file: mpost run <file>",
              )
          }
      }
  }
}

///|
/// 打开工作区：`workspace.json` 有就读，没有就建一个空工作区；同时给出
/// 一份可喂给 TUI 的 `Collection`（工作区里的原生请求 + 变量）。
async fn open_workspace_at(
  root : String,
) -> (@workspace.Workspace, @collection.Collection) raise @workspace.WorkspaceError {
  sync_imports(root)
  let ws = @workspace.ensure_workspace(root)
  let collection = collection_of_workspace(root, ws)
  (ws, collection)
}

///|
/// 只读打开工作区（`mpost run` 无参用）：不跑启动对账、不写盘；v1 文件只在
/// 内存迁移，`workspace.json` 缺失时按空工作区处理。
async fn open_workspace_readonly(
  root : String,
) -> (@workspace.Workspace, @collection.Collection) raise @workspace.WorkspaceError {
  let path = @workspace.workspace_json_path(root)
  let exists = try @async_fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
  let ws = if exists {
    @workspace.load_workspace(root)
  } else {
    @workspace.Workspace::new("")
  }
  let collection = collection_of_workspace(root, ws)
  let collection = readonly_source_fallback(root, ws, collection)
  (ws, collection)
}

///|
/// `mpost run` 只读兜底：v1 迁移后树为空但源列表仍指向文档（或全新未导入树）
/// 时，在内存里解析显式源得到请求；不写快照 / 请求文件 / workspace.json。
async fn readonly_source_fallback(
  root : String,
  ws : @workspace.Workspace,
  collection : @collection.Collection,
) -> @collection.Collection noraise {
  if !collection.request_items().is_empty() || !ws.tree.is_empty() {
    return collection
  }
  let items : Array[@collection.Item] = []
  for source in ws.sources {
    if !source.bindings.is_empty() ||
      !source.removed.is_empty() ||
      @workspace.is_external_source(root, source.source) {
      continue
    }
    let raw : @path.Path = source.source
    let source_path = if raw.is_absolute() {
      raw.to_string()
    } else {
      @path.Path::join(Path(root), raw).to_string()
    }
    let text = match read_import_file(source_path) {
      Ok(text) => text
      Err(_) => continue
    }
    let parsed : @collection.Collection? = try
      Some(import_text_async(text[:]))
    catch {
      _ => None
    } noraise {
      c => c
    }
    match parsed {
      Some(c) =>
        for item in c.items {
          items.push(item)
        }
      None => ()
    }
  }
  if items.is_empty() {
    return collection
  }
  let next = @collection.Collection::new(
    collection.info_name,
    items,
    collection.variables,
    collection.raw,
  )
  next.with_env_variables(collection.env_variables)
}

///|
/// 工作区权威树 → 给 TUI 的 `Collection`。文件夹节点带自己的 `dir-` id，
/// 请求节点按 `request_id` 找回请求文件并挂请求 id；坏请求文件跳过并 warning，
/// 空文件夹保留。顺序即 `workspace.json.tree` 的顺序。
async fn collection_of_workspace(
  root : String,
  ws : @workspace.Workspace,
) -> @collection.Collection raise @workspace.WorkspaceError {
  @workspace.validate_tree(ws.tree, @workspace.workspace_json_path(root))
  let referenced : Array[String] = []
  collect_tree_request_ids(ws.tree, referenced)
  let native_by_id : Map[String, @workspace.NativeRequest] = Map([])
  for id in referenced {
    if native_by_id.contains(id) {
      continue
    }
    match load_request_quietly(root, id) {
      Some(request) => native_by_id.set(id, request)
      None => ()
    }
  }
  let items = tree_to_collection_items(ws.tree, native_by_id)
  let title = if ws.name != "" {
    ws.name
  } else {
    @path.Path(root).basename().to_owned()
  }
  // 变量：workspace.json 的 `variables` 在前，导入源快照里的 collection 变量补后面
  // （同名认第一个，所以工作区里手改的那份优先）；激活环境另走 `env_variables`。
  let variables : Array[@collection.Variable] = []
  for v in ws.variables {
    if !variables.any(fn(x) { x.key == v.key }) {
      variables.push(v)
    }
  }
  for source in ws.sources {
    let imported = @workspace.snapshot_variables(root, source.hash)
    for v in imported {
      if !variables.any(fn(x) { x.key == v.key }) {
        variables.push(v)
      }
    }
  }
  let collection = @collection.Collection::new(
    title,
    items,
    variables,
    ws.to_json(),
  )
  match ws.active_env {
    Some(name) =>
      collection.with_env_variables(
        match @workspace.load_env_opt(root, name) {
          Some(env_file) => env_file.values
          None => []
        },
      )
    None => collection
  }
}

///|
fn collect_tree_request_ids(
  nodes : Array[@workspace.WorkspaceNode],
  out : Array[String],
) -> Unit {
  for node in nodes {
    match node.request_id {
      Some(id) => out.push(id)
      None => collect_tree_request_ids(node.children, out)
    }
  }
}

///|
fn tree_to_collection_items(
  nodes : Array[@workspace.WorkspaceNode],
  native_by_id : Map[String, @workspace.NativeRequest],
) -> Array[@collection.Item] {
  let items : Array[@collection.Item] = []
  for node in nodes {
    match node.request_id {
      Some(id) =>
        match native_by_id.get(id) {
          Some(native) => items.push(native_item(native))
          None => ()
        }
      None => {
        let children = tree_to_collection_items(node.children, native_by_id)
        items.push(
          @collection.Item::new_folder(node.name, children)
          .with_id(node.id)
          .with_extra_field(@collection.native_item_marker, Json::boolean(true)),
        )
      }
    }
  }
  items
}

///|
/// 一条工作区请求 → 树上的一项（挂 id + 工作区标记），供 TUI 判断
/// 「新建请求时可以继承当前目录」。原生和导入请求都在当前工作区树里，
/// 一律带标记；一次性文件入口的 collection 没有这个标记。
fn native_item(native : @workspace.NativeRequest) -> @collection.Item {
  @collection.Item::new(native.name, Some(native.request))
  .with_id(native.id)
  .with_test_script(native.assertions)
  .with_extra_field(@collection.native_item_marker, Json::boolean(true))
}

///|
/// 重新读一遍工作区 → 新的 `Collection`（每次落盘动作之后 TUI 拿它换数据源）。
async fn reload_collection(
  root : String,
) -> @collection.Collection raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  collection_of_workspace(root, ws)
}

///|
/// 读一条原生请求；坏文件只打 warning、返回 `None`。
async fn load_request_quietly(
  root : String,
  id : String,
) -> @workspace.NativeRequest? noraise {
  Some(@workspace.load_request(root, id)) catch {
    err => {
      warn_skipped_request(id, err)
      None
    }
  }
}

///|
fn warn_skipped_request(id : String, err : @workspace.WorkspaceError) -> Unit {
  eprintln(
    "warning: skipped requests/" + id + ".json: " + @workspace.error_text(err),
  )
}

///|
/// 导入落盘：交给 `@workspace.import_source`（原文快照 + `requests/<id>.json` +
/// `workspace.json` 的 `sources` 引用），同源同 hash 时幂等。
async fn cache_import_at(
  root : String,
  source : String,
  text : String,
  collection : @collection.Collection,
) -> Unit raise @workspace.WorkspaceError {
  ignore(@workspace.import_source(root, source, text, collection))
}

///|
/// 启动对账：`workspace.json` 里的每个导入源对着磁盘原文核一遍 hash ——
/// 没变直接信快照（不重解析），变了重导，源没了走快照继续。
/// warning 打到 stderr，不让工作区打不开。
async fn sync_imports(root : String) -> Unit noraise {
  let parser : @workspace.ImportParser = fn(text) {
    let collection = import_text(text[:]) catch {
      err => return Err(import_error_text(err))
    }
    Ok(collection)
  }
  let report = try @workspace.sync_sources(root, parser) catch {
    err => {
      eprintln(
        "warning: cannot sync imported sources: " + @workspace.error_text(err),
      )
      return
    }
  } noraise {
    report => report
  }
  for line in report.warnings() {
    eprintln(line)
  }
}
