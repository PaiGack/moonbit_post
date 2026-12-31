///|
/// 导入快照与缓存引用（#38）。
///
/// 一次导入落三样东西：
///
/// ```
/// <ws>/.mpost/imports/<sha256>.json   原文快照 + 规范化后的 collection（可读、可 diff）
/// <ws>/.mpost/requests/<id>.json      每条请求一个文件，`source` 指回导入源
/// <ws>/.mpost/workspace.json          `sources[].{source, hash, imported_at, bindings, removed}`
/// ```
///
/// `hash` 是原文的 sha256：**原文变了就重导**的唯一判据。启动时的
/// `sync_sources` 拿磁盘原文算 hash —— 没变直接信快照（YAML / OpenAPI 打起来不便宜），
/// 变了重导并换快照，源文件没了只报一条 warning、走快照继续。
///
/// 解析（文本 → `Collection`）由调用方注入：`workspace` 只依赖 `collection`，
/// 不认识 OpenAPI / YAML，认文档格式是入口层（`cmd/mpost`）的活。

///|
/// 一份导入快照：源路径、原文 hash、导入时间、原文、规范化后的 collection。
pub struct ImportSnapshot {
  source : String
  hash : String
  imported_at : Int64
  text : String
  collection : Json
}

///|
/// 用原文与解析结果造快照：`hash` 由原文现算，`collection` 存规范化写的 JSON
/// （`Collection::to_json`，与 `parse_collection` 往返一致）。
pub fn ImportSnapshot::new(
  source : String,
  text : String,
  collection : @collection.Collection,
  imported_at : Int64,
) -> ImportSnapshot {
  {
    source,
    hash: sha256_hex(@utf8.encode(text)),
    imported_at,
    text,
    collection: collection.to_json(),
  }
}

///|
pub fn ImportSnapshot::to_json(self : ImportSnapshot) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("source", Json::string(self.source))
  m.set("hash", Json::string(self.hash))
  m.set("imported_at", Json::number(self.imported_at.to_double()))
  m.set("text", Json::string(self.text))
  m.set("collection", self.collection)
  Json::object(m)
}

///|
/// JSON → `ImportSnapshot`。缺 `hash` 或缺 `text` 算坏快照，返回 `None`。
pub fn ImportSnapshot::from_json(json : Json) -> ImportSnapshot? {
  let m = match json {
    Object(m) => m
    _ => return None
  }
  let hash = match field_text(m, "hash") {
    Some(hash) => hash
    None => return None
  }
  match field_text(m, "text") {
    None => return None
    Some(text) =>
      Some({
        source: text_or(m, "source", ""),
        hash,
        imported_at: int64_or(m, "imported_at", 0L),
        text,
        collection: match m.get("collection") {
          Some(c) => c
          None => Json::object(Map([]))
        },
      })
  }
}

///|
fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
/// 写一份快照到 `imports/<hash>.json`（目录按需建）。
pub async fn save_snapshot(
  root : String,
  snap : ImportSnapshot,
) -> Unit raise WorkspaceError {
  check_id(snap.hash)
  ensure_dir(imports_dir(root))
  write_json_file(root, import_snapshot_path(root, snap.hash), snap.to_json())
}

///|
/// 读一份快照。`hash` 不合法（想路径穿越）抛 `InvalidId`；
/// 文件不在 / 坏 json 都是 `WorkspaceError`。
pub async fn load_snapshot(
  root : String,
  hash : String,
) -> ImportSnapshot raise WorkspaceError {
  check_id(hash)
  let path = import_snapshot_path(root, hash)
  let json = read_json_file_limited(path, max_snapshot_bytes)
  match ImportSnapshot::from_json(json) {
    Some(snap) =>
      if snap.hash != hash {
        raise InvalidJson(
          path~,
          message="snapshot hash does not match file name",
        )
      } else {
        snap
      }
    None => raise InvalidJson(path~, message="not an import snapshot")
  }
}

