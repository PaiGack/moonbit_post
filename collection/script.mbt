///|
/// 断言脚本：Postman `event[listen=test].script.exec` 的**声明式子集**，
/// 解析 + 单条断言求值。
///
/// 不做 `pm.*` 的 JS 沙箱，只认下面这些行；认不出的行记一条 warning 跳过，
/// 不打断整份 collection 的批量跑：
///
/// ```text
/// status == 200
/// header Content-Type exists
/// header Content-Type contains application/json
/// header Content-Type == application/json
/// json_path $.token exists
/// json_path $.user.id == 42
/// json_path $.items contains foo
/// response_time < 500
/// ```
///
/// 另外认几种 `pm.*` 的常见写法（等价于上面某一条）：
///
/// ```text
/// pm.response.to.have.status(200)
/// pm.response.to.have.header("X-Trace-Id")
/// pm.expect(pm.response.responseTime).to.be.below(500)
/// pm.expect(pm.response.json().token).to.eql("abc")
/// pm.test("name", function () { ... });
/// ```
///
/// `pm.collectionVariables.*` / `pm.environment.*` / `console.log(...)` 这类不是断言，
/// 静默跳过。`==` 的右值能当 JSON 解析就按 JSON 值比（`42` / `true` / `"a"`），
/// 否则按字符串比；`contains` 是「字符串形式里包含这段文本」。
///
/// JSON 路径是子集：`$.a.b`、`$.a[0]`、`$['a b']`，不支持 `[*]` 通配与过滤表达式。

///|

///|
/// 断言比较的对象。
#derive(Eq, Debug)
pub(all) enum AssertTarget {
  Status
  ResponseTime
  Header(String)
  JsonPath(String)
}

///|
/// 断言运算符。
#derive(Eq, Debug)
pub(all) enum AssertOp {
  Equal
  Contains
  Exists
  LessThan
}

///|
/// 一条断言。`source` 是原始行文本，报告里直接显示。
#derive(Eq, Debug)
pub(all) struct Assertion {
  target : AssertTarget
  op : AssertOp
  value : String?
  source : String
}

///|
/// 单条断言的判定结果：通过，或者失败原因。
#derive(Eq, Debug)
pub(all) enum Verdict {
  Pass
  Fail(String)
}

///|
/// 断言求值要的响应快照。`json` 是 body 能解析成 JSON 时的结果。
/// 这一层不碰 IO，`runner` 从 `http_client.HttpResponse` 填进来。
pub struct ResponseFacts {
  status : Int32
  headers : Array[(String, String)]
  body_text : String
  elapsed_ms : Int64
  json : Json?
}

///|
pub fn ResponseFacts::new(
  status : Int32,
  headers : Array[(String, String)],
  body_text : String,
  elapsed_ms : Int64,
) -> ResponseFacts {
  let json : Json? = try @json.parse(body_text[:]) catch {
    _ => None
  } noraise {
    j => Some(j)
  }
  { status, headers, body_text, elapsed_ms, json, }
}

///|
/// 脚本解析结果：认出来的断言 + 认不出的行的警告。
pub struct ScriptParse {
  assertions : Array[Assertion]
  warnings : Array[String]
}

///|
/// 从 `item.extra` 里取 `listen == "test"` 的脚本行
/// （`script.exec` 是字符串数组或一整段字符串都认）。
pub fn test_script_lines(extra : Map[String, Json]) -> Array[String] {
  let out : Array[String] = []
  match extra.get("event") {
    Some(Array(events)) =>
      for event in events {
        guard event is Object(m) else { continue }
        guard m.get("listen") is Some(String(listen)) else { continue }
        if listen != "test" {
          continue
        }
        guard m.get("script") is Some(Object(script)) else { continue }
        match script.get("exec") {
          Some(Array(lines)) =>
            for line in lines {
              if line is String(s) {
                out.push(s)
              }
            }
          Some(String(text)) =>
            for line in text.split("\n") {
              out.push(line.to_owned())
            }
          _ => ()
        }
      }
    _ => ()
  }
  out
}

///|
/// 解析一组脚本行。
pub fn parse_script(lines : Array[String]) -> ScriptParse {
  let assertions : Array[Assertion] = []
  let warnings : Array[String] = []
  for line in lines {
    collect_line(line, assertions, warnings)
  }
  { assertions, warnings, }
}

