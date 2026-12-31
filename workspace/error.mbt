///|
/// 工作区层（`.mpost/`）的所有失败出口。都是数据错误，不 panic：
/// 读不了 / 写不了 / 解析失败 / 版本不支持 / id 非法。
///
/// 跨包不能直接调 `Show::to_string`（得 `extend`），所以另给一个
/// `error_text` 作错误文本化入口，和 `cmd/mpost/import.mbt` 一个路子。
pub suberror WorkspaceError {
  /// 文件读不了（不存在、权限、目录……）
  ReadFailed(path~ : String, message~ : String)
  /// 写文件 / 建目录失败
  WriteFailed(path~ : String, message~ : String)
  /// 内容是坏的 JSON，或结构对不上（比如 `workspace.json` 缺 `version`）
  InvalidJson(path~ : String, message~ : String)
  /// `workspace.json` 的版本号不是本层认识的版本
  UnsupportedVersion(version~ : Int32)
  /// id 不能当文件名用（空、含路径分隔符、`.`/`..`、非法字符……）
  InvalidId(id~ : String)
  /// 结构非法（缺节点、把文件夹移入自身后代等）
  InvalidTree(path~ : String, message~ : String)
  /// 嵌套超过上限
  TooDeep(path~ : String, message~ : String)
  /// 节点数 / 源数量 / 名字长度 / 文件大小超过上限
  LimitExceeded(path~ : String, message~ : String)
  /// 磁盘上的文件在加载后被外部修改，拒绝覆盖
  Conflict(path~ : String, message~ : String)
}

///|
impl Show for WorkspaceError with fn to_string(self) {
  error_text(self)
}

///|
/// 错误文本化：一句话说清哪个文件、什么毛病。
pub fn error_text(err : WorkspaceError) -> String {
  match err {
    ReadFailed(path~, message~) => "cannot read " + path + ": " + message
    WriteFailed(path~, message~) => "cannot write " + path + ": " + message
    InvalidJson(path~, message~) => "invalid json in " + path + ": " + message
    UnsupportedVersion(version~) =>
      "unsupported workspace version " +
      version.to_string() +
      " (expected " +
      version_current.to_string() +
      ")"
    InvalidId(id~) => "invalid id: \"" + id + "\""
    InvalidTree(path~, message~) =>
      "invalid workspace tree in " + path + ": " + message
    TooDeep(path~, message~) => "too deep in " + path + ": " + message
    LimitExceeded(path~, message~) =>
      "limit exceeded in " + path + ": " + message
    Conflict(path~, message~) => "conflict on " + path + ": " + message
  }
}