///|
/// 读快照，读不了（不在 / 坏 json / 结构不对）返回 `None`。
/// 「快照还能用吗」都过这一道 —— 坏掉的快照当作没有，触发重导。
async fn snapshot_opt(root : String, hash : String) -> ImportSnapshot? noraise {
  if !is_valid_id(hash) {
    return None
  }
  try Some(load_snapshot(root, hash)) catch {
    _ => None
  } noraise {
    snap => snap
  }
}

///|
/// 读一份快照里记下的 collection 变量（快照的 `collection.variable` 段）。
/// 快照不在 / 坏掉给空数组 —— 变量只是「顺手补进作用域」，读不到不该把工作区打死。
pub async fn snapshot_variables(
  root : String,
  hash : String,
) -> Array[@collection.Variable] noraise {
  let snap = match snapshot_opt(root, hash) {
    Some(snap) => snap
    None => return []
  }
  let out : Array[@collection.Variable] = []
  match snap.collection {
    Object(m) =>
      match m.get("variable") {
        Some(Array(items)) =>
          for item in items {
            match @collection.variable_from_json(item) {
              Some(variable) => out.push(variable)
              None => ()
            }
          }
        _ => ()
      }
    _ => ()
  }
  out
}

///|
/// 导入源重导时的上下文：引用工作区树的节点表，边遍历边追加新节点，
/// 并把每个来源项键绑定到节点 id。
priv struct ImportContext {
  root : String
  source : String
  tree : Array[WorkspaceNode]
  key_map : Map[String, String]
  old_bindings : Map[String, String]
  removed : Map[String, Unit]
  out_bindings : Array[SourceBinding]
  present : Map[String, Unit]
  folder_children : Map[String, Array[WorkspaceNode]]
  node_by_id : Map[String, WorkspaceNode]
  all_ids : Map[String, Unit]
  pending_writes : Array[(NativeRequest, Bool)]
}

///|
fn index_workspace_tree_into(
  nodes : Array[WorkspaceNode],
  folder_children : Map[String, Array[WorkspaceNode]],
  node_by_id : Map[String, WorkspaceNode],
  all_ids : Map[String, Unit],
) -> Unit {
  for node in nodes {
    let id = node.node_id()
    all_ids.set(id, ())
    node_by_id.set(id, node)
    if node.is_folder() {
      folder_children.set(id, node.children)
      index_workspace_tree_into(
        node.children,
        folder_children,
        node_by_id,
        all_ids,
      )
    }
  }
}

///|
fn import_add_child(
  ctx : ImportContext,
  parent_id : String?,
  node : WorkspaceNode,
) -> Unit raise WorkspaceError {
  match parent_id {
    None => ctx.tree.push(node)
    Some(id) =>
      match ctx.folder_children.get(id) {
        Some(children) => children.push(node)
        None =>
          raise InvalidTree(
            path="workspace.json",
            message="folder not found: " + id,
          )
      }
  }
}

///|
fn import_new_request_id(ctx : ImportContext) -> String {
  let mut id = new_id()
  while ctx.all_ids.contains(id) {
    id = new_id()
  }
  ctx.all_ids.set(id, ())
  id
}

///|
fn import_new_folder_id(ctx : ImportContext) -> String {
  let mut id = new_dir_id()
  while ctx.all_ids.contains(id) {
    id = new_dir_id()
  }
  ctx.all_ids.set(id, ())
  id
}

///|
fn merge_imported_request(
  existing : NativeRequest,
  item_name : String,
  source_request : @collection.Request,
  assertions : Array[String],
  source : String,
  key : String,
) -> NativeRequest {
  let extra = source_request.extra.copy()
  for k, v in existing.request.extra {
    if !extra.contains(k) {
      extra.set(k, v)
    }
  }
  let request = source_request.with_extra_fields(extra)
  {
    ..existing,
    name: item_name,
    request,
    assertions,
    source: Some(source),
    source_key: Some(key),
  }
}

