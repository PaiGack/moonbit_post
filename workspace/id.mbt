///|
/// 原生请求的 id 规则：内容无关（随机生成，不拿内容做 hash，改内容 id 不变），
/// 生成后随请求文件存下来不再变；可直接当文件名 —— 字符集锁死在 `[A-Za-z0-9_-]`、
/// 长度 1..64，天然排除 `.` / `..` / 路径分隔符，杜绝路径穿越。

///|

///|
/// 合法 id 的最大长度。
let id_max_len : Int32 = 64

///|
/// 生成一个新 id：`req-` + 16 位十六进制。内容无关（改请求内容 id 不变），
/// 只保证不重复，不保证可推测。
pub fn new_id() -> String {
  let n : UInt64 = @random.uint64()
  let hex = n.to_string(radix=16)
  "req-" + "0".repeat(16 - hex.length()) + hex
}

///|
/// 生成一个文件夹节点 id：`dir-` + 16 位十六进制。
pub fn new_dir_id() -> String {
  let n : UInt64 = @random.uint64()
  let hex = n.to_string(radix=16)
  "dir-" + "0".repeat(16 - hex.length()) + hex
}

///|
/// 是不是文件夹节点 id（`dir-` 前缀 + 合法 id）。
pub fn is_dir_id(id : String) -> Bool {
  id.has_prefix("dir-") && is_valid_id(id)
}

///|
/// id 能不能当文件名用。空串、超长、带任何 `[A-Za-z0-9_-]` 之外的字符都算不合法。
pub fn is_valid_id(id : String) -> Bool {
  let len = id.length()
  if len == 0 || len > id_max_len {
    return false
  }
  for ch in id {
    let lower = ch >= 'a' && ch <= 'z'
    let upper = ch >= 'A' && ch <= 'Z'
    let digit = ch >= '0' && ch <= '9'
    let symbol = ch == '_' || ch == '-'
    if !(lower || upper || digit || symbol) {
      return false
    }
  }
  true
}

///|
/// 校验 id，不合法就抛 `InvalidId`。所有拿 id 拼路径的地方都先过这一道。
pub fn check_id(id : String) -> Unit raise WorkspaceError {
  if !is_valid_id(id) {
    raise InvalidId(id~)
  }
}
