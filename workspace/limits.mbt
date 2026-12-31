///|
/// 工作区层面的规模与文件大小上限。
///
/// 这些上限同时用于 JSON 解码前检查与树构造后的校验：超限一律返回结构化
/// 错误，不截断、不部分加载。

///|
pub let max_tree_depth : Int32 = 64

///|
pub let max_tree_nodes : Int32 = 20000

///|
pub let max_sources : Int32 = 1000

///|
pub let max_name_bytes : Int32 = 1024

///|
pub let max_source_key_bytes : Int32 = 512

///|
pub let max_workspace_bytes : Int64 = 16L * 1024L * 1024L

///|
pub let max_request_bytes : Int64 = 4L * 1024L * 1024L

///|
pub let max_env_bytes : Int64 = 4L * 1024L * 1024L

///|
pub let max_snapshot_bytes : Int64 = 64L * 1024L * 1024L

///|
pub let max_import_source_bytes : Int64 = 32L * 1024L * 1024L

///|
/// 工作区 Cookie Jar 文件（cookies.json）读取体积上限。
/// Cookie 条数上限 3000、单条上限 4KB，JSON 膨胀也不会超过这个量级。
pub let max_cookie_jar_bytes : Int64 = 16L * 1024L * 1024L

///|
pub let max_json_depth : Int32 = 128

///|
pub let backup_keep : Int32 = 5

///|
fn name_bytes(name : String) -> Int32 {
  @utf8.encode(name).length()
}

///|
fn check_name_limit(
  name : String,
  path : String,
  what : String,
) -> Unit raise WorkspaceError {
  if name_bytes(name) > max_name_bytes {
    raise LimitExceeded(
      path~,
      message="\{what} exceeds " + max_name_bytes.to_string() + " bytes",
    )
  }
}

///|
fn check_source_key_limit(
  key : String,
  path : String,
) -> Unit raise WorkspaceError {
  if name_bytes(key) > max_source_key_bytes {
    raise LimitExceeded(
      path~,
      message="source key exceeds \{max_source_key_bytes} bytes",
    )
  }
}