///|
fn collect_line(
  raw : String,
  out : Array[Assertion],
  warnings : Array[String],
) -> Unit {
  let line = strip_semicolon(raw.trim())
  if line == "" || line.has_prefix("//") || line.has_prefix("#") {
    return
  }
  if is_ignorable(line) {
    return
  }
  if line.contains("pm.test(") {
    match (line.find("{"), line.rev_find("}")) {
      (Some(open), Some(close)) if open < close => {
        let body = line[open + 1:close]
        for part in body.split(";") {
          collect_line(part.to_owned(), out, warnings)
        }
        return
      }
      _ => {
        warnings.push("unsupported script line: " + line)
        return
      }
    }
  }
  match parse_pm_sugar(line) {
    Some(assertion) => {
      out.push(assertion)
      return
    }
    None => ()
  }
  match parse_declarative(line) {
    Some(assertion) => out.push(assertion)
    None => warnings.push("unsupported script line: " + line)
  }
}

///|
/// 末尾分号对断言没意义，去掉（`pm.test` 的语句体里也会带）。
fn strip_semicolon(text : StringView) -> String {
  let trimmed = text.trim()
  if trimmed.has_suffix(";") {
    let end = trimmed.length() - 1
    trimmed[:end].trim().to_owned()
  } else {
    trimmed.to_owned()
  }
}

///|
/// 不是断言的语句：设变量、打日志，静默跳过。
fn is_ignorable(line : String) -> Bool {
  line.has_prefix("pm.collectionVariables.") ||
  line.has_prefix("pm.environment.") ||
  line.has_prefix("pm.variables.") ||
  line.has_prefix("pm.globals.") ||
  line.has_prefix("console.")
}

///|
/// `pm.*` 常见写法的糖，翻成一条断言。
fn parse_pm_sugar(line : String) -> Assertion? {
  let source = line.trim().to_owned()
  if line.contains("pm.response.to.have.status(") {
    guard arg_of(line, "pm.response.to.have.status(") is Some(v) else {
      return None
    }
    return Some({ target: Status, op: Equal, value: Some(v), source, })
  }
  if line.contains("pm.response.to.have.header(") {
    guard arg_of(line, "pm.response.to.have.header(") is Some(v) else {
      return None
    }
    return Some({
      target: Header(strip_quotes(v)),
      op: Exists,
      value: None,
      source,
    })
  }
  if line.contains("pm.response.responseTime") && line.contains("below(") {
    guard arg_of(line, "below(") is Some(v) else { return None }
    return Some({ target: ResponseTime, op: LessThan, value: Some(v), source, })
  }
  if line.contains("pm.expect(pm.response.json()") {
    guard line.find("json()") is Some(at) else { return None }
    let after = line[at + 6:]
    guard after.find(")") is Some(close) else { return None }
    let path = "$" + after[:close].to_owned()
    if line.contains("to.eql(") {
      guard arg_of(line, "to.eql(") is Some(v) else { return None }
      return Some({ target: JsonPath(path), op: Equal, value: Some(v), source, })
    }
    if line.contains("to.include(") {
      guard arg_of(line, "to.include(") is Some(v) else { return None }
      return Some({
        target: JsonPath(path),
        op: Contains,
        value: Some(v),
        source,
      })
    }
    if line.contains("to.contain(") {
      guard arg_of(line, "to.contain(") is Some(v) else { return None }
      return Some({
        target: JsonPath(path),
        op: Contains,
        value: Some(v),
        source,
      })
    }
  }
  None
}

///|
/// 取 `marker` 之后第一对括号里的内容。
fn arg_of(line : String, marker : String) -> String? {
  guard line.find(marker) is Some(start) else { return None }
  let after = line[start + marker.length():]
  // marker 可能自带左括号，此时 after 已经在括号里
  let inner = if marker.has_suffix("(") {
    after
  } else {
    match after.find("(") {
      Some(i) => after[i + 1:]
      None => return None
    }
  }
  guard inner.find(")") is Some(end) else { return None }
  Some(inner[:end].trim().to_owned())
}

///|
fn strip_quotes(text : String) -> String {
  let trimmed = text.trim().to_owned()
  if trimmed.length() >= 2 {
    let first = trimmed.code_unit_at(0)
    let last = trimmed.code_unit_at(trimmed.length() - 1)
    if (first == '"' && last == '"') || (first == '\'' && last == '\'') {
      return trimmed[1:trimmed.length() - 1].to_owned()
    }
  }
  trimmed
}

///|
/// 声明式语法：`<target> [operand] <op> [value]`。
fn parse_declarative(line : String) -> Assertion? {
  let source = line.trim().to_owned()
  let (head, rest) = split_first_word(source)
  match head {
    "status" =>
      match condition(rest) {
        Some((Equal, Some(v))) =>
          Some({ target: Status, op: Equal, value: Some(v), source, })
        _ => None
      }
    "response_time" =>
      match condition(rest) {
        Some((LessThan, Some(v))) =>
          Some({ target: ResponseTime, op: LessThan, value: Some(v), source, })
        _ => None
      }
    "header" => {
      let (name, rest2) = take_operand(rest)
      if name == "" {
        return None
      }
      match condition(rest2) {
        Some((op, value)) => Some({ target: Header(name), op, value, source, })
        None => None
      }
    }
    "json_path" => {
      let (path, rest2) = take_operand(rest)
      if path == "" {
        return None
      }
      match condition(rest2) {
        Some((op, value)) =>
          Some({ target: JsonPath(path), op, value, source, })
        None => None
      }
    }
    _ => None
  }
}

