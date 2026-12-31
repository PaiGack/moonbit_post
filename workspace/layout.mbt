///|
/// 工作区目录布局与定位：`.mpost/` 向上找（同 git 语义）。
///
/// ```
/// <ws>/.mpost/workspace.json      版本 + 名字 + collection 级变量 + 索引
/// <ws>/.mpost/requests/<id>.json  单条原生请求
/// <ws>/.mpost/imports/<hash>.json 导入源原文快照
/// <ws>/.mpost/env/*.json          环境变量文件（只留目录约定）
/// <ws>/.mpost/cookies.json        工作区 Cookie Jar（首次有 Cookie 时创建）
/// <ws>/.mpost/history/<id>.json   单请求发送历史（首次写入时创建）
/// ```
///
/// 这里的 `<ws>` 指「含 `.mpost/` 的那一层目录」，`find_root` 返回的就是它。
/// 路径拼接一律走 `@path.Path::join`，不手拼分隔符。

///|

///|
/// 工作区目录名。
pub let workspace_dir_name : String = ".mpost"

///|
/// 目录 / 文件路径。参数都是「工作区根」`<ws>`。
pub fn mpost_dir(root : String) -> String {
  join_path(root, workspace_dir_name)
}

///|
pub fn workspace_json_path(root : String) -> String {
  join_path(mpost_dir(root), "workspace.json")
}

///|
pub fn requests_dir(root : String) -> String {
  join_path(mpost_dir(root), "requests")
}

///|
pub fn imports_dir(root : String) -> String {
  join_path(mpost_dir(root), "imports")
}

///|
pub fn env_dir(root : String) -> String {
  join_path(mpost_dir(root), "env")
}

///|
/// 工作区备份目录（写盘覆盖前轮转备份）。
pub fn backups_dir(root : String) -> String {
  join_path(mpost_dir(root), "backups")
}

///|
/// 工作区 Cookie Jar 文件路径（不预建空文件）。
pub fn cookies_path(root : String) -> String {
  join_path(mpost_dir(root), "cookies.json")
}

///|
/// 请求历史目录：`<ws>/.mpost/history/`。
pub fn history_dir(root : String) -> String {
  join_path(mpost_dir(root), "history")
}

///|
/// 单条请求历史文件路径：`<ws>/.mpost/history/<request_id>.json`。
/// 文件名复用 `check_id` 校验，防止路径穿越。
pub fn history_path(
  root : String,
  request_id : String,
) -> String raise WorkspaceError {
  check_id(request_id)
  join_path(history_dir(root), request_id + ".json")
}

///|
/// 导入快照路径。`hash` 已经是十六进制串，不做校验。
pub fn import_snapshot_path(root : String, hash : String) -> String {
  join_path(imports_dir(root), hash + ".json")
}

///|
/// 环境变量文件路径。`name` 由调用方保证是合法文件名。
pub fn env_file_path(root : String, name : String) -> String {
  join_path(env_dir(root), name + ".json")
}

///|
fn join_path(a : String, b : String) -> String {
  @path.Path::join(Path(a), Path(b)).to_string()
}

///|
/// 逐级向上找 `.mpost/`：从 `start_dir` 起，命中第一个就返回**它的父目录**
/// （工作区根 `<ws>`，绝对路径）；一路到根都没有返回 `None`，由调用方决定是否新建。
///
/// 相对路径先取绝对（同 git 语义：在子目录里启动也能命中上层的 `.mpost/`）。
pub async fn find_root(start_dir : String) -> String? {
  let mut cur : @path.Path = Path(absolute_dir(start_dir))
  // 逐级向上最多走这么多层，防畸形路径死循环
  for _ in 0..<1024 {
    if is_dir(join_path(cur.to_string(), workspace_dir_name)) {
      return Some(cur.to_string())
    }
    let parent = @path.Path::dirname(cur)
    if parent == cur {
      return None
    }
    cur = parent
  }
  None
}

///|
/// 绝对化的目录路径：空串当当前目录，`./a`、`a/../b` 这类写法收成规范形。
/// `resolve` 失败（拿不到当前目录）时退回原样的 normalize 结果。
fn absolute_dir(dir : String) -> String {
  let raw : @path.Path = if dir == "" { "." } else { dir }
  let normalized = @path.Path::normalize(raw)
  if normalized.is_absolute() {
    return normalized.to_string()
  }
  let resolved : @path.Path = try normalized.resolve() catch {
    _ => return normalized.to_string()
  } noraise {
    r => r
  }
  resolved.to_string()
}

///|
/// 路径是不是一个存在的目录。不存在 / 权限不足 / 文件都算 `false`。
async fn is_dir(path : String) -> Bool {
  try (@fs.kind(path) is Directory) catch {
    _ => false
  }
}

///|
/// 建出 `<ws>/.mpost/` 以及 `requests/` `imports/` `env/` `backups/` `history/`
/// 子目录。已存在就跳过（幂等）。
async fn ensure_layout(root : String) -> Unit raise WorkspaceError {
  ensure_dir(mpost_dir(root))
  ensure_dir(requests_dir(root))
  ensure_dir(imports_dir(root))
  ensure_dir(env_dir(root))
  ensure_dir(backups_dir(root))
  ensure_dir(history_dir(root))
}

///|
async fn ensure_dir(path : String) -> Unit raise WorkspaceError {
  @fs.mkdir(path, recursive=true, allow_exist=true) catch {
    err => raise WriteFailed(path~, message=err.to_string())
  }
}
