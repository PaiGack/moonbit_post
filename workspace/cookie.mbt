///|
/// 工作区 Cookie Jar 的磁盘读写：`<ws>/.mpost/cookies.json`。
///
/// - 读：文件缺失 = 空 jar 且无 warning；读/解析失败 = 空 jar + warning（不挡住启动）；
///   `cookie` 包的 JSON 转换负责逐条容错与限额。
/// - 写：空 jar 删除 `cookies.json`（不落空文件）；非空时按需建 `.mpost/` 并写 JSON。
///   持久化只在 `cmd/mpost` 调用（退出时 `protect_from_cancel` 内）。

///|
async fn cookie_path_exists(path : String) -> Bool noraise {
  try @fs.exists(path) catch {
    _ => false
  } noraise {
    exists => exists
  }
}

///|
/// 加载 `<ws>/.mpost/cookies.json`。返回 `(jar, warnings)`，不抛异常。
pub async fn load_cookie_jar(
  root : String,
) -> (@cookie.CookieJar, Array[String]) {
  let path = cookies_path(root)
  let jar = @cookie.CookieJar::new()
  let warnings : Array[String] = []
  if !cookie_path_exists(path) {
    return (jar, warnings)
  }
  let text : String = read_text_file_limited(path, max_cookie_jar_bytes) catch {
    err => {
      warnings.push("cookies.json: " + error_text(err))
      return (jar, warnings)
    }
  }
  let json = @json.parse(text[:]) catch {
    err => {
      warnings.push("cookies.json: invalid JSON: " + err.to_string())
      return (jar, warnings)
    }
  }
  @cookie.cookie_jar_from_json(json)
}

///|
/// 保存 `<ws>/.mpost/cookies.json`；空 jar 删除已有文件。
pub async fn save_cookie_jar(
  root : String,
  jar : @cookie.CookieJar,
) -> Unit raise WorkspaceError {
  let path = cookies_path(root)
  if jar.is_empty() {
    if cookie_path_exists(path) {
      // 空 jar 删除文件前先备份：损坏/读不了的 cookies.json 不能在退出时被静默抹掉
      backup_existing_file(root, path)
      @fs.remove(path, allow_missing=true) catch {
        err => raise WriteFailed(path~, message=err.to_string())
      }
    }
    return
  }
  ensure_dir(mpost_dir(root))
  write_json_file(root, path, @cookie.cookie_jar_to_json(jar))
}
