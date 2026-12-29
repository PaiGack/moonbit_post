///|
/// curl 导入的错误：命令文本本身读不了 / 参数缺值 / 没给 URL。
/// 与 `collection` 的 `ParseError` 分开：`curl` 包只认 shell 命令文本。
pub suberror CurlError {
  /// 文本里没有任何 curl 命令
  Empty(String)
  /// 引号没闭合这类词法错误
  Syntax(String)
  /// 带参 flag 后面没有值
  MissingArgument(String)
  /// 整条命令找不到 URL
  MissingUrl
}

///|
/// 错误文本：跨包不能直接调 `Show::to_string`，给一个普通辅助函数。
pub fn error_text(err : CurlError) -> String {
  match err {
    Empty(msg) => msg
    Syntax(msg) => msg
    MissingArgument(flag) => "missing argument for " + flag
    MissingUrl => "curl command has no URL"
  }
}
