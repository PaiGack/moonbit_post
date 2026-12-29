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
/// 文本 → collection。先认 `curl` 命令文本，再认 JSON / YAML 文档；
/// 都认不出时抛 `Unsupported`，错误信息里列清支持的格式。
pub fn import_text(
  text : StringView,
) -> @collection.Collection raise ImportError {
  // curl 命令是 shell 文本，不是合法 JSON：必须在 JSON / YAML 之前认掉
  if @curl.looks_like_curl(text) {
    return @curl.import_curl(text) catch {
      err => raise Unreadable(@curl.error_text(err))
    }
  }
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
let max_import_file_bytes : Int64 = 32L * 1024L * 1024L

///|
/// 读一份导入文档文本：读取前先检查文件体积，避免误选超大文件耗尽内存。
async fn read_import_file(path : String) -> Result[String, String] noraise {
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
