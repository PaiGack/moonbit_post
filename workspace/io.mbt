///|
/// 文件读写：读 JSON 带大小 / 深度 / 普通文件校验；写 JSON 走临时文件 +
/// rename 原子替换，覆盖前把上一份有效文件轮转备份到 `.mpost/backups/`。
/// 所有 IO 错误折成 `WorkspaceError`，不 panic。

///|

///|
/// 读文件前的边界检查：必须是普通文件，大小不超过 `max_bytes`。
async fn check_readable_file(
  path : String,
  max_bytes : Int64,
) -> Int64 raise WorkspaceError {
  let kind = @fs.kind(path, follow_symlink=false) catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  if kind != Regular {
    raise ReadFailed(path~, message="not a regular file")
  }
  let size = @fs.file_size(path) catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  if size > max_bytes {
    raise LimitExceeded(
      path~,
      message="file is " +
        size.to_string() +
        " bytes (limit " +
        max_bytes.to_string() +
        ")",
    )
  }
  size
}

///|
async fn read_text_file_limited(
  path : String,
  max_bytes : Int64,
) -> String raise WorkspaceError {
  ignore(check_readable_file(path, max_bytes))
  @fs.read_file(path).text() catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
}

///|
/// 文本层面的 JSON 嵌套深度预检：只数字符串以外的 `{` / `[`，超过 `limit` 直接报错。
/// core/json 的 `@json.parse` 不接受深度参数（默认不拦），不能把上限交给它。
fn json_nesting_exceeded(text : String, limit : Int32) -> Bool {
  let mut depth = 0
  let mut in_string = false
  let mut escaped = false
  for ch in text {
    if in_string {
      if escaped {
        escaped = false
      } else if ch == '\\' {
        escaped = true
      } else if ch == '"' {
        in_string = false
      }
    } else if ch == '"' {
      in_string = true
    } else if ch == '{' || ch == '[' {
      depth = depth + 1
      if depth > limit {
        return true
      }
    } else if (ch == '}' || ch == ']') && depth > 0 {
      depth = depth - 1
    }
  }
  false
}

///|
/// 读一份 JSON 文件。读不了 → `ReadFailed`，超限 → `LimitExceeded`，
/// 不是合法 JSON / 嵌套太深 → `InvalidJson`。
async fn read_json_file_limited(
  path : String,
  max_bytes : Int64,
) -> Json raise WorkspaceError {
  let text = read_text_file_limited(path, max_bytes)
  if json_nesting_exceeded(text, max_json_depth) {
    raise InvalidJson(
      path~,
      message="json nesting depth exceeds " + max_json_depth.to_string(),
    )
  }
  @json.parse(text[:]) catch {
    err => raise InvalidJson(path~, message=err.to_string())
  }
}

///|
fn backup_name_for(path : String) -> String {
  let p : @path.Path = Path(path)
  let base = p.basename().to_owned()
  if base == "workspace.json" || base == "cookies.json" {
    return base
  }
  let parent = @path.Path::dirname(p)
  let parent_name = parent.basename().to_owned()
  "\{parent_name}__\{base}"
}

///|
async fn path_exists(path : String) -> Bool noraise {
  try @fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
}

///|
/// 覆盖前把现有文件轮转备份到 `.mpost/backups/<name>.1..5`。
async fn backup_existing_file(
  root : String,
  path : String,
) -> Unit raise WorkspaceError {
  if !path_exists(path) {
    return
  }
  // 覆盖前备份前先校验：只读普通文件（不跟随符号链接）且不超过通用快照上限，
  // 避免被外部替换成巨大文件 / FIFO / 符号链接时把无关数据读进内存或备份目录。
  ignore(check_readable_file(path, max_snapshot_bytes))
  ensure_dir(backups_dir(root))
  let base = backup_name_for(path)
  let dir = backups_dir(root)
  let mut i = backup_keep - 1
  while i >= 1 {
    let src = join_path(dir, base + "." + i.to_string())
    let dst = join_path(dir, base + "." + (i + 1).to_string())
    if path_exists(src) {
      @fs.rename(src, dst, replace=true) catch {
        err => raise WriteFailed(path=dst, message=err.to_string())
      }
    }
    i = i - 1
  }
  let dst = join_path(dir, base + ".1")
  let data = @fs.read_file(path) catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  let n : UInt64 = @random.uint64()
  let tmp = dst + ".tmp-" + n.to_string(radix=16)
  @fs.write_file(tmp, data) catch {
    err => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      raise WriteFailed(path=dst, message=err.to_string())
    }
  }
  @fs.rename(tmp, dst, replace=true) catch {
    err => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      raise WriteFailed(path=dst, message=err.to_string())
    }
  }
}

///|
/// 写文本：同目录临时文件 + rename(replace) 原子替换；目录按需建。
async fn write_text_file_atomic(
  root : String,
  path : String,
  text : String,
  backup~ : Bool = true,
) -> Unit raise WorkspaceError {
  let parent = @path.Path::dirname(path).to_string()
  ensure_dir(parent)
  if backup {
    backup_existing_file(root, path)
  }
  let n : UInt64 = @random.uint64()
  let tmp = path + ".tmp-" + n.to_string(radix=16)
  @fs.write_file(tmp, text) catch {
    err => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      raise WriteFailed(path~, message=err.to_string())
    }
  }
  @fs.rename(tmp, path, replace=true) catch {
    err => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      raise WriteFailed(path~, message=err.to_string())
    }
  }
}