///|
async fn import_collection_items(
  ctx : ImportContext,
  items : Array[@collection.Item],
  index_prefix : String,
  parent_id : String?,
) -> Unit raise WorkspaceError {
  for i, item in items {
    let ordinal = i + 1
    let index = index_prefix + "/" + ordinal.to_string()
    let key = match ctx.key_map.get(index) {
      Some(key) => key
      None =>
        raise InvalidTree(
          path="workspace.json",
          message="missing source key at " + index,
        )
    }
    check_source_key_limit(key, "workspace.json")
    if ctx.removed.contains(key) {
      continue
    }
    ctx.present.set(key, ())
    check_name_limit(item.name, "workspace.json", "request name")
    match item.request {
      Some(request) => {
        let bound_id = match ctx.old_bindings.get(key) {
          Some(node_id) =>
            match ctx.node_by_id.get(node_id) {
              Some(node) if node.is_request() &&
                node.request_id == Some(node_id) => Some(node_id)
              _ => None
            }
          None => None
        }
        let req_id = match bound_id {
          Some(id) => {
            let existing : NativeRequest? = try
              Some(load_request(ctx.root, id))
            catch {
              _ => None
            } noraise {
              r => r
            }
            let (next, is_new) = match existing {
              Some(old) =>
                (
                  merge_imported_request(
                    old,
                    item.name,
                    request,
                    @collection.test_script_lines(item.extra),
                    ctx.source,
                    key,
                  ),
                  false,
                )
              None =>
                (
                  NativeRequest::new(id, item.name, request)
                  .with_assertions(@collection.test_script_lines(item.extra))
                  .with_source(ctx.source)
                  .with_source_key(key),
                  true,
                )
            }
            ctx.pending_writes.push((next, is_new))
            id
          }
          None => {
            let id = import_new_request_id(ctx)
            let native = NativeRequest::new(id, item.name, request)
              .with_assertions(@collection.test_script_lines(item.extra))
              .with_source(ctx.source)
              .with_source_key(key)
            ctx.pending_writes.push((native, true))
            let node = WorkspaceNode::request(id)
            import_add_child(ctx, parent_id, node)
            ctx.node_by_id.set(id, node)
            id
          }
        }
        ctx.out_bindings.push(SourceBinding::new(key, req_id))
      }
      None => {
        let bound_folder = match ctx.old_bindings.get(key) {
          Some(node_id) =>
            match ctx.node_by_id.get(node_id) {
              Some(node) if node.is_folder() => Some(node.id)
              _ => None
            }
          None => None
        }
        let folder_id = match bound_folder {
          Some(id) => id
          None => {
            let id = import_new_folder_id(ctx)
            let children : Array[WorkspaceNode] = []
            let node = WorkspaceNode::folder(id, item.name, children)
            import_add_child(ctx, parent_id, node)
            ctx.folder_children.set(id, children)
            ctx.node_by_id.set(id, node)
            id
          }
        }
        ctx.out_bindings.push(SourceBinding::new(key, folder_id))
        import_collection_items(ctx, item.items, index, Some(folder_id))
      }
    }
  }
}

///|
async fn rollback_import(
  root : String,
  snap_path : String?,
  created_requests : Array[String],
  previous_requests : Array[(String, String)],
) -> Unit noraise {
  for entry in previous_requests {
    let (path, old_text) = entry
    write_text_file_atomic(root, path, old_text, backup=false) catch {
      _ => ()
    }
  }
  for id in created_requests {
    remove_request(root, id) catch {
      _ => ()
    }
  }
  match snap_path {
    Some(path) => @fs.remove(path, allow_missing=true) catch { _ => () }
    None => ()
  }
}

