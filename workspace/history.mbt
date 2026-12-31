///|
/// 工作区请求历史的磁盘读写：`<ws>/.mpost/history/<request_id>.json`。
///
/// - 读：缺失 = 空历史无 warning；超 2 MB / 非普通文件 / 语法错误 / 结构不对 =
///   返回空历史 + warning，不影响工作区启动与请求发送；
/// - 写：读现有文件（容错）→ 追加 → 脱敏/裁剪 → 原子覆盖（`backup=false`），
///   写前确认目标不是目录/符号链接；写完成后做一次轻量目录预算与孤儿清理。

///|
priv struct HistoryFileMeta {
  path : String
  request_id : String
  size : Int64
  latest_ms : Int64
  orphan : Bool
}

///|
async fn history_kind_opt(path : String) -> @fs.FileKind? noraise {
  try Some(@fs.kind(path, follow_symlink=false)) catch {
    _ => None
  } noraise {
    kind => kind
  }
}

///|
async fn history_request_exists(
  root : String,
  request_id : String,
) -> Bool noraise {
  let path = request_path(root, request_id) catch { _ => return false }
  match history_kind_opt(path) {
    Some(Regular) => true
    _ => false
  }
}

///|
async fn history_mtime_ms(path : String) -> Int64 noraise {
  let result = @fs.mtime(path, follow_symlink=false) catch { _ => (0L, 0) }
  let (seconds, nanos) = result
  seconds * 1000L + nanos.to_int64() / 1_000_000L
}

///|
/// 读现有历史文件用于追加（容错）：缺失 / 坏文件 / 超 2 MB 当作空历史。
async fn read_history_entries_for_append(
  path : String,
  request_id : String,
) -> Array[@history.HistoryEntry] noraise {
  let entries : Array[@history.HistoryEntry] = []
  match history_kind_opt(path) {
    Some(Regular) => ()
    _ => return entries
  }
  let size = @fs.file_size(path) catch { _ => return entries }
  if size > @history.max_history_read_bytes {
    return entries
  }
  let text = @fs.read_file(path).text() catch { _ => return entries }
  if json_nesting_exceeded(text, max_json_depth) {
    return entries
  }
  try @history.parse_history_text(text, request_id).entries catch {
    _ => entries
  } noraise {
    parsed => parsed
  }
}

///|
/// 加载单个请求的历史。返回 `(entries, warnings)`，不抛异常。
/// 只读取目标文件，不扫描 `history/` 其它文件。
pub async fn load_history(
  root : String,
  request_id : String,
) -> (Array[@history.HistoryEntry], Array[String]) noraise {
  let warnings : Array[String] = []
  let empty : Array[@history.HistoryEntry] = []
  let path = history_path(root, request_id) catch {
    err => {
      warnings.push(error_text(err))
      return (empty, warnings)
    }
  }
  if !path_exists(path) {
    return (empty, warnings)
  }
  let kind = @fs.kind(path, follow_symlink=false) catch {
    err => {
      warnings.push("\{path}: \{err.to_string()}")
      return (empty, warnings)
    }
  }
  if kind != Regular {
    warnings.push("\{path}: not a regular file")
    return (empty, warnings)
  }
  let size = @fs.file_size(path) catch {
    err => {
      warnings.push("\{path}: \{err.to_string()}")
      return (empty, warnings)
    }
  }
  if size > @history.max_history_read_bytes {
    warnings.push(
      "\{path}: history file is \{size} bytes (limit \{@history.max_history_read_bytes})",
    )
    return (empty, warnings)
  }
  let text = @fs.read_file(path).text() catch {
    err => {
      warnings.push("\{path}: \{err.to_string()}")
      return (empty, warnings)
    }
  }
  if json_nesting_exceeded(text, max_json_depth) {
    warnings.push("\{path}: json nesting depth exceeds \{max_json_depth}")
    return (empty, warnings)
  }
  let parsed : @history.HistoryFile? = try
    Some(@history.parse_history_text(text, request_id))
  catch {
    err => {
      warnings.push("\{path}: \{@history.history_error_text(err)}")
      None
    }
  } noraise {
    result => result
  }
  match parsed {
    Some(file) => (file.entries, warnings)
    None => (empty, warnings)
  }
}

///|
/// 加载工作区全部请求的历史（扫描 `history/` 下的合法历史文件），合并为按时间倒序。
/// 坏文件/超限逐文件跳过并记 warning，不抛异常。
pub async fn load_all_history(
  root : String,
) -> (Array[@history.HistoryEntry], Array[String]) noraise {
  let entries : Array[@history.HistoryEntry] = []
  let warnings : Array[String] = []
  for meta in scan_history_files(root) {
    let (items, ws) = load_history(root, meta.request_id)
    for item in items {
      entries.push(item)
    }
    for w in ws {
      warnings.push(w)
    }
  }
  (@history.sort_history_entries_desc(entries), warnings)
}

///|
/// 追加一条历史记录：读现有文件（容错）→ 脱敏/裁剪/稳定倒序 → 原子写回。
/// 写入不使用 `.mpost/backups/` 备份轮转；目标不是普通文件时拒绝覆盖。
pub async fn append_history_entry(
  root : String,
  request_id : String,
  entry : @history.HistoryEntry,
) -> Unit raise WorkspaceError {
  let path = history_path(root, request_id)
  match history_kind_opt(path) {
    None | Some(Regular) => ()
    Some(_) =>
      raise WriteFailed(
        path~,
        message="refusing to overwrite non-regular history file",
      )
  }
  let existing = read_history_entries_for_append(path, request_id)
  let file = @history.build_history_file(request_id, existing, Some(entry), [])
  write_text_file_atomic(root, path, file.to_text(), backup=false)
  // 写入后轻量检查全局预算；清理失败不影响本次写入结果
  ignore(enforce_history_budget(root, Some(path)))
}

