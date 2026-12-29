///|
/// 禁用的内置请求头配置：存在 `Request.extra` 的 `x-mpost-disabled-headers` 键下，
/// 随请求文件（`.mpost/requests/<id>.json`）一起落盘，空列表时摘掉该键。

///|
/// `extra` 里放禁用内置请求头列表的键名。
pub let disabled_builtins_extra_key : String = "x-mpost-disabled-headers"

///|
/// 已禁用的内置请求头名称列表（统一转小写去重）。
pub fn Request::disabled_builtins(self : Request) -> Array[String] {
  let out : Array[String] = []
  match self.extra.get(disabled_builtins_extra_key) {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(name) => {
            let lower = name.trim().to_lower().to_owned()
            if lower != "" && !out.contains(lower) {
              out.push(lower)
            }
          }
          _ => ()
        }
      }
    _ => ()
  }
  out
}

///|
/// 设置禁用的内置请求头列表（统一转小写去重；空列表时从 `extra` 摘掉）。
pub fn Request::with_disabled_builtins(
  self : Request,
  names : Array[String],
) -> Request {
  let normalized : Array[String] = []
  for name in names {
    let lower = name.trim().to_lower().to_owned()
    if lower != "" && !normalized.contains(lower) {
      normalized.push(lower)
    }
  }
  let next : Map[String, Json] = Map([])
  for key, value in self.extra {
    if key == disabled_builtins_extra_key {
      continue
    }
    next.set(key, value)
  }
  if !normalized.is_empty() {
    next.set(
      disabled_builtins_extra_key,
      Json::array(normalized.map(Json::string)),
    )
  }
  { ..self, extra: next, }
}