///|
/// 导入（或重导）一个源：写快照、按 collection 与 `source_key` 合并进工作区树、
/// 更新 `sources[]` 绑定。已有节点保留 id 与用户位置；源里消失的项转本地；
/// 用户删除项由 tombstone 跳过。同源同 hash 且快照可用时幂等。
/// 先在内存中收集并校验全部变更，写盘阶段任一步失败则回滚新建快照/请求并恢复旧请求，
/// 避免留下孤儿文件。
pub async fn import_source(
  root : String,
  source : String,
  text : String,
  collection : @collection.Collection,
) -> Workspace raise WorkspaceError {
  let ws = ensure_workspace(root)
  let source_name = normalize_source_for_import(root, source)
  let hash = sha256_hex(@utf8.encode(text))
  let mut existing_ref : SourceRef? = None
  for existing in ws.sources {
    if existing_ref is None &&
      (
        existing.source == source_name ||
        normalize_source_for_import(root, existing.source) == source_name
      ) {
      existing_ref = Some(existing)
    }
  }
  match existing_ref {
    Some(old_ref) if old_ref.hash == hash && snapshot_opt(root, hash) is Some(_) =>
      return ws
    _ => ()
  }
  let snap = ImportSnapshot::new(source_name, text, collection, now_ms())
  let key_ordered = compute_collection_keys(collection.items)
  let key_map = keys_to_map(key_ordered)
  let folder_children : Map[String, Array[WorkspaceNode]] = Map([])
  let node_by_id : Map[String, WorkspaceNode] = Map([])
  let all_ids : Map[String, Unit] = Map([])
  index_workspace_tree_into(ws.tree, folder_children, node_by_id, all_ids)
  let old_bindings : Map[String, String] = Map([])
  let removed_map : Map[String, Unit] = Map([])
  let old_removed : Array[String] = []
  match existing_ref {
    Some(old_ref) => {
      for binding in old_ref.bindings {
        old_bindings.set(binding.key, binding.node_id)
      }
      for key in old_ref.removed {
        removed_map.set(key, ())
        old_removed.push(key)
      }
    }
    None => ()
  }
  let ctx : ImportContext = {
    root,
    source: source_name,
    tree: ws.tree,
    key_map,
    old_bindings,
    removed: removed_map,
    out_bindings: [],
    present: Map([]),
    folder_children,
    node_by_id,
    all_ids,
    pending_writes: [],
  }
  import_collection_items(ctx, collection.items, "", None)
  // 源里消失的项：解除绑定，导入请求转成本地（清 source/source_key），不删文件。
  match existing_ref {
    Some(old_ref) =>
      for binding in old_ref.bindings {
        if ctx.present.contains(binding.key) {
          continue
        }
        match ctx.node_by_id.get(binding.node_id) {
          Some(node) if node.is_request() => {
            let loaded : NativeRequest? = try
              Some(load_request(root, binding.node_id))
            catch {
              _ => None
            } noraise {
              r => r
            }
            match loaded {
              Some(native) =>
                if native.source == Some(source_name) {
                  ctx.pending_writes.push((native.without_source(), false))
                }
              None => ()
            }
          }
          _ => ()
        }
      }
    None => ()
  }
  let next : SourceRef = {
    source: source_name,
    hash,
    imported_at: snap.imported_at,
    bindings: ctx.out_bindings,
    removed: old_removed,
    extra: match existing_ref {
      Some(old_ref) => old_ref.extra
      None => Map([])
    },
  }
  let sources : Array[SourceRef] = []
  let mut replaced = false
  for existing in ws.sources {
    if existing.source == source_name ||
      normalize_source_for_import(root, existing.source) == source_name {
      if !replaced {
        sources.push(next)
        replaced = true
      }
    } else {
      sources.push(existing)
    }
  }
  if !replaced {
    sources.push(next)
  }
  let next_ws = ws.with_sources(sources)
  let ws_path = workspace_json_path(root)
  // 落盘前先校验 workspace.json 结构与冲突，再验证所有待写请求，尽量在无副作用时报错
  validate_workspace(next_ws, ws_path)
  check_file_conflict(
    ws_path,
    next_ws.sync_state,
    max_workspace_bytes,
    "workspace.json",
  )
  for entry in ctx.pending_writes {
    let (native, _) = entry
    let rpath = request_path(root, native.id)
    check_name_limit(native.name, rpath, "request name")
    match native.source_key {
      Some(key) => check_source_key_limit(key, rpath)
      None => ()
    }
  }
  let snap_path = import_snapshot_path(root, snap.hash)
  let snap_existed = path_exists(snap_path)
  let mut created_snap : String? = None
  let created_requests : Array[String] = []
  let previous_requests : Array[(String, String)] = []
  errdefer ignore(
    @core_async.protect_from_cancel(() => {
      rollback_import(root, created_snap, created_requests, previous_requests)
    }) catch {
      _ => ()
    },
  )
  save_snapshot(root, snap)
  if !snap_existed {
    created_snap = Some(snap_path)
  }
  for entry in ctx.pending_writes {
    let (native, is_new) = entry
    let rpath = request_path(root, native.id)
    if is_new {
      let existed = path_exists(rpath)
      if existed {
        let old_text = read_text_file_limited(rpath, max_request_bytes)
        save_request(root, native)
        previous_requests.push((rpath, old_text))
      } else {
        save_request(root, native)
        created_requests.push(native.id)
      }
    } else {
      let old_text = read_text_file_limited(rpath, max_request_bytes)
      save_request(root, native)
      previous_requests.push((rpath, old_text))
    }
  }
  save_workspace(root, next_ws)
  next_ws
}

