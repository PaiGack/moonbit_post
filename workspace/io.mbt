///|
/// 文件读写：只做「读 JSON 文件 / 写 JSON 文件」和 `workspace.json` 的加载保存。
///
/// 所有的 IO 错误都折成 `WorkspaceError`（`ReadFailed` / `WriteFailed` /
/// `InvalidJson`），调用方拿到的永远是一句话，不会拿到裸的 `OSError`。

///|

///|
/// 读一份 JSON 文件。读不了 → `ReadFailed`，不是合法 JSON → `InvalidJson`。
async fn read_json_file(path : String) -> Json raise WorkspaceError {
  let text = @fs.read_file(path).text() catch {
    err => raise ReadFailed(path~, message=err.to_string())
  }
  @json.parse(text[:]) catch {
    err => raise InvalidJson(path~, message=err.to_string())
  }
}

///|
/// 写一份 JSON 文件（缩进 2、末尾换行，方便 diff）。目录会按需建出来。
async fn write_json_file(
  path : String,
  json : Json,
) -> Unit raise WorkspaceError {
  let text = json.stringify(indent=2) + "\n"
  @fs.write_file(path, text) catch {
    err => raise WriteFailed(path~, message=err.to_string())
  }
}

///|
/// 读 `<ws>/.mpost/workspace.json`。
pub async fn load_workspace(root : String) -> Workspace raise WorkspaceError {
  let path = workspace_json_path(root)
  let json = read_json_file(path)
  Workspace::from_json(json, path)
}

///|
/// 写 `<ws>/.mpost/workspace.json`（目录不存在会建出来）。
pub async fn save_workspace(
  root : String,
  ws : Workspace,
) -> Unit raise WorkspaceError {
  ensure_layout(root)
  write_json_file(workspace_json_path(root), ws.to_json())
}

///|
/// 打开工作区：有 `workspace.json` 就直接读，没有就在这份目录上建一个空工作区
/// （`.mpost/` + 三个子目录 + 一份默认 `workspace.json`）。幂等。
pub async fn ensure_workspace(
  root : String,
  name~ : String = "",
) -> Workspace raise WorkspaceError {
  let path = workspace_json_path(root)
  let exists = try @fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
  if exists {
    return load_workspace(root)
  }
  let ws = Workspace::new(name)
  save_workspace(root, ws)
  ws
}
