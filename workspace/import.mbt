///|
/// 导入快照与缓存引用（#38）。
///
/// 一次导入落三样东西：
///
/// ```
/// <ws>/.mpost/imports/<sha256>.json   原文快照 + 规范化后的 collection（可读、可 diff）
/// <ws>/.mpost/requests/<id>.json      每条请求一个文件，`source` 指回导入源
/// <ws>/.mpost/workspace.json          `sources[].{source, hash, imported_at, ids}`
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
  write_json_file(import_snapshot_path(root, snap.hash), snap.to_json())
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
  let json = read_json_file(path)
  match ImportSnapshot::from_json(json) {
    Some(snap) => snap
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
/// 导入（或重导）一个源：写快照、按 collection 重建 `requests/<id>.json`、
/// 把 `workspace.json` 的 `sources` 换成新引用（旧 id 的文件删掉，不留孤儿）。
///
/// 同源同 hash 且快照还在 → 什么都不写，直接把当前 `Workspace` 返回（幂等）。
pub async fn import_source(
  root : String,
  source : String,
  text : String,
  collection : @collection.Collection,
) -> Workspace raise WorkspaceError {
  let ws = ensure_workspace(root)
  let hash = sha256_hex(@utf8.encode(text))
  let unchanged = ws.sources.any(fn(s) { s.source == source && s.hash == hash })
  if unchanged && snapshot_opt(root, hash) is Some(_) {
    return ws
  }
  let snap = ImportSnapshot::new(source, text, collection, now_ms())
  save_snapshot(root, snap)
  let ids : Array[String] = []
  let tree : Array[SourceTreeNode] = []
  import_collection_items(root, source, collection.items, ids, tree)
  let next = SourceRef::new(source, hash, snap.imported_at, ids).with_tree(tree)
  let sources : Array[SourceRef] = []
  let stale : Array[String] = []
  let mut replaced = false
  for existing in ws.sources {
    if existing.source == source {
      if !replaced {
        sources.push(next)
        replaced = true
      }
      for id in existing.ids {
        stale.push(id)
      }
    } else {
      sources.push(existing)
    }
  }
  if !replaced {
    sources.push(next)
  }
  save_workspace(root, ws.with_sources(sources))
  // 旧的请求文件：先写新的再删旧的，中途失败也不至于整组丢
  for id in stale {
    remove_request(root, id) catch {
      _ => ()
    }
  }
  ws.with_sources(sources)
}

///|
/// 按 collection 原始层级落盘：叶子请求写 `requests/<id>.json`，同时把
/// 文件夹树记进 `SourceRef.tree`（空文件夹也保留），供工作区侧栏重建。
async fn import_collection_items(
  root : String,
  source : String,
  items : Array[@collection.Item],
  ids : Array[String],
  tree : Array[SourceTreeNode],
) -> Unit raise WorkspaceError {
  for item in items {
    match item.request {
      Some(request) => {
        let id = new_id()
        let native = NativeRequest::new(id, item.name, request)
          .with_assertions(@collection.test_script_lines(item.extra))
          .with_source(source)
        save_request(root, native)
        ids.push(id)
        tree.push(SourceTreeNode::request(item.name, id))
      }
      None => {
        let children : Array[SourceTreeNode] = []
        import_collection_items(root, source, item.items, ids, children)
        tree.push(SourceTreeNode::folder(item.name, children))
      }
    }
  }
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
  /// 源文件在但解析失败，保留旧缓存
  failed : Array[(String, String)]
}

///|
pub fn SyncReport::new() -> SyncReport {
  { cached: [], reimported: [], missing: [], failed: [], }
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
/// - hash 变了（或快照丢了）→ 重导：`ImportParser` 解析 → 换快照 + 重建 requests
/// - 解析失败 → 保留旧缓存，记 `failed`
/// - 源文件没了 → 只记 `missing`，快照与既有请求照旧可用，工作区不瘫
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
    let path = resolve_source_path(root, existing.source)
    let text : String? = try Some(@fs.read_file(path).text()) catch {
      _ => None
    } noraise {
      t => t
    }
    match text {
      None => {
        report.missing.push(existing.source)
        if snapshot_opt(root, existing.hash) is None {
          report.failed.push((existing.source, "no usable snapshot"))
        }
      }
      Some(text) => {
        let hash = sha256_hex(@utf8.encode(text))
        if hash == existing.hash && snapshot_opt(root, hash) is Some(_) {
          report.cached.push(existing.source)
        } else {
          match parser(text) {
            Ok(collection) => {
              ignore(import_source(root, existing.source, text, collection))
              report.reimported.push(existing.source)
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
/// 源路径相对工作区根解释；已经是绝对路径就用原样。
fn resolve_source_path(root : String, source : String) -> String {
  let raw : @path.Path = source
  if raw.is_absolute() {
    return raw.to_string()
  }
  join_path(root, source)
}