///|
/// 文本 → `Collection` 的解析器，由调用方注入（`cmd/mpost` 的 `import_text`）。
/// 失败给一句话错误，`workspace` 只负责记下来、继续用旧缓存。
pub type ImportParser = (String) -> Result[@collection.Collection, String]

///|
/// 一次 `sync_sources` 的结果：每个源落在哪一类，`warnings()` 一句话一条。
pub struct SyncReport {
  /// 原文 hash 没变，直接用快照，没重新解析
  cached : Array[String]
  /// 原文变了（或快照丢了），重导过
  reimported : Array[String]
  /// 源文件不在了，走快照继续
  missing : Array[String]
  /// 源文件在但解析失败 / 非法 / 超限，保留旧缓存
  failed : Array[(String, String)]
  /// 指向工作区外的外部源：跳过自动对账，只在显式导入时读取
  external : Array[String]
}

///|
pub fn SyncReport::new() -> SyncReport {
  { cached: [], reimported: [], missing: [], failed: [], external: [], }
}

///|
/// 需要打到 stderr 的 warning（源丢了 / 重导失败）。其余是正常情况，不出声。
pub fn SyncReport::warnings(self : SyncReport) -> Array[String] {
  let out : Array[String] = []
  for source in self.missing {
    out.push(
      "warning: source file not found: " +
      source +
      " (using the cached snapshot)",
    )
  }
  for entry in self.failed {
    let (source, message) = entry
    out.push(
      "warning: cannot re-import " +
      source +
      ": " +
      message +
      " (keeping the cached snapshot)",
    )
  }
  out
}

///|
/// 按 `workspace.json` 的 `sources` 逐个对账（启动时跑一遍）：
///
/// - 读磁盘原文算 hash，没变且快照还在 → 跳过解析（`cached`）
/// - hash 变了（或快照丢了）→ 重导：`ImportParser` 解析 → 换快照 + 按 key 合并
/// - 解析失败 / 非法文件 / 超限 → 保留旧缓存，记 `failed`
/// - 源文件没了 → 只记 `missing`，快照与既有请求照旧可用，工作区不瘫
/// - 工作区外的源 → 跳过（`external`），不自动读取
///
/// 单个源出问题不影响其它源；`WorkspaceError` 只在 `workspace.json` 本身读不了
/// 或写不了时抛。
pub async fn sync_sources(
  root : String,
  parser : ImportParser,
) -> SyncReport raise WorkspaceError {
  let report = SyncReport::new()
  let ws = ensure_workspace(root)
  for existing in ws.sources {
    if is_external_source(root, existing.source) {
      report.external.push(existing.source)
      continue
    }
    let path = resolve_source_path(root, existing.source)
    let text_res = source_file_text(path)
    match text_res {
      Err("missing") => {
        report.missing.push(existing.source)
        if snapshot_opt(root, existing.hash) is None {
          report.failed.push((existing.source, "no usable snapshot"))
        }
      }
      Err(message) => report.failed.push((existing.source, message))
      Ok(text) => {
        let hash = sha256_hex(@utf8.encode(text))
        if hash == existing.hash && snapshot_opt(root, hash) is Some(_) {
          report.cached.push(existing.source)
        } else {
          match parser(text) {
            Ok(collection) =>
              try {
                ignore(import_source(root, existing.source, text, collection))
                report.reimported.push(existing.source)
              } catch {
                err => report.failed.push((existing.source, error_text(err)))
              }
            Err(message) => report.failed.push((existing.source, message))
          }
        }
      }
    }
  }
  report
}