///|
/// 删除单个请求的历史文件（请求 / 文件夹删除时调用）。文件缺失算成功；
/// 只删普通文件，不跟随/删除符号链接与目录。
pub async fn remove_history(
  root : String,
  request_id : String,
) -> Unit raise WorkspaceError {
  let path = history_path(root, request_id)
  match history_kind_opt(path) {
    None => ()
    Some(Regular) =>
      @fs.remove(path, allow_missing=true) catch {
        err => raise WriteFailed(path~, message=err.to_string())
      }
    Some(_) =>
      raise WriteFailed(
        path~,
        message="refusing to remove non-regular history file",
      )
  }
}

///|
async fn remove_history_file_if_possible(path : String) -> Bool noraise {
  try {
    @fs.remove(path, allow_missing=true)
    true
  } catch {
    _ => false
  } noraise {
    ok => ok
  }
}

///|
/// 取一个合法历史文件里最新一条记录的时间戳；读不了 / 坏文件 / 空 entries
/// 返回 `None`（由调用方用 mtime 兜底）。读完即释放，不保留条目。
async fn history_latest_entry_timestamp(
  path : String,
  request_id : String,
) -> Int64? noraise {
  let size = @fs.file_size(path) catch { _ => return None }
  if size > @history.max_history_read_bytes {
    return None
  }
  let text = @fs.read_file(path).text() catch { _ => return None }
  if json_nesting_exceeded(text, max_json_depth) {
    return None
  }
  let parsed : @history.HistoryFile? = try
    Some(@history.parse_history_text(text, request_id))
  catch {
    _ => None
  } noraise {
    result => result
  }
  match parsed {
    Some(file) => {
      let mut latest : Int64? = None
      for entry in file.entries {
        match latest {
          None => latest = Some(entry.timestamp_ms)
          Some(current) =>
            if entry.timestamp_ms > current {
              latest = Some(entry.timestamp_ms)
            }
        }
      }
      latest
    }
    None => None
  }
}

///|
/// 扫描 `history/` 下的合法历史文件（只读元数据；不对非普通文件做任何处理）。
async fn scan_history_files(root : String) -> Array[HistoryFileMeta] noraise {
  let metas : Array[HistoryFileMeta] = []
  let dir = history_dir(root)
  let names = @fs.readdir(dir, sort=true) catch { _ => return metas }
  for name in names {
    let request_id = match name.strip_suffix(".json") {
      Some(stem) => stem.to_owned()
      None => continue
    }
    if !is_valid_id(request_id) {
      continue
    }
    let path = history_path(root, request_id) catch { _ => continue }
    match history_kind_opt(path) {
      Some(Regular) => ()
      _ => continue
    }
    let size = @fs.file_size(path) catch { _ => continue }
    let orphan = !history_request_exists(root, request_id)
    let latest_ms = history_mtime_ms(path)
    metas.push({ path, request_id, size, latest_ms, orphan, })
  }
  metas
}

///|
fn history_meta_older_first(a : HistoryFileMeta, b : HistoryFileMeta) -> Int32 {
  if a.latest_ms < b.latest_ms {
    -1
  } else if a.latest_ms > b.latest_ms {
    1
  } else {
    a.request_id.compare(b.request_id)
  }
}

///|
/// 全局预算与孤儿清理：只处理文件名合法且为普通文件的 `<id>.json`；
/// 先清孤儿，再按“最新一条记录时间”从旧到新淘汰直到 ≤500 个且 ≤32 MB。
/// 返回删除的文件数。
async fn enforce_history_budget(
  root : String,
  protect_path : String?,
) -> Int32 noraise {
  let metas = scan_history_files(root)
  let kept : Array[HistoryFileMeta] = []
  let mut removed = 0
  for meta in metas {
    if meta.orphan && protect_path != Some(meta.path) {
      if remove_history_file_if_possible(meta.path) {
        removed = removed + 1
      }
    } else {
      kept.push(meta)
    }
  }
  let mut total_count = kept.length()
  let mut total_bytes : Int64 = 0L
  for meta in kept {
    total_bytes = total_bytes + meta.size
  }
  if total_count <= @history.max_history_files &&
    total_bytes <= @history.max_history_total_bytes {
    return removed
  }
  let timed : Array[HistoryFileMeta] = []
  for meta in kept {
    let latest_ms = match
      history_latest_entry_timestamp(meta.path, meta.request_id) {
      Some(timestamp) => timestamp
      None => meta.latest_ms
    }
    timed.push({ ..meta, latest_ms, })
  }
  timed.sort_by(history_meta_older_first)
  for meta in timed {
    if total_count <= @history.max_history_files &&
      total_bytes <= @history.max_history_total_bytes {
      break
    }
    if protect_path == Some(meta.path) {
      continue
    }
    if remove_history_file_if_possible(meta.path) {
      total_count = total_count - 1
      total_bytes = total_bytes - meta.size
      removed = removed + 1
    }
  }
  removed
}

///|
/// 显式维护入口：清理孤儿历史并把历史目录收敛到全局预算内；
/// 只清理 `history/`，不改动 `workspace.json`。返回删除的文件数。
pub async fn cleanup_orphan_history(root : String) -> Int32 noraise {
  enforce_history_budget(root, None)
}