///|
fn split_first_word(text : String) -> (String, String) {
  let trimmed = text.trim_start()
  match trimmed.find(" ") {
    Some(i) => (trimmed[:i].to_owned(), trimmed[i + 1:].trim_start().to_owned())
    None =>
      match trimmed.find("\t") {
        Some(i) =>
          (trimmed[:i].to_owned(), trimmed[i + 1:].trim_start().to_owned())
        None => (trimmed.to_owned(), "")
      }
  }
}

///|
/// 取一个操作数（header 名 / json 路径），支持引号包裹。
fn take_operand(text : String) -> (String, String) {
  let trimmed = text.trim_start().to_owned()
  if trimmed == "" {
    return ("", "")
  }
  let first = trimmed.code_unit_at(0)
  if first == '"' || first == '\'' {
    let quote = first
    let mut i = 1
    while i < trimmed.length() {
      if trimmed.code_unit_at(i) == quote {
        let operand = trimmed[1:i].to_owned()
        return (operand, trimmed[i + 1:].trim_start().to_owned())
      }
      i = i + 1
    }
    return (trimmed[1:].to_owned(), "")
  }
  let (word, rest) = split_first_word(trimmed)
  (word, rest)
}

///|
/// 解析 `<op> [value]`。认不出返回 `None`。
fn condition(text : String) -> (AssertOp, String?)? {
  let rest = text.trim().to_owned()
  if rest == "exists" {
    return Some((Exists, None))
  }
  if rest.has_prefix("contains ") || rest.has_prefix("contains\t") {
    let value = rest[8:].trim().to_owned()
    return Some((Contains, Some(strip_quotes(value))))
  }
  if rest.has_prefix("==") {
    let value = rest[2:].trim().to_owned()
    return Some((Equal, Some(value)))
  }
  if rest.has_prefix("<") {
    let value = rest[1:].trim().to_owned()
    return Some((LessThan, Some(value)))
  }
  None
}

///|
/// 求值一条断言。
pub fn Assertion::evaluate(self : Assertion, facts : ResponseFacts) -> Verdict {
  match self.target {
    Status =>
      match self.op {
        Equal => {
          let expected = self.value.unwrap_or("")
          if value_equals(Json::number(facts.status.to_double()), expected) {
            Pass
          } else {
            Fail(
              "status: expected " +
              expected +
              ", got " +
              facts.status.to_string(),
            )
          }
        }
        Contains | Exists | LessThan => Fail("unsupported op for status")
      }
    ResponseTime =>
      match (self.op, self.value) {
        (LessThan, Some(raw)) => {
          let limit = @string.parse_int64(raw, radix=10) catch { _ => -1L }
          if limit >= 0L && facts.elapsed_ms < limit {
            Pass
          } else {
            Fail(
              "response_time: expected < " +
              raw +
              "ms, got " +
              facts.elapsed_ms.to_string() +
              "ms",
            )
          }
        }
        _ => Fail("unsupported op for response_time")
      }
    Header(name) =>
      match header_value(facts.headers, name) {
        None => Fail("header " + name + ": missing")
        Some(actual) =>
          match self.op {
            Exists => Pass
            Equal =>
              if value_equals(Json::string(actual), self.value.unwrap_or("")) {
                Pass
              } else {
                Fail(
                  "header " +
                  name +
                  ": expected " +
                  self.value.unwrap_or("") +
                  ", got " +
                  actual,
                )
              }
            Contains =>
              if actual.contains(self.value.unwrap_or("")) {
                Pass
              } else {
                Fail(
                  "header " +
                  name +
                  ": expected to contain " +
                  self.value.unwrap_or("") +
                  ", got " +
                  actual,
                )
              }
            LessThan =>
              if less_than(actual, self.value.unwrap_or("")) {
                Pass
              } else {
                Fail(
                  "header " +
                  name +
                  ": expected < " +
                  self.value.unwrap_or("") +
                  ", got " +
                  actual,
                )
              }
          }
      }
    JsonPath(path) =>
      match facts.json {
        None => Fail("json_path " + path + ": response body is not JSON")
        Some(root) =>
          match json_path(root, path) {
            None => Fail("json_path " + path + ": not found")
            Some(actual) =>
              match self.op {
                Exists => Pass
                Equal =>
                  if value_equals(actual, self.value.unwrap_or("")) {
                    Pass
                  } else {
                    Fail(
                      "json_path " +
                      path +
                      ": expected " +
                      self.value.unwrap_or("") +
                      ", got " +
                      json_text(actual),
                    )
                  }
                Contains =>
                  if json_contains(actual, self.value.unwrap_or("")) {
                    Pass
                  } else {
                    Fail(
                      "json_path " +
                      path +
                      ": expected to contain " +
                      self.value.unwrap_or("") +
                      ", got " +
                      json_text(actual),
                    )
                  }
                LessThan =>
                  if less_than(json_text(actual), self.value.unwrap_or("")) {
                    Pass
                  } else {
                    Fail(
                      "json_path " +
                      path +
                      ": expected < " +
                      self.value.unwrap_or("") +
                      ", got " +
                      json_text(actual),
                    )
                  }
              }
          }
      }
  }
}

