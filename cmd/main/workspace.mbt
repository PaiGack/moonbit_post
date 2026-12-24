///|
/// 工作区入口（#39）：`mpost` 无参启动，以及 `mpost <file>` 顺手把导入源写进工作区缓存。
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
/// TUI 自己工作区化（根节点 / `n` `d` `i`）是 #40 的事。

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
/// 打开工作区：`workspace.json` 有就读，没有就建一个空工作区；同时给出
/// 一份可喂给 TUI 的 `Collection`（工作区里的原生请求 + 变量）。
async fn open_workspace_at(
  root : String,
) -> (@workspace.Workspace, @collection.Collection) raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let collection = collection_of_workspace(root, ws)
  (ws, collection)
}

///|
/// 把工作区里的原生请求排成一棵树交给 TUI。
///
/// 顺序按 id 排（`list_request_ids` 是排序过的，输出稳定）；坏掉的请求文件跳过并
/// 在 stderr 留一行 warning，不因为一条坏文件把整个工作区打不开。
async fn collection_of_workspace(
  root : String,
  ws : @workspace.Workspace,
) -> @collection.Collection raise @workspace.WorkspaceError {
  let ids = @workspace.list_request_ids(root)
  let items : Array[@collection.Item] = []
  for id in ids {
    match load_request_quietly(root, id) {
      Some(request) =>
        items.push(@collection.Item::new(request.name, Some(request.request)))
      None => ()
    }
  }
  let title = if ws.name != "" {
    ws.name
  } else {
    @path.Path(root).basename().to_owned()
  }
  @collection.Collection::new(title, items, ws.variables, ws.to_json())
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
/// `mpost <file>` 的顺手缓存：把一次性导入的源写进工作区，下次无参启动就能看见。
///
/// 缓存是**尽力而为**的：工作区建不出来、写不进去都只在 stderr 留一行 warning，
/// 不改这次 TUI 的退出码（一次性入口的主线是「打开这份文件」）。
async fn cache_import(
  source : String,
  text : String,
  collection : @collection.Collection,
) -> Unit {
  let root = match resolve_workspace_root() {
    Ok(root) => root
    Err(message) => {
      eprintln("warning: " + message)
      return
    }
  }
  cache_import_at(root, source, text, collection) catch {
    err => eprintln("warning: " + @workspace.error_text(err))
  }
}

///|
/// 落盘：原文快照 `imports/<hash>.json` + 每条请求一个 `requests/<id>.json` +
/// `workspace.json` 的 `sources` 引用。
///
/// 同一个源、同一个 hash 已经在 `sources` 里 → 什么都不写；hash 变了就重导，
/// 旧 id 的请求文件顺手删掉，别留孤儿。
async fn cache_import_at(
  root : String,
  source : String,
  text : String,
  collection : @collection.Collection,
) -> Unit raise @workspace.WorkspaceError {
  let ws = @workspace.ensure_workspace(root)
  let hash = @workspace.sha256_hex(@utf8.encode(text))
  for existing in ws.sources {
    if existing.source == source && existing.hash == hash {
      return
    }
  }
  let imported_at = @env.now().reinterpret_as_int64()
  let ids : Array[String] = []
  for item in collection.request_items() {
    guard item.request is Some(request) else { continue }
    let id = @workspace.new_id()
    let native = @workspace.NativeRequest::new(id, item.name, request)
      .with_assertions(@collection.test_script_lines(item.extra))
      .with_source(source)
    @workspace.save_request(root, native)
    ids.push(id)
  }
  // 同一个源的旧缓存：换掉 `sources` 里那条，旧 id 的文件删掉
  let stale : Array[String] = []
  let sources : Array[@workspace.SourceRef] = []
  let next = @workspace.SourceRef::new(source, hash, imported_at, ids)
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
  save_snapshot(root, source, hash, imported_at, text)
  for id in stale {
    @workspace.remove_request(root, id) catch {
      _ => ()
    }
  }
  @workspace.save_workspace(root, ws.with_sources(sources))
}

///|
/// 导入源原文快照：`imports/<hash>.json`。可读、可 diff 的 JSON，不是二进制。
/// 写不进去只打 warning：快照是缓存，丢了不该让主流程失败。
async fn save_snapshot(
  root : String,
  source : String,
  hash : String,
  imported_at : Int64,
  text : String,
) -> Unit noraise {
  let dir = @workspace.imports_dir(root)
  let path = @workspace.import_snapshot_path(root, hash)
  let json : Json = {
    "source": Json::string(source),
    "hash": Json::string(hash),
    "imported_at": Json::number(imported_at.to_double()),
    "text": Json::string(text),
  }
  try {
    @async_fs.mkdir(dir, recursive=true, allow_exist=true)
    @async_fs.write_file(path, json.stringify(indent=2) + "\n")
  } catch {
    err => warn_snapshot(path~, message=err.to_string())
  }
}

///|
fn warn_snapshot(path~ : String, message~ : String) -> Unit {
  eprintln("warning: cannot write " + path + ": " + message)
}
