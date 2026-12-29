///|
/// `{{var}}` 插值：作用域优先级（环境 > collection > 内置）、递归展开、
/// 循环检测；未定义变量保持原样并在 `undefined` 里报出来（不静默成空串）。

///|

///|
/// 插值错误。`Circular` 的链是 `a -> b -> a` 形式的变量名序列；
/// `Undefined` 是严格模式下没定义到的变量名。
pub suberror VarError {
  Circular(Array[String])
  Undefined(Array[String])
}

///|
impl Show for VarError with fn to_string(self) {
  match self {
    Circular(chain) => "circular variable reference: " + chain.join(" -> ")
    Undefined(names) => "undefined variable: " + names.join(", ")
  }
}

///|
/// 变量作用域。`builtins` 是 `{{$guid}}` 这类动态变量的固定值，测试用；
/// 留空则取实时值。
pub struct VarScope {
  env : Map[String, String]
  collection : Map[String, String]
  builtins : Map[String, String]
}

///|
pub fn VarScope::new() -> VarScope {
  { env: Map([]), collection: Map([]), builtins: Map([]), }
}

///|
/// 从 collection 的 `variable` 段建作用域。disabled 的跳过；同名只认第一个。
/// 挂在这份 collection 上的激活环境变量（`env_variables`）进 `env` 层，优先级更高。
pub fn VarScope::from_collection(collection : Collection) -> VarScope {
  let scope = VarScope::new()
  for v in collection.variables {
    if !v.disabled && !scope.collection.contains(v.key) {
      scope.collection.set(v.key, v.value)
    }
  }
  for v in collection.env_variables {
    if !v.disabled && !scope.env.contains(v.key) {
      scope.env.set(v.key, v.value)
    }
  }
  scope
}

///|
/// 追加一组 collection 变量（用于测试和临时快照）。
pub fn VarScope::with_collection(
  self : VarScope,
  collection : Map[String, String],
) -> VarScope {
  let merged : Map[String, String] = Map([])
  for k, v in self.collection {
    merged.set(k, v)
  }
  for k, v in collection {
    merged.set(k, v)
  }
  { ..self, collection: merged, }
}

///|
/// 追加一组环境变量（同名时环境变量优先于 collection）。
pub fn VarScope::with_env(
  self : VarScope,
  env : Map[String, String],
) -> VarScope {
  let merged : Map[String, String] = Map([])
  for k, v in self.env {
    merged.set(k, v)
  }
  for k, v in env {
    merged.set(k, v)
  }
  { ..self, env: merged, }
}

///|
/// 覆盖动态变量的实时值（测试用）。
pub fn VarScope::with_builtins(
  self : VarScope,
  builtins : Map[String, String],
) -> VarScope {
  { ..self, builtins, }
}

///|
/// 插值结果：`text` 是展开后的字符串，`undefined` 是没找到定义的变量名
/// （去重，按出现顺序）。
pub struct Resolution {
  text : String
  undefined : Array[String]
}

///|
pub fn Resolution::has_undefined(self : Resolution) -> Bool {
  !self.undefined.is_empty()
}

///|
/// 展开 `{{var}}`。未定义变量原样保留并记入 `undefined`；
/// 循环引用 `a -> b -> a` 抛 `Circular`。
pub fn interpolate(
  text : StringView,
  scope : VarScope,
) -> Resolution raise VarError {
  let undefined : Array[String] = []
  let out = StringBuilder()
  let budget : Ref[Int32] = { val: max_expand_output_chars, }
  expand(text, scope, [], out, undefined, budget)
  { text: out.to_string(), undefined, }
}

///|
/// 找不到定义就抛错（要强校验时用）。
pub fn interpolate_strict(
  text : StringView,
  scope : VarScope,
) -> String raise VarError {
  let r = interpolate(text, scope)
  if !r.undefined.is_empty() {
    raise Undefined(r.undefined)
  }
  r.text
}

///|
let max_expand_depth : Int32 = 32

///|
let max_expand_output_chars : Int32 = 4 * 1024 * 1024

///|
fn consume_expand_budget(
  budget : Ref[Int32],
  count : Int32,
  stack : Array[String],
) -> Unit raise VarError {
  if count > budget.val {
    raise Circular(stack)
  }
  budget.val = budget.val - count
}

///|
/// 逐字符扫描 `text`，把 `{{name}}` 换成解析后的值。
fn expand(
  text : StringView,
  scope : VarScope,
  stack : Array[String],
  out : StringBuilder,
  undefined : Array[String],
  budget : Ref[Int32],
) -> Unit raise VarError {
  if stack.length() > max_expand_depth {
    raise Circular(stack)
  }
  let mut rest = text
  while true {
    guard rest.find("{{") is Some(start) else {
      consume_expand_budget(budget, rest.length(), stack)
      out.write_stringview(rest)
      break
    }
    consume_expand_budget(budget, start, stack)
    out.write_stringview(rest[0:start])
    let after = rest[start + 2:]
    guard after.find("}}") is Some(end) else {
      // 没有配对的 `}}`，原样输出
      let tail = rest[start:]
      consume_expand_budget(budget, tail.length(), stack)
      out.write_stringview(tail)
      break
    }
    let raw_name = after[0:end]
    let name = raw_name.trim().to_owned()
    rest = after[end + 2:]
    if name == "" {
      consume_expand_budget(budget, end + 4, stack)
      out.write_string("{{")
      out.write_stringview(after[0:end + 2])
      continue
    }
    if stack.contains(name) {
      raise Circular(stack + [name])
    }
    guard lookup(name, scope) is Some((value, is_builtin)) else {
      consume_expand_budget(budget, end + 4, stack)
      out.write_string("{{")
      out.write_stringview(after[0:end + 2])
      if !undefined.contains(name) {
        undefined.push(name)
      }
      continue
    }
    if is_builtin {
      consume_expand_budget(budget, value.length(), stack)
      out.write_string(value)
    } else {
      expand(value[:], scope, stack + [name], out, undefined, budget)
    }
  }
}

///|
/// 找变量的原始值。返回 `(value, is_builtin)`：动态变量不再递归展开。
fn lookup(name : String, scope : VarScope) -> (String, Bool)? {
  match scope.env.get(name) {
    Some(v) => Some((v, false))
    None =>
      match scope.collection.get(name) {
        Some(v) => Some((v, false))
        None =>
          if name.has_prefix("$") {
            match dynamic(name, scope.builtins) {
              Some(v) => Some((v, true))
              None => None
            }
          } else {
            None
          }
      }
  }
}

///|
/// 动态变量：`$guid` / `$timestamp` / `$randomInt`。
fn dynamic(name : String, overrides : Map[String, String]) -> String? {
  match overrides.get(name) {
    Some(v) => Some(v)
    None =>
      match name {
        "$guid" => Some(guid())
        "$timestamp" =>
          Some((@env.now().reinterpret_as_int64() / 1000L).to_string())
        "$randomInt" => Some(random_int(1000).to_string())
        _ => None
      }
  }
}

///|
/// 随机 UUID v4 形状的字符串（8-4-4-4-12）。
fn guid() -> String {
  let hex = "0123456789abcdef"
  let buf = StringBuilder()
  for i in 0..<36 {
    match i {
      8 | 13 | 18 | 23 => buf.write_char('-')
      _ => {
        let n = random_int(16)
        guard hex.get_char(n) is Some(c) else { continue }
        buf.write_char(c)
      }
    }
  }
  buf.to_string()
}

///|
fn random_int(limit : Int32) -> Int32 {
  @random.Rand().int(limit~)
}
