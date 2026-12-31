///|
/// `mpost run` 的 Cookie Jar 文件辅助：读取（JSON / Netscape 自动识别）、
/// 保存（扩展名 `.txt` 写 Netscape，其余写 cookies.json JSON）、`--cookie` 种子。

///|
async fn cookie_file_exists(path : String) -> Bool noraise {
  try @async_fs.exists(path) catch {
    _ => false
  } noraise {
    exists => exists
  }
}

///|
async fn read_text_limited(path : String) -> Result[String, String] noraise {
  let kind = @async_fs.kind(path, follow_symlink=true) catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  if kind != @async_fs.FileKind::Regular {
    return Err("cannot read " + path + ": not a regular file")
  }
  let size = @async_fs.file_size(path) catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  if size > 32L * 1024L * 1024L {
    return Err("cookie file too large: " + path)
  }
  let text = @async_fs.read_file(path).text() catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  Ok(text)
}

///|
/// 文本层面的 JSON 嵌套深度预检（与 `workspace/io.mbt` 同口径，上限 128）。
let max_cookie_json_depth : Int32 = 128

///|
fn cookie_json_nesting_exceeded(text : StringView, limit : Int32) -> Bool {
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
/// 从文本加载 jar：以 `{` 开头按 cookies.json（mpost JSON）解析，否则按 Netscape
/// cookies.txt 解析。两种格式都容错并返回 warnings。
fn jar_from_cookie_text(
  text : String,
  now : Int64,
) -> (@cookie.CookieJar, Array[String]) {
  let trimmed = text.trim()
  if trimmed.has_prefix("{") {
    if cookie_json_nesting_exceeded(trimmed, max_cookie_json_depth) {
      let jar = @cookie.CookieJar::new()
      let warnings : Array[String] = [
        "cookie json: nesting depth exceeds " +
        max_cookie_json_depth.to_string(),
      ]
      return (jar, warnings)
    }
    let json = @json.parse(trimmed[:]) catch {
      err => {
        let jar = @cookie.CookieJar::new()
        let warnings : Array[String] = ["cookie json: " + err.to_string()]
        return (jar, warnings)
      }
    }
    @cookie.cookie_jar_from_json(json)
  } else {
    let (cookies, warnings) = @cookie.cookies_from_netscape(text, now)
    let jar = @cookie.CookieJar::new()
    for cookie in cookies {
      ignore(jar.store(cookie, now))
    }
    (jar, warnings)
  }
}

///|
/// 加载 `--cookie-jar <file>`：文件不存在返回空 jar（`missing_ok=true`）；读取/解析
/// 失败或存在 warning 时分别返回错误/警告。
async fn load_cookie_jar_file(
  path : String,
  now : Int64,
  missing_ok~ : Bool = true,
) -> Result[(@cookie.CookieJar, Array[String]), String] noraise {
  if !cookie_file_exists(path) {
    if missing_ok {
      return Ok((@cookie.CookieJar::new(), []))
    } else {
      return Err("cookie file not found: " + path)
    }
  }
  let text = match read_text_limited(path) {
    Ok(text) => text
    Err(message) => return Err(message)
  }
  let (jar, warnings) = jar_from_cookie_text(text, now)
  if !trimmed_looks_like_cookie_file(text) {
    return Err("cannot parse cookie file: " + path)
  }
  Ok((jar, warnings))
}

///|
/// 粗判文件是否像 cookies 文件（JSON 对象或 Netscape 行）；用于把明显非 cookie
/// 文本文件作为加载错误报出，而不是静默变成空 jar。
fn trimmed_looks_like_cookie_file(text : String) -> Bool {
  let trimmed = text.trim()
  if trimmed == "" {
    return true
  }
  if trimmed.has_prefix("{") {
    return true
  }
  for line in trimmed.split("\n") {
    let line = line.trim()
    if line == "" || line.has_prefix("#") {
      continue
    }
    return line.split("\t").collect().length() == 7
  }
  true
}

///|
/// 保存 `--cookie-jar <file>`：`.txt` 写 Netscape，其余写 mpost JSON。
async fn save_cookie_jar_file(
  path : String,
  jar : @cookie.CookieJar,
) -> Result[Unit, String] noraise {
  let lower = path.to_lower()
  let text = if lower.has_suffix(".txt") {
    @cookie.cookies_to_netscape(jar.cookies())
  } else {
    @cookie.cookie_jar_to_json(jar).stringify(indent=2) + "\n"
  }
  // 同目录临时文件 + rename 原子替换，使用随机后缀避免并发/同毫秒冲突
  let n : UInt64 = @random.uint64()
  let tmp = path + ".tmp-" + n.to_string(radix=16)
  @async_fs.write_file(tmp, text) catch {
    err => {
      @async_fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      return Err("cannot write " + path + ": " + err.to_string())
    }
  }
  @async_fs.rename(tmp, path, replace=true) catch {
    err => {
      @async_fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      return Err("cannot write " + path + ": " + err.to_string())
    }
  }
  Ok(())
}

///|
/// `--cookie <name=value|file>`：含 `=` 的作为每请求附加的原始 Cookie 文本；
/// 否则按 Netscape cookies.txt 文件读取并合并进 jar。
async fn apply_cookie_arg(
  jar : @cookie.CookieJar,
  arg : String,
  now : Int64,
) -> Result[Array[String], String] noraise {
  if arg.contains("=") {
    let trimmed = arg.trim().to_owned()
    let existing = jar.get_extra_header().unwrap_or("")
    let combined = if existing == "" {
      trimmed
    } else {
      existing + "; " + trimmed
    }
    jar.set_extra_header(Some(combined))
    Ok([])
  } else {
    let text = match read_text_limited(arg) {
      Ok(text) => text
      Err(message) => return Err(message)
    }
    let (cookies, warnings) = @cookie.cookies_from_netscape(text, now)
    if cookies.is_empty() && !warnings.is_empty() {
      return Err("cannot parse cookie file: " + arg)
    }
    for cookie in cookies {
      ignore(jar.store(cookie, now))
    }
    Ok(warnings)
  }
}
