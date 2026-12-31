///|
/// 导入入口：一份文本进来，不管它是 JSON 还是 YAML、是 Postman Collection
/// 还是 OpenAPI / Swagger，都归一出 `@collection.Collection`。
///
/// 分发的依据是文档自己的版本字段，不看文件后缀：
///
/// - `openapi` / `swagger` → `@openapi.import_document`（版本不认识直接报错）
/// - 有 `info` + `item` 的 → Postman Collection v2.1
/// - 都不是 → 一句话说清支持哪几种
///
/// 之所以集中在 `cmd/mpost` 而不是塞进 `collection`：`collection` 不依赖
/// `openapi`（依赖方向单向），「认哪种文档」是入口层的活。

///|
pub suberror ImportError {
  /// 文档本身读不了（不是合法 JSON / YAML）
  Unreadable(String)
  /// 是认识格式但不支持（比如 OpenAPI 3.2）
  Unsupported(String)
  /// 结构不对 / 缺必需字段
  Malformed(String)
}

///|
/// 错误文本。跨包不能直接调 `Show::to_string`（得 `extend`），
/// 所以这里给一个普通的辅助函数。
pub fn import_error_text(err : ImportError) -> String {
  match err {
    Unreadable(msg) => "cannot read the document: " + msg
    Unsupported(msg) => msg
    Malformed(msg) => msg
  }
}

///|

///|
/// 从 curl 命令文本里扫出 `-b/--cookie <文件>` 引用的 cookie 文件路径
///（不含 `=` 的参数视为文件名）。
fn collect_curl_cookie_files(
  words : Array[String],
  out : Array[String],
) -> Unit {
  let mut i = 1
  while i < words.length() {
    let word = words[i]
    let mut file : String? = None
    if (word == "-b" || word == "--cookie") && i + 1 < words.length() {
      let value = words[i + 1]
      if !value.contains("=") {
        file = Some(value)
      }
      i = i + 2
      match file {
        Some(path) => if !out.contains(path) { out.push(path) }
        None => ()
      }
      continue
    } else if word.has_prefix("--cookie=") && word.length() > 9 {
      let value = word[9:].to_owned()
      if !value.contains("=") {
        file = Some(value)
      }
    } else if word.has_prefix("-b") &&
      word.length() > 2 &&
      !word.has_prefix("--") {
      let mut value = word[2:].to_owned()
      if value.has_prefix("=") {
        value = value[1:].to_owned()
      }
      if !value.contains("=") {
        file = Some(value)
      }
    }
    match file {
      Some(path) => if !out.contains(path) { out.push(path) }
      None => ()
    }
    i = i + 1
  }
}

///|
/// 预读 curl 命令引用的 Netscape cookies.txt（`-b <文件>`）；读不到返回一句话错误。
async fn load_curl_cookie_files(
  text : StringView,
) -> Result[Map[String, String], String] noraise {
  let commands = @curl.split_commands(text) catch {
    err => return Err(@curl.error_text(err))
  }
  let paths : Array[String] = []
  for words in commands {
    collect_curl_cookie_files(words, paths)
  }
  let files : Map[String, String] = Map([])
  for path in paths {
    let content = match read_import_file(path) {
      Ok(text) => text
      Err(message) => return Err(message)
    }
    files.set(path, content)
  }
  Ok(files)
}

///|
/// 非 curl 文档（JSON / YAML）：OpenAPI / Swagger 或 Postman Collection。
fn parse_non_curl_document(
  text : StringView,
) -> @collection.Collection raise ImportError {
  let json = @openapi.parse_document(text) catch {
    err => raise document_error(err)
  }
  let kind = @openapi.kind_of(json) catch { err => raise document_error(err) }
  match kind {
    Some(_) =>
      @openapi.import_json(json) catch {
        err => raise document_error(err)
      }
    None =>
      @collection.parse_collection(json) catch {
        err =>
          match err {
            InvalidJson(msg) => raise Unreadable(msg)
            NotCollection(msg) =>
              raise Unsupported(
                "not a supported document (" +
                msg +
                "); expected a curl command, a Postman Collection v2.1 (v2.1.0) " +
                "or an OpenAPI / Swagger document (swagger 2.0, openapi 3.0, openapi 3.1)",
              )
          }
      }
  }
}

///|
/// 同步文本 → collection（不读取 curl `-b <文件>` 引用的外部文件；
/// 工作区启动对账的同步回调路径用）。
pub fn import_text(
  text : StringView,
) -> @collection.Collection raise ImportError {
  if @curl.looks_like_curl(text) {
    return @curl.import_curl_with_cookie_files(text, Map([])) catch {
      err => raise Unreadable(@curl.error_text(err))
    }
  }
  parse_non_curl_document(text)
}

///|
/// 异步文本 → collection：curl 的 `-b <文件>` 会先读入 Netscape cookies.txt。
pub async fn import_text_async(
  text : StringView,
) -> @collection.Collection raise ImportError {
  if @curl.looks_like_curl(text) {
    let cookie_files = match load_curl_cookie_files(text) {
      Ok(files) => files
      Err(message) => raise Unreadable(message)
    }
    return @curl.import_curl_with_cookie_files(text, cookie_files) catch {
      err => raise Unreadable(@curl.error_text(err))
    }
  }
  parse_non_curl_document(text)
}

///|
let max_import_file_bytes : Int64 = 32L * 1024L * 1024L

///|
/// 读一份导入文档文本：读取前先检查文件体积，避免误选超大文件耗尽内存。
async fn read_import_file(path : String) -> Result[String, String] noraise {
  let kind = @async_fs.kind(path, follow_symlink=true) catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  if kind != @async_fs.FileKind::Regular {
    return Err("cannot read " + path + ": not a regular file")
  }
  let size = @async_fs.file_size(path) catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  if size > max_import_file_bytes {
    return Err(
      "import file too large: " +
      path +
      " is " +
      size.to_string() +
      " bytes (max " +
      max_import_file_bytes.to_string() +
      ")",
    )
  }
  let text = @async_fs.read_file(path).text() catch {
    err => return Err("cannot read " + path + ": " + err.to_string())
  }
  Ok(text)
}

///|
fn document_error(err : @openapi.DocumentError) -> ImportError {
  match err {
    InvalidDocument(msg) => Unreadable(msg)
    UnsupportedDocument(msg) => Unsupported(msg)
    BadDocument(msg) => Malformed(msg)
  }
}
