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
            None => Ok(resolve_path(@path.Path(normalize_dir(cwd))))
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
/// 把工作区里的请求合并成一棵给 TUI 的树（#40）。
///
/// 工作区是唯一的根：不画「工作区」根节点，也不给导入源套一层文件夹。
/// 原生请求（没有 `source`）排在最前面；各导入源按 `sources` 顺序把内容
/// 合并进来——同名文件夹递归合并（原生目录与导入目录、多个导入源之间都
/// 一样），请求叶子按出现顺序追加。导入源内部按导入时保存的目录树还原
/// （多级文件夹、原顺序、空文件夹都保留，见 `SourceRef.tree`），老工作区
/// 没有目录树时退回按请求平铺。
/// 每条请求都挂上自己的 `id`——TUI 靠它把「树上选中的那一行」映射回
/// `requests/<id>.json`，`i` / `d` 才落得下去。
///
/// 坏掉的请求文件跳过并在 stderr 留一行 warning，不因为一条坏文件把整个
/// 工作区打不开。
async fn collection_of_workspace(
  root : String,
  ws : @workspace.Workspace,
) -> @collection.Collection raise @workspace.WorkspaceError {
  let ids = @workspace.list_request_ids(root)
  let natives : Array[@workspace.NativeRequest] = []
  let native_by_id : Map[String, @workspace.NativeRequest] = Map([])
  for id in ids {
    match load_request_quietly(root, id) {
      Some(request) => {
        natives.push(request)
        native_by_id.set(id, request)
      }
      None => ()
    }
  }
  let items : Array[@collection.Item] = []
  // 原生新建的（没有 source）先排：它们是「我的请求」，不是哪份文档的投影；
  // 每条按自己的 `folder` 路径插进原生树（新请求在 TUI 里可以创建嵌套目录）。
  let native_roots : Array[NativeTreeNode] = []
  for native in natives {
    if native.source is None {
      insert_native_item(native_roots, native.folder, native)
    }
  }
  for item in native_nodes_to_items(native_roots) {
    items.push(item)
  }
  let refs : Map[String, @workspace.SourceRef] = Map([])
  for source in ws.sources {
    if !refs.contains(source.source) {
      refs.set(source.source, source)
    }
  }
  // 源顺序跟 ws.sources 一致（导入的时间顺序），没有存活请求的源（全删了）跳过
  let seen : Array[String] = []
  let sources : Array[String] = []
  for source in ws.sources {
    if !sources.contains(source.source) {
      sources.push(source.source)
    }
  }
  for native in natives {
    match native.source {
      Some(source) if !sources.contains(source) => sources.push(source)
      _ => ()
    }
  }
  for source in sources {
    let children : Array[@collection.Item] = []
    let mut live_requests = 0
    match refs.get(source) {
      Some(source_ref) if !source_ref.tree.is_empty() => {
        let (tree_items, found) = source_tree_items(
          source_ref.tree,
          native_by_id,
          seen,
        )
        for item in tree_items {
          children.push(item)
        }
        live_requests += found
      }
      _ => ()
    }
    // 老工作区没有 `tree`：按 `ids` 原来的导入顺序平铺；新工作区也顺手兜底
    // `tree` 里没记到但 `ids` 里还挂着的请求。
    match refs.get(source) {
      Some(source_ref) =>
        for id in source_ref.ids {
          match native_by_id.get(id) {
            Some(native) =>
              match native.source {
                Some(owner) if owner == source && !seen.contains(id) => {
                  seen.push(id)
                  children.push(native_item(native))
                  live_requests += 1
                }
                _ => ()
              }
            None => ()
          }
        }
      None => ()
    }
    // 兜底：请求文件里 `source` 还在、但 `tree` / `ids` 都没记到的
    //（手工拷进来的文件）。
    for native in natives {
      match native.source {
        Some(owner) if owner == source && !seen.contains(native.id) => {
          seen.push(native.id)
          children.push(native_item(native))
          live_requests += 1
        }
        _ => ()
      }
    }
    if live_requests == 0 {
      continue
    }
    // 工作区只有一个根：导入源的内容直接并进同一棵树，不再套源文件名节点
    for child in children {
      merge_workspace_item(items, child)
    }
  }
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
/// 把一个节点合并进工作区树：文件夹同名则递归合并子节点，请求直接追加。
/// 工作区只有一个根，所以多个导入源 / 原生目录共用同一套层级。
fn merge_workspace_item(
  items : Array[@collection.Item],
  incoming : @collection.Item,
) -> Unit {
  if incoming.is_folder() {
    match find_workspace_folder(items, incoming.name) {
      Some(existing) =>
        for child in incoming.items {
          merge_workspace_item(existing.items, child)
        }
      None => items.push(incoming)
    }
  } else {
    items.push(incoming)
  }
}

///|
fn find_workspace_folder(
  items : Array[@collection.Item],
  name : String,
) -> @collection.Item? {
  for item in items {
    if item.is_folder() && item.name == name {
      return Some(item)
    }
  }
  None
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

///|
/// 把导入源保存的目录树还原成 collection 的 Item 树：文件夹（包括空文件夹）
/// 原样保留，请求叶子按 `request_id` 找回最新的原生请求。
fn source_tree_items(
  nodes : Array[@workspace.SourceTreeNode],
  native_by_id : Map[String, @workspace.NativeRequest],
  seen : Array[String],
) -> (Array[@collection.Item], Int32) {
  let items : Array[@collection.Item] = []
  let mut live_requests = 0
  for node in nodes {
    match node.request_id {
      Some(id) =>
        match native_by_id.get(id) {
          Some(native) if !seen.contains(id) => {
            seen.push(id)
            items.push(native_item(native))
            live_requests += 1
          }
          _ => ()
        }
      None => {
        let (children, found) = source_tree_items(
          node.items,
          native_by_id,
          seen,
        )
        items.push(
          @collection.Item::new_folder(node.name, children).with_extra_field(
            @collection.native_item_marker,
            Json::boolean(true),
          ),
        )
        live_requests += found
      }
    }
  }
  (items, live_requests)
}

///|
/// 原生请求文件夹树的可变构造节点（只在构造 Collection 时用）。
priv enum NativeTreeNode {
  NativeFolder(String, Array[NativeTreeNode])
  NativeLeaf(@workspace.NativeRequest)
}

///|
fn find_native_folder(
  nodes : Array[NativeTreeNode],
  name : String,
) -> Array[NativeTreeNode]? {
  for node in nodes {
    match node {
      NativeFolder(existing, children) if existing == name =>
        return Some(children)
      _ => ()
    }
  }
  None
}

///|
/// 按 `folder` 路径把一条原生请求插进树：路径里缺少的文件夹按出现顺序建出来，
/// 同名文件夹复用；请求叶子追加到目标目录末尾。
fn insert_native_item(
  nodes : Array[NativeTreeNode],
  folder : Array[String],
  native : @workspace.NativeRequest,
) -> Unit {
  if folder.is_empty() {
    nodes.push(NativeLeaf(native))
    return
  }
  let name = folder[0]
  let target = match find_native_folder(nodes, name) {
    Some(children) => children
    None => {
      let children : Array[NativeTreeNode] = []
      nodes.push(NativeFolder(name, children))
      children
    }
  }
  let rest : Array[String] = []
  for i = 1; i < folder.length(); i = i + 1 {
    rest.push(folder[i])
  }
  insert_native_item(target, rest, native)
}

///|
/// 原生文件夹树 → collection Item 树（文件夹带工作区标记）。
fn native_nodes_to_items(
  nodes : Array[NativeTreeNode],
) -> Array[@collection.Item] {
  let items : Array[@collection.Item] = []
  for node in nodes {
    match node {
      NativeLeaf(native) => items.push(native_item(native))
      NativeFolder(name, children) =>
        items.push(
          @collection.Item::new_folder(name, native_nodes_to_items(children)).with_extra_field(
            @collection.native_item_marker,
            Json::boolean(true),
          ),
        )
    }
  }
  items
}