///|
/// 写一份 JSON 文件（缩进 2、末尾换行，方便 diff）。
async fn write_json_file(
  root : String,
  path : String,
  json : Json,
) -> Unit raise WorkspaceError {
  let text = json.stringify(indent=2) + "\n"
  write_text_file_atomic(root, path, text)
}

///|
/// 严格校验工作区结构后再写盘（名字长度 / 树限额 / 源数量）。
fn validate_workspace(
  ws : Workspace,
  path : String,
) -> Unit raise WorkspaceError {
  check_name_limit(ws.name, path, "workspace name")
  if ws.sources.length() > max_sources {
    raise LimitExceeded(
      path~,
      message="source count exceeds " + max_sources.to_string(),
    )
  }
  for source in ws.sources {
    check_name_limit(source.source, path, "source path")
    if source.bindings.length() > max_tree_nodes {
      raise LimitExceeded(
        path~,
        message="source binding count exceeds " + max_tree_nodes.to_string(),
      )
    }
    for binding in source.bindings {
      check_source_key_limit(binding.key, path)
    }
  }
  validate_tree(ws.tree, path)
}

///|
/// 计算现有文件的 sha256；仅在文件确实不存在（ENOENT）时返回 `None`。
/// 若路径被替换成符号链接 / FIFO / 目录等非常规文件，报 `Conflict`；
/// 读取出错时向上抛出 `ReadFailed`，不静默跳过冲突检测。
async fn file_sha256_opt_limited(
  path : String,
  max_bytes : Int64,
  label : String,
) -> String? raise WorkspaceError {
  let kind = @fs.kind(path, follow_symlink=false) catch {
    @os_error.OSError(_) as err if err.is_ENOENT() => return None
    err => raise ReadFailed(path~, message=err.to_string())
  }
  if kind != Regular {
    raise Conflict(path~, message=label + " is not a regular file")
  }
  let size = @fs.file_size(path) catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  if size > max_bytes {
    // 外部把文件换成超大文件：当作已变更（哨兵值不会等于任何 sha256），
    // 触发 Conflict，避免把整个大文件读进内存算 hash。
    return Some("<too-large>")
  }
  let text = @fs.read_file(path).text() catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  Some(sha256_hex(@utf8.encode(text)))
}

///|
/// 检查与 `sync_state["hash"]` 相比磁盘文件是否被外部修改或删除。
async fn check_file_conflict(
  path : String,
  sync_state : Map[String, String],
  max_bytes : Int64,
  label : String,
) -> Unit raise WorkspaceError {
  match sync_state.get("hash") {
    Some(prev) => {
      let current = file_sha256_opt_limited(path, max_bytes, label)
      match current {
        Some(cur) if cur != prev =>
          raise Conflict(
            path~,
            message=label + " changed on disk since it was loaded",
          )
        None =>
          raise Conflict(
            path~,
            message=label + " was removed on disk since it was loaded",
          )
        _ => ()
      }
    }
    None => ()
  }
}

///|
/// workspace.json / 备份文件文本 → Workspace（检查嵌套深度 + 严格解码）。
fn parse_workspace_text(
  text : String,
  path : String,
) -> Workspace raise WorkspaceError {
  if json_nesting_exceeded(text, max_json_depth) {
    raise InvalidJson(
      path~,
      message="json nesting depth exceeds " + max_json_depth.to_string(),
    )
  }
  let json = @json.parse(text[:]) catch {
    err => raise InvalidJson(path~, message=err.to_string())
  }
  Workspace::from_json(json, path)
}

///|
/// 从指定路径读 workspace 文件并记录文件 hash（恢复备份也复用）。
async fn load_workspace_file(path : String) -> Workspace raise WorkspaceError {
  let text = read_text_file_limited(path, max_workspace_bytes)
  let ws = parse_workspace_text(text, path)
  ws.sync_state.set("hash", sha256_hex(@utf8.encode(text)))
  ws
}

///|
/// 读 `<ws>/.mpost/workspace.json`：坏 JSON / 结构不对抛 `InvalidJson`。
pub async fn load_workspace(root : String) -> Workspace raise WorkspaceError {
  load_workspace_file(workspace_json_path(root))
}

///|
/// 写 `<ws>/.mpost/workspace.json`（目录不存在会建出来）。加载后磁盘文件若被
/// 外部改动，按 `Conflict` 拒绝覆盖；覆盖前自动备份上一份有效文件。
pub async fn save_workspace(
  root : String,
  ws : Workspace,
) -> Unit raise WorkspaceError {
  ensure_layout(root)
  let path = workspace_json_path(root)
  validate_workspace(ws, path)
  check_file_conflict(
    path,
    ws.sync_state,
    max_workspace_bytes,
    "workspace.json",
  )
  let text = ws.to_json().stringify(indent=2) + "\n"
  write_text_file_atomic(root, path, text)
  ws.sync_state.set("hash", sha256_hex(@utf8.encode(text)))
}

///|
/// 打开工作区：有 `workspace.json` 就直接读，没有就在这份目录上建一个空工作区
/// （`.mpost/` + 三个子目录 + 一份默认 `workspace.json`）。幂等。
pub async fn ensure_workspace(
  root : String,
  name~ : String = "",
) -> Workspace raise WorkspaceError {
  let path = workspace_json_path(root)
  if path_exists(path) {
    return load_workspace(root)
  }
  let ws = Workspace::new(name)
  save_workspace(root, ws)
  ws
}