///|
/// 取头值（同名多值用 `, ` 连接，大小写不敏感）。
fn header_value(headers : Array[(String, String)], name : String) -> String? {
  let wanted = name.to_lower()
  let values : Array[String] = []
  for header in headers {
    if header.0.to_lower() == wanted {
      values.push(header.1)
    }
  }
  if values.is_empty() {
    None
  } else {
    Some(values.join(", "))
  }
}

///|
/// 值比较：右值能当 JSON 解析就按 JSON 值比，否则按字符串比。
fn value_equals(actual : Json, expected : String) -> Bool {
  let text = expected.trim().to_owned()
  let parsed : Json? = try @json.parse(text[:]) catch {
    _ => None
  } noraise {
    j => Some(j)
  }
  match parsed {
    Some(j) => j == actual
    None => json_text(actual) == text
  }
}

///|
/// `contains`：数组看有没有元素等于它，字符串看子串，其它看文本包含。
fn json_contains(actual : Json, expected : String) -> Bool {
  match actual {
    Array(items) => {
      for item in items {
        if value_equals(item, expected) {
          return true
        }
      }
      json_text(actual).contains(expected)
    }
    _ => json_text(actual).contains(expected)
  }
}

///|
fn less_than(actual : String, limit : String) -> Bool {
  let a = @string.parse_double(actual.trim()) catch { _ => return false }
  let b = @string.parse_double(limit.trim()) catch { _ => return false }
  a < b
}

///|
/// JSON 值的文本形态（字符串给原文，数字不打 `.0`）。
fn json_text(value : Json) -> String {
  match value {
    String(s) => s
    Number(d, ..) =>
      if d == d.floor() && d.abs() < 1.0e15 {
        d.to_int64().to_string()
      } else {
        d.to_string()
      }
    True => "true"
    False => "false"
    Null => "null"
    _ => value.stringify()
  }
}

///|
/// JSON 路径取值：`$.a.b`、`$.a[0]`、`$['a b']`。
pub fn json_path(root : Json, path : String) -> Json? {
  let trimmed = path.trim()
  let body = if trimmed.has_prefix("$") { trimmed[1:] } else { trimmed[:] }
  let chars = body.to_array()
  let total = chars.length()
  let mut current = root
  let mut index = 0
  while index < total {
    let c = chars[index]
    if c == '.' {
      index = index + 1
      continue
    }
    if c == '[' {
      let mut end = index + 1
      while end < total && chars[end] != ']' {
        end = end + 1
      }
      if end >= total {
        return None
      }
      let inner = String::from_array(chars[index + 1:end]).trim().to_owned()
      index = end + 1
      if inner.length() >= 2 &&
        (
          (
            inner.code_unit_at(0) == '"' &&
            inner.code_unit_at(inner.length() - 1) == '"'
          ) ||
          (
            inner.code_unit_at(0) == '\'' &&
            inner.code_unit_at(inner.length() - 1) == '\''
          )
        ) {
        let key = inner[1:inner.length() - 1].to_owned()
        current = match step_key(current, key) {
          Some(next) => next
          None => return None
        }
      } else {
        let i = @string.parse_int(inner, radix=10) catch { _ => return None }
        current = match step_index(current, i) {
          Some(next) => next
          None => return None
        }
      }
      continue
    }
    let mut end = index
    while end < total && chars[end] != '.' && chars[end] != '[' {
      end = end + 1
    }
    let key = String::from_array(chars[index:end])
    index = end
    current = match step_key(current, key) {
      Some(next) => next
      None => return None
    }
  }
  Some(current)
}

///|
fn step_key(value : Json, key : String) -> Json? {
  match value {
    Object(m) => m.get(key)
    _ => None
  }
}

///|
fn step_index(value : Json, index : Int32) -> Json? {
  match value {
    Array(items) =>
      if index >= 0 && index < items.length() {
        Some(items[index])
      } else {
        None
      }
    _ => None
  }
}
