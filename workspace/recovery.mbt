///|
/// 损坏工作区的恢复辅助：列出 / 加载备份、抢救重建（降级为顶层请求树）
/// 与重置。都只通过 `.mpost/backups/`、`requests/`、`imports/` 工作，不 panic。

///|
pub async fn list_backups(root : String) -> Array[String] noraise {
  @fs.readdir(backups_dir(root), sort=true) catch {
    _ => []
  }
}

///|
/// 最新一份 `workspace.json` 备份路径（`.1` 为最近一次写入前的备份）。
pub async fn latest_workspace_backup(root : String) -> String? noraise {
  let dir = backups_dir(root)
  for i = 1; i <= backup_keep; i = i + 1 {
    let candidate = join_path(dir, "workspace.json." + i.to_string())
    let exists = try @fs.exists(candidate) catch {
      _ => false
    } noraise {
      ok => ok
    }
    if exists {
      return Some(candidate)
    }
  }
  None
}

///|
/// 只读加载最新备份（不改动当前 `workspace.json`）。
pub async fn load_backup_workspace(
  root : String,
) -> Workspace raise WorkspaceError {
  let path = match latest_workspace_backup(root) {
    Some(path) => path
    None =>
      raise ReadFailed(path=backups_dir(root), message="no backup available")
  }
  let text = read_text_file_limited(path, max_workspace_bytes)
  let json = @json.parse(text[:], max_nesting_depth=max_json_depth) catch {
    err => raise InvalidJson(path~, message=err.to_string())
  }
  let m = strict_object(json, path)
  if !has_number(m, "version") {
    raise InvalidJson(path~, message="missing `version`")
  }
  let version = int_or(m, "version", 0)
  if version == version_current {
    Workspace::from_json(json, path)
  } else if version == version_legacy {
    migrate_v1_workspace(root, json, path)
  } else {
    raise UnsupportedVersion(version~)
  }
}

///|
/// 用最新备份覆盖恢复 `workspace.json`（当前损坏文件会先备份轮转）。
pub async fn restore_backup_workspace(
  root : String,
) -> Workspace raise WorkspaceError {
  let ws = load_backup_workspace(root)
  save_workspace(root, ws)
  ws
}

///|
/// 从 `requests/*.json` 抢救重建工作区：所有有效请求保留为顶层请求节点
/// （文件夹层级与空文件夹降级丢失）；导入请求按 `source` / `source_key`
/// 还原源绑定，但 hash 置为占位值，下次启动对账会重新解析源文件并按 key
/// 合并回原请求 id。
pub async fn salvage_workspace(root : String) -> Workspace raise WorkspaceError {
  let ids = list_request_ids(root)
  let nodes : Array[WorkspaceNode] = []
  let source_bindings : Map[String, Array[SourceBinding]] = Map([])
  let source_order : Array[String] = []
  let placeholder_hash = sha256_hex(@utf8.encode(""))
  for id in ids {
    let loaded : NativeRequest? = try Some(load_request(root, id)) catch {
      _ => None
    } noraise {
      req => req
    }
    match loaded {
      None => ()
      Some(req) => {
        nodes.push(WorkspaceNode::request(id))
        match (req.source, req.source_key) {
          (Some(source), Some(key)) => {
            let bindings = match source_bindings.get(source) {
              Some(existing) => existing
              None => {
                let fresh : Array[SourceBinding] = []
                source_bindings.set(source, fresh)
                source_order.push(source)
                fresh
              }
            }
            bindings.push(SourceBinding::new(key, id))
          }
          _ => ()
        }
      }
    }
  }
  let sources : Array[SourceRef] = []
  for source in source_order {
    let bindings = match source_bindings.get(source) {
      Some(bs) => bs
      None => []
    }
    sources.push({
      source,
      hash: placeholder_hash,
      imported_at: 0L,
      bindings,
      removed: [],
      extra: Map([]),
    })
  }
  {
    version: version_current,
    name: "",
    variables: [],
    sources,
    active_env: None,
    settings: WorkspaceSettings::empty(),
    tree: nodes,
    extra: Map([]),
    sync_state: Map([]),
  }
}

///|
/// 重置工作区为空（会先备份现有 `workspace.json`）。
pub async fn reset_workspace(root : String) -> Workspace raise WorkspaceError {
  let ws = Workspace::new("")
  save_workspace(root, ws)
  ws
}