///|
/// 路径字符串统一 `/` 分隔用于边界比较。
fn norm_sep_text(path : String) -> String {
  let out = StringBuilder()
  for ch in path {
    if ch == '\\' {
      out.write_char('/')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 源路径绝对化（相对工作区根拼接后归一化）。
fn path_norm_abs(root : String, source : String) -> String {
  let raw : @path.Path = source
  let joined = if raw.is_absolute() {
    @path.Path::normalize(raw)
  } else {
    @path.Path::normalize(@path.Path::join(Path(root), raw))
  }
  joined.to_string()
}

///|
/// 绝对路径是否在工作区根内（不含根本身）。
fn abs_path_within_root(root : String, abs_path : String) -> Bool {
  let root_text = norm_sep_text(@path.Path::normalize(Path(root)).to_string())
  let path_text = norm_sep_text(abs_path)
  let root_prefix = if root_text.has_suffix("/") {
    root_text
  } else {
    root_text + "/"
  }
  path_text.has_prefix(root_prefix)
}

///|
/// 导入时规范化源路径：工作区内缩成相对路径，工作区外保留绝对路径。
pub fn normalize_source_for_import(root : String, source : String) -> String {
  let abs = path_norm_abs(root, source)
  let root_text = norm_sep_text(@path.Path::normalize(Path(root)).to_string())
  let path_text = norm_sep_text(abs)
  let root_prefix = if root_text.has_suffix("/") {
    root_text
  } else {
    root_text + "/"
  }
  if path_text.has_prefix(root_prefix) &&
    path_text.length() > root_prefix.length() {
    path_text[root_prefix.length():].to_owned()
  } else {
    abs
  }
}

///|
/// 源是否指向工作区外（外部源不参与自动对账）。
pub fn is_external_source(root : String, source : String) -> Bool {
  let abs = path_norm_abs(root, source)
  !abs_path_within_root(root, abs)
}

///|
/// 读源文件前的检查：普通文件、≤ 32MB。错误文本 `missing` 表示缺失，
/// 其它文本表示存在但不可用。
async fn source_file_text(path : String) -> Result[String, String] noraise {
  let kind_res : Result[@fs.FileKind, String] = try
    Ok(@fs.kind(path, follow_symlink=false))
  catch {
    _ => Err("missing")
  } noraise {
    kind => kind
  }
  match kind_res {
    Err(_) => Err("missing")
    Ok(kind) =>
      if kind != Regular {
        Err("not a regular file")
      } else {
        let size_res : Result[Int64, String] = try
          Ok(@fs.file_size(path))
        catch {
          err => Err(err.to_string())
        } noraise {
          size => size
        }
        match size_res {
          Err(message) => Err(message)
          Ok(size) =>
            if size > max_import_source_bytes {
              Err(
                "source file too large (" +
                size.to_string() +
                " bytes, limit " +
                max_import_source_bytes.to_string() +
                ")",
              )
            } else {
              let text_res : Result[String, String] = try
                Ok(@fs.read_file(path).text())
              catch {
                err => Err(err.to_string())
              } noraise {
                text => text
              }
              text_res
            }
        }
      }
  }
}

///|
/// 源路径相对工作区根解释；已经是绝对路径就用原样（归一化）。
fn resolve_source_path(root : String, source : String) -> String {
  path_norm_abs(root, source)
}
