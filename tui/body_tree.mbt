///|
/// 请求体 JSON / XML 的可编辑树模型（纯函数、不碰终端 / IO）。
///
/// 编辑态以这棵树为真相，提交改动后统一序列化成正文文本；
/// 持久化仍写回 Postman 的 `raw + raw_language`。
///
/// 约定：
/// - 节点路径用「子下标序列」表示：根 `$`，第 i 个子节点 `$/i`；
///   与键名无关，重复键也不会撞。
/// - JSON 解析容忍值位置上的未加引号占位符 `{{var}}`（建成 `VarNode`），
///   字符串 `"{{var}}"` 仍保持 `StringNode`。
/// - XML 保留声明 / DTD / 注释 / CDATA / PI；序列化会规范化缩进与属性顺序。

///|
/// 正文树解析 / 序列化错误。
#derive(Debug)
suberror BodyTreeError {
  BodyTreeParseFailed(String)
}

///|
/// JSON 可编辑节点。
#derive(Eq, Debug)
pub(all) enum JsonNode {
  ObjectNode(Array[(String, JsonNode)])
  ArrayNode(Array[JsonNode])
  StringNode(String)
  NumberNode(String)
  BoolNode(Bool)
  NullNode
  /// 未加引号的 `{{var}}` 占位符（序列化时原样输出）
  VarNode(String)
}

///|
/// JSON 节点类型（类型菜单的候选项）。
#derive(Eq, Debug)
pub(all) enum JsonKind {
  StringKind
  NumberKind
  BoolKind
  NullKind
  ObjectKind
  ArrayKind
  VarKind
}

///|
pub fn JsonKind::label(self : JsonKind) -> String {
  match self {
    StringKind => "string"
    NumberKind => "number"
    BoolKind => "boolean"
    NullKind => "null"
    ObjectKind => "object"
    ArrayKind => "array"
    VarKind => "var"
  }
}

///|
pub fn JsonKind::from_label(label : String) -> JsonKind {
  match label.trim().to_lower() {
    "string" => StringKind
    "number" => NumberKind
    "boolean" | "bool" => BoolKind
    "null" => NullKind
    "object" => ObjectKind
    "array" => ArrayKind
    "var" | "variable" => VarKind
    _ => StringKind
  }
}

///|
pub fn json_kind_options() -> Array[String] {
  ["string", "number", "boolean", "null", "object", "array", "var"]
}

///|
pub fn JsonNode::kind(self : JsonNode) -> JsonKind {
  match self {
    ObjectNode(_) => ObjectKind
    ArrayNode(_) => ArrayKind
    StringNode(_) => StringKind
    NumberNode(_) => NumberKind
    BoolNode(_) => BoolKind
    NullNode => NullKind
    VarNode(_) => VarKind
  }
}

///|
/// XML 可编辑节点。
#derive(Eq, Debug)
pub(all) enum XmlNode {
  ElementNode(String, Array[(String, String)], Array[XmlNode])
  TextNode(String)
  CommentNode(String)
  CDataNode(String)
  PINode(String)
  RefNode(String)
}

///|
#derive(Eq, Debug)
pub(all) struct XmlTreeDoc {
  prolog : String?
  dtd : String?
  root : XmlNode
}

///|
#derive(Eq, Debug)
pub(all) enum BodyTreeData {
  JsonTree(JsonNode?)
  XmlTree(XmlTreeDoc?)
}

///|
/// 编辑态当前格式。
#derive(Eq, Debug)
pub(all) enum BodyTreeFormat {
  JsonFormat
  XmlFormat
}

///|
fn is_digit_char(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ws_char(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn hex_value(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'f' {
    Some(c.to_int() - 'a'.to_int() + 10)
  } else if c >= 'A' && c <= 'F' {
    Some(c.to_int() - 'A'.to_int() + 10)
  } else {
    None
  }
}

///|
fn hex_digit(n : Int32) -> Char {
  match n {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'a'
    11 => 'b'
    12 => 'c'
    13 => 'd'
    14 => 'e'
    _ => 'f'
  }
}

///|
fn int_to_char(code : Int32) -> Char {
  match code.to_char() {
    Some(c) => c
    None => '?'
  }
}

///|
/// JSON number 语法校验（RFC 8259）：可选 `-`、整数（不允许前导 0）、
/// 可选小数、可选指数。
pub fn is_valid_json_number(text : String) -> Bool {
  let chars = text.to_array()
  let n = chars.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  if chars[0] == '-' {
    i = 1
    if i >= n {
      return false
    }
  }
  if chars[i] == '0' {
    i = i + 1
  } else if chars[i] >= '1' && chars[i] <= '9' {
    i = i + 1
    while i < n && is_digit_char(chars[i]) {
      i = i + 1
    }
  } else {
    return false
  }
  if i < n && chars[i] == '.' {
    i = i + 1
    if i >= n || !is_digit_char(chars[i]) {
      return false
    }
    while i < n && is_digit_char(chars[i]) {
      i = i + 1
    }
  }
  if i < n && (chars[i] == 'e' || chars[i] == 'E') {
    i = i + 1
    if i < n && (chars[i] == '+' || chars[i] == '-') {
      i = i + 1
    }
    if i >= n || !is_digit_char(chars[i]) {
      return false
    }
    while i < n && is_digit_char(chars[i]) {
      i = i + 1
    }
  }
  i == n
}

///|
/// `{{var}}` 占位符语法：`{{` 开头、`}}` 结尾，中间非空且不含花括号。
pub fn is_valid_json_var(text : String) -> Bool {
  let trimmed = text.trim().to_owned()
  if !trimmed.has_prefix("{{") || !trimmed.has_suffix("}}") {
    return false
  }
  if trimmed.length() <= 4 {
    return false
  }
  let inner = trimmed[2:trimmed.length() - 2].to_owned()
  inner.trim() != "" && !inner.contains("{") && !inner.contains("}")
}

///|
/// JSON 字符串转义（不含两侧引号）。
pub fn json_escape_string(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => {
        let code = ch.to_int()
        if code < 0x20 {
          out.write_string("\\u00")
          out.write_char(hex_digit((code >> 4) & 0xF))
          out.write_char(hex_digit(code & 0xF))
        } else {
          out.write_char(ch)
        }
      }
    }
  }
  out.to_string()
}

///|
let max_json_tree_depth : Int32 = 128

///|
priv struct JsonParser {
  chars : Array[Char]
  mut pos : Int32
  mut depth : Int32
}

///|
fn JsonParser::peek(self : JsonParser) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn JsonParser::skip_ws(self : JsonParser) -> Unit {
  while self.pos < self.chars.length() && is_ws_char(self.chars[self.pos]) {
    self.pos = self.pos + 1
  }
}

///|
fn JsonParser::parse_value(self : JsonParser) -> JsonNode raise BodyTreeError {
  self.skip_ws()
  let ch = match self.peek() {
    Some(c) => c
    None => raise BodyTreeParseFailed("unexpected end of input")
  }
  match ch {
    '"' => StringNode(self.parse_string())
    '{' =>
      if self.pos + 1 < self.chars.length() && self.chars[self.pos + 1] == '{' {
        VarNode(self.parse_var())
      } else {
        self.parse_object()
      }
    '[' => self.parse_array()
    't' => {
      self.expect_word("true")
      BoolNode(true)
    }
    'f' => {
      self.expect_word("false")
      BoolNode(false)
    }
    'n' => {
      self.expect_word("null")
      NullNode
    }
    '-' => NumberNode(self.parse_number())
    c if is_digit_char(c) => NumberNode(self.parse_number())
    other =>
      raise BodyTreeParseFailed(
        "unexpected character '\{other}' at position \{self.pos}",
      )
  }
}

///|
fn JsonParser::expect_word(
  self : JsonParser,
  word : String,
) -> Unit raise BodyTreeError {
  let chars = word.to_array()
  for ch in chars {
    if self.pos >= self.chars.length() || self.chars[self.pos] != ch {
      raise BodyTreeParseFailed("expected '\{word}' at position \{self.pos}")
    }
    self.pos = self.pos + 1
  }
}

///|
fn JsonParser::parse_var(self : JsonParser) -> String raise BodyTreeError {
  let start = self.pos
  let out = StringBuilder()
  while self.pos < self.chars.length() {
    let ch = self.chars[self.pos]
    out.write_char(ch)
    self.pos = self.pos + 1
    if ch == '}' &&
      self.pos < self.chars.length() &&
      self.chars[self.pos] == '}' {
      out.write_char('}')
      self.pos = self.pos + 1
      let token = out.to_string()
      if !is_valid_json_var(token) {
        raise BodyTreeParseFailed("invalid variable at position \{start}")
      }
      return token
    }
  }
  raise BodyTreeParseFailed("unterminated variable at position \{start}")
}

///|
fn JsonParser::parse_string(self : JsonParser) -> String raise BodyTreeError {
  if self.pos >= self.chars.length() || self.chars[self.pos] != '"' {
    raise BodyTreeParseFailed("expected string at position \{self.pos}")
  }
  self.pos = self.pos + 1
  let out = StringBuilder()
  while self.pos < self.chars.length() {
    let ch = self.chars[self.pos]
    self.pos = self.pos + 1
    match ch {
      '"' => return out.to_string()
      '\\' => {
        if self.pos >= self.chars.length() {
          raise BodyTreeParseFailed("unterminated escape sequence")
        }
        let esc = self.chars[self.pos]
        self.pos = self.pos + 1
        match esc {
          '"' => out.write_char('"')
          '\\' => out.write_char('\\')
          '/' => out.write_char('/')
          'b' => out.write_char(int_to_char(8))
          'f' => out.write_char(int_to_char(12))
          'n' => out.write_char('\n')
          'r' => out.write_char('\r')
          't' => out.write_char('\t')
          'u' => {
            let code = self.parse_hex4()
            // 代理对：高位后面紧跟 \u 低位时合并
            if code >= 0xD800 &&
              code <= 0xDBFF &&
              self.pos + 1 < self.chars.length() &&
              self.chars[self.pos] == '\\' &&
              self.chars[self.pos + 1] == 'u' {
              let save = self.pos
              self.pos = self.pos + 2
              let low = self.parse_hex4()
              if low >= 0xDC00 && low <= 0xDFFF {
                let combined = 0x10000 +
                  ((code - 0xD800) << 10) +
                  (low - 0xDC00)
                out.write_char(int_to_char(combined))
              } else {
                self.pos = save
                out.write_char(int_to_char(code))
              }
            } else {
              out.write_char(int_to_char(code))
            }
          }
          _ =>
            raise BodyTreeParseFailed(
              "invalid escape at position \{self.pos - 1}",
            )
        }
      }
      c if c.to_int() < 0x20 =>
        raise BodyTreeParseFailed(
          "control character in string at position \{self.pos - 1}",
        )
      _ => out.write_char(ch)
    }
  }
  raise BodyTreeParseFailed("unterminated string")
}

///|
fn JsonParser::parse_hex4(self : JsonParser) -> Int32 raise BodyTreeError {
  let mut value = 0
  for i = 0; i < 4; i = i + 1 {
    if self.pos >= self.chars.length() {
      raise BodyTreeParseFailed("truncated \\u escape")
    }
    match hex_value(self.chars[self.pos]) {
      Some(v) => {
        value = value * 16 + v
        self.pos = self.pos + 1
      }
      None =>
        raise BodyTreeParseFailed("invalid \\u escape at position \{self.pos}")
    }
  }
  value
}

///|
fn JsonParser::parse_number(self : JsonParser) -> String raise BodyTreeError {
  let start = self.pos
  let out = StringBuilder()
  if self.pos < self.chars.length() && self.chars[self.pos] == '-' {
    out.write_char('-')
    self.pos = self.pos + 1
  }
  while self.pos < self.chars.length() && is_digit_char(self.chars[self.pos]) {
    out.write_char(self.chars[self.pos])
    self.pos = self.pos + 1
  }
  if self.pos < self.chars.length() && self.chars[self.pos] == '.' {
    out.write_char('.')
    self.pos = self.pos + 1
    while self.pos < self.chars.length() && is_digit_char(self.chars[self.pos]) {
      out.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
  }
  if self.pos < self.chars.length() &&
    (self.chars[self.pos] == 'e' || self.chars[self.pos] == 'E') {
    out.write_char(self.chars[self.pos])
    self.pos = self.pos + 1
    if self.pos < self.chars.length() &&
      (self.chars[self.pos] == '+' || self.chars[self.pos] == '-') {
      out.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
    while self.pos < self.chars.length() && is_digit_char(self.chars[self.pos]) {
      out.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
  }
  let token = out.to_string()
  if !is_valid_json_number(token) {
    raise BodyTreeParseFailed("invalid number at position \{start}")
  }
  token
}

///|
fn JsonParser::parse_object(self : JsonParser) -> JsonNode raise BodyTreeError {
  if self.depth >= max_json_tree_depth {
    raise BodyTreeParseFailed(
      "JSON nesting too deep (> \{max_json_tree_depth})",
    )
  }
  self.depth = self.depth + 1
  defer {
    self.depth = self.depth - 1
  }
  self.pos = self.pos + 1
  let entries : Array[(String, JsonNode)] = []
  self.skip_ws()
  if self.pos < self.chars.length() && self.chars[self.pos] == '}' {
    self.pos = self.pos + 1
    return ObjectNode(entries)
  }
  while true {
    self.skip_ws()
    let key = self.parse_string()
    self.skip_ws()
    if self.pos >= self.chars.length() || self.chars[self.pos] != ':' {
      raise BodyTreeParseFailed("expected ':' at position \{self.pos}")
    }
    self.pos = self.pos + 1
    let value = self.parse_value()
    entries.push((key, value))
    self.skip_ws()
    if self.pos >= self.chars.length() {
      raise BodyTreeParseFailed("unterminated object")
    }
    let sep = self.chars[self.pos]
    if sep == ',' {
      self.pos = self.pos + 1
      continue
    }
    if sep == '}' {
      self.pos = self.pos + 1
      return ObjectNode(entries)
    }
    raise BodyTreeParseFailed("expected ',' or '}' at position \{self.pos}")
  }
  ObjectNode(entries)
}

///|
fn JsonParser::parse_array(self : JsonParser) -> JsonNode raise BodyTreeError {
  if self.depth >= max_json_tree_depth {
    raise BodyTreeParseFailed(
      "JSON nesting too deep (> \{max_json_tree_depth})",
    )
  }
  self.depth = self.depth + 1
  defer {
    self.depth = self.depth - 1
  }
  self.pos = self.pos + 1
  let items : Array[JsonNode] = []
  self.skip_ws()
  if self.pos < self.chars.length() && self.chars[self.pos] == ']' {
    self.pos = self.pos + 1
    return ArrayNode(items)
  }
  while true {
    let value = self.parse_value()
    items.push(value)
    self.skip_ws()
    if self.pos >= self.chars.length() {
      raise BodyTreeParseFailed("unterminated array")
    }
    let sep = self.chars[self.pos]
    if sep == ',' {
      self.pos = self.pos + 1
      continue
    }
    if sep == ']' {
      self.pos = self.pos + 1
      return ArrayNode(items)
    }
    raise BodyTreeParseFailed("expected ',' or ']' at position \{self.pos}")
  }
  ArrayNode(items)
}

///|
/// 解析 JSON 文本为可编辑树；空文本返回 `Err`，由调用方处理空态。
pub fn parse_json_tree(text : String) -> Result[JsonNode, String] {
  if text.trim().is_empty() {
    return Err("empty JSON body")
  }
  let parser = { chars: text.to_array(), pos: 0, depth: 0, }
  let node = parser.parse_value() catch {
    BodyTreeParseFailed(message) => return Err(message)
  }
  parser.skip_ws()
  if parser.pos < parser.chars.length() {
    return Err("unexpected trailing content at position \{parser.pos}")
  }
  Ok(node)
}

///|
/// JSON 树 → 规范文本（2 空格缩进）。
pub fn serialize_json_tree(node : JsonNode) -> String {
  let out = StringBuilder()
  write_json_node(out, node, 0)
  out.to_string()
}

///|
fn write_json_indent(out : StringBuilder, depth : Int32) -> Unit {
  for i = 0; i < depth * 2; i = i + 1 {
    out.write_char(' ')
  }
}

///|
fn write_json_node(out : StringBuilder, node : JsonNode, depth : Int32) -> Unit {
  match node {
    ObjectNode(entries) =>
      if entries.is_empty() {
        out.write_string("{}")
      } else {
        out.write_string("{\n")
        for index, entry in entries {
          let (key, value) = entry
          write_json_indent(out, depth + 1)
          out.write_char('"')
          out.write_string(json_escape_string(key))
          out.write_string("\": ")
          write_json_node(out, value, depth + 1)
          if index + 1 < entries.length() {
            out.write_char(',')
          }
          out.write_char('\n')
        }
        write_json_indent(out, depth)
        out.write_char('}')
      }
    ArrayNode(items) =>
      if items.is_empty() {
        out.write_string("[]")
      } else {
        out.write_string("[\n")
        for index, item in items {
          write_json_indent(out, depth + 1)
          write_json_node(out, item, depth + 1)
          if index + 1 < items.length() {
            out.write_char(',')
          }
          out.write_char('\n')
        }
        write_json_indent(out, depth)
        out.write_char(']')
      }
    StringNode(text) => {
      out.write_char('"')
      out.write_string(json_escape_string(text))
      out.write_char('"')
    }
    NumberNode(text) => out.write_string(text)
    BoolNode(value) => out.write_string(if value { "true" } else { "false" })
    NullNode => out.write_string("null")
    VarNode(token) => out.write_string(token)
  }
}

///|
/// 节点路径拆成子下标序列（`$/0/2` → `[0, 2]`，根 `$` → `[]`）。
pub fn tree_path_segments(path : String) -> Array[Int32] {
  let out : Array[Int32] = []
  if path == "" || path == "$" {
    return out
  }
  let rest = if path.has_prefix("$/") {
    path[2:].to_owned()
  } else {
    return out
  }
  for piece in rest.split("/") {
    if piece == "" {
      continue
    }
    let mut value : Int32 = 0
    let mut ok = true
    for ch in piece.to_owned() {
      if is_digit_char(ch) {
        value = value * 10 + (ch.to_int() - '0'.to_int())
      } else {
        ok = false
        break
      }
    }
    if ok {
      out.push(value)
    }
  }
  out
}

///|
pub fn tree_child_path(path : String, index : Int32) -> String {
  "\{path}/\{index}"
}

///|
pub fn tree_parent_path(path : String) -> String? {
  match path.rev_find("/") {
    Some(idx) if idx > 0 => Some(path[:idx].to_owned())
    _ => None
  }
}

///|
pub fn tree_last_index(path : String) -> Int32? {
  let segments = tree_path_segments(path)
  if segments.is_empty() {
    None
  } else {
    Some(segments[segments.length() - 1])
  }
}

///|
pub fn json_node_at(root : JsonNode, path : String) -> JsonNode? {
  let segments = tree_path_segments(path)
  let mut current : JsonNode? = Some(root)
  for index in segments {
    current = match current {
      None => None
      Some(ObjectNode(entries)) =>
        if index >= 0 && index < entries.length() {
          Some(entries[index].1)
        } else {
          None
        }
      Some(ArrayNode(items)) =>
        if index >= 0 && index < items.length() {
          Some(items[index])
        } else {
          None
        }
      Some(_) => None
    }
  }
  current
}

///|
fn json_replace_in(
  node : JsonNode,
  segments : Array[Int32],
  pos : Int32,
  replacement : JsonNode,
) -> JsonNode {
  if pos >= segments.length() {
    return replacement
  }
  let index = segments[pos]
  match node {
    ObjectNode(entries) => {
      let out : Array[(String, JsonNode)] = []
      for i, entry in entries {
        if i == index {
          out.push(
            (entry.0, json_replace_in(entry.1, segments, pos + 1, replacement)),
          )
        } else {
          out.push(entry)
        }
      }
      ObjectNode(out)
    }
    ArrayNode(items) => {
      let out : Array[JsonNode] = []
      for i, item in items {
        if i == index {
          out.push(json_replace_in(item, segments, pos + 1, replacement))
        } else {
          out.push(item)
        }
      }
      ArrayNode(out)
    }
    other => other
  }
}

///|
pub fn json_replace_at(
  root : JsonNode,
  path : String,
  replacement : JsonNode,
) -> JsonNode {
  let segments = tree_path_segments(path)
  json_replace_in(root, segments, 0, replacement)
}

///|
fn json_remove_child_in(
  node : JsonNode,
  segments : Array[Int32],
  pos : Int32,
  target : Int32,
) -> JsonNode {
  match node {
    ObjectNode(entries) => {
      let out : Array[(String, JsonNode)] = []
      for i, entry in entries {
        if pos + 1 < segments.length() && i == segments[pos] {
          out.push(
            (entry.0, json_remove_child_in(entry.1, segments, pos + 1, target)),
          )
        } else if pos + 1 >= segments.length() && i == target {
          continue
        } else {
          out.push(entry)
        }
      }
      ObjectNode(out)
    }
    ArrayNode(items) => {
      let out : Array[JsonNode] = []
      for i, item in items {
        if pos + 1 < segments.length() && i == segments[pos] {
          out.push(json_remove_child_in(item, segments, pos + 1, target))
        } else if pos + 1 >= segments.length() && i == target {
          continue
        } else {
          out.push(item)
        }
      }
      ArrayNode(out)
    }
    other => other
  }
}

///|
/// 删除 `path` 指向的节点；根节点不可删（原样返回）。
pub fn json_delete_at(root : JsonNode, path : String) -> JsonNode {
  let segments = tree_path_segments(path)
  if segments.is_empty() {
    return root
  }
  let target = segments[segments.length() - 1]
  json_remove_child_in(root, segments, 0, target)
}

///|
fn json_add_child_in(
  node : JsonNode,
  segments : Array[Int32],
  pos : Int32,
  key : String?,
  value : JsonNode,
) -> JsonNode {
  if pos >= segments.length() {
    return match node {
      ObjectNode(entries) => {
        let out = entries.copy()
        out.push((key.unwrap_or("new_key"), value))
        ObjectNode(out)
      }
      ArrayNode(items) => {
        let out = items.copy()
        out.push(value)
        ArrayNode(out)
      }
      other => other
    }
  }
  let index = segments[pos]
  match node {
    ObjectNode(entries) => {
      let out : Array[(String, JsonNode)] = []
      for i, entry in entries {
        if i == index {
          out.push(
            (entry.0, json_add_child_in(entry.1, segments, pos + 1, key, value)),
          )
        } else {
          out.push(entry)
        }
      }
      ObjectNode(out)
    }
    ArrayNode(items) => {
      let out : Array[JsonNode] = []
      for i, item in items {
        if i == index {
          out.push(json_add_child_in(item, segments, pos + 1, key, value))
        } else {
          out.push(item)
        }
      }
      ArrayNode(out)
    }
    other => other
  }
}

///|
/// 给对象容器追加成员；给数组容器追加元素。
pub fn json_add_child_at(
  root : JsonNode,
  container_path : String,
  key : String?,
  value : JsonNode,
) -> JsonNode {
  let segments = tree_path_segments(container_path)
  json_add_child_in(root, segments, 0, key, value)
}

///|
/// 在对象里生成不冲突的候选键：`new_key` / `new_key_2` / `new_key_3`…
pub fn json_unique_key(node : JsonNode, base : String) -> String {
  match node {
    ObjectNode(entries) => {
      let mut candidate = base
      let mut suffix = 2
      while entries.any(fn(entry) { entry.0 == candidate }) {
        candidate = "\{base}_\{suffix}"
        suffix = suffix + 1
      }
      candidate
    }
    _ => base
  }
}

///|
/// 把节点转换成目标标量 / 容器类型：
/// 标量之间尽量保留文本，容器与标量互转给对应默认值。
pub fn json_convert_node(node : JsonNode, kind : JsonKind) -> JsonNode {
  match kind {
    StringKind =>
      StringNode(
        match node {
          StringNode(text) => text
          NumberNode(text) => text
          BoolNode(value) => if value { "true" } else { "false" }
          VarNode(text) => text
          _ => ""
        },
      )
    NumberKind =>
      NumberNode(
        match node {
          NumberNode(text) => text
          StringNode(text) =>
            if is_valid_json_number(text) {
              text
            } else {
              "0"
            }
          _ => "0"
        },
      )
    BoolKind =>
      BoolNode(
        match node {
          BoolNode(value) => value
          StringNode(text) => text.trim().to_lower() == "true"
          _ => true
        },
      )
    NullKind => NullNode
    ObjectKind =>
      match node {
        ObjectNode(_) => node
        _ => ObjectNode([])
      }
    ArrayKind =>
      match node {
        ArrayNode(_) => node
        _ => ArrayNode([])
      }
    VarKind =>
      VarNode(
        match node {
          VarNode(text) => text
          StringNode(text) if is_valid_json_var(text) => text
          _ => "{{var}}"
        },
      )
  }
}

///|
/// 校验某格文本是否允许提交到当前 JSON 节点类型。
pub fn validate_json_cell(kind : JsonKind, text : String) -> String? {
  match kind {
    NumberKind =>
      if is_valid_json_number(text.trim().to_owned()) {
        None
      } else {
        Some("invalid number")
      }
    VarKind =>
      if is_valid_json_var(text) {
        None
      } else {
        Some("invalid variable")
      }
    _ => None
  }
}

///|
// ============================== XML =====================================

///|
fn xml_escape_text(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn xml_escape_attr(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// XML 标签名 / 属性名合法性（编辑器用的保守规则）：
/// 非空，不含空白与 `< > / = " ' &`。
pub fn is_valid_xml_name(name : String) -> Bool {
  let trimmed = name.trim().to_owned()
  if trimmed == "" || trimmed != name {
    return false
  }
  for ch in name {
    match ch {
      ' ' | '\t' | '\n' | '\r' | '<' | '>' | '/' | '=' | '"' | '\'' | '&' =>
        return false
      _ => ()
    }
  }
  true
}

///|
fn xml_decode_entities(text : String) -> String {
  let chars = text.to_array()
  let out = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '&' {
      let mut j = i + 1
      while j < chars.length() && chars[j] != ';' && j - i <= 12 {
        j = j + 1
      }
      if j < chars.length() && chars[j] == ';' && j > i + 1 {
        let token = xml_slice_chars(chars, i + 1, j)
        match token {
          "amp" => out.write_char('&')
          "lt" => out.write_char('<')
          "gt" => out.write_char('>')
          "quot" => out.write_char('"')
          "apos" => out.write_char('\'')
          _ =>
            if token.has_prefix("#") {
              let digits = token[1:].to_owned()
              let (value, ok) = if digits.has_prefix("x") ||
                digits.has_prefix("X") {
                let mut acc = 0
                let mut good = true
                for ch in digits[1:].to_owned() {
                  match hex_value(ch) {
                    Some(v) => acc = acc * 16 + v
                    None => {
                      good = false
                      break
                    }
                  }
                }
                (acc, good)
              } else {
                let mut acc = 0
                let mut good = true
                for ch in digits {
                  if is_digit_char(ch) {
                    acc = acc * 10 + (ch.to_int() - '0'.to_int())
                  } else {
                    good = false
                    break
                  }
                }
                (acc, good)
              }
              if ok {
                out.write_char(int_to_char(value))
              } else {
                out.write_char('&')
                out.write_string(token)
                out.write_char(';')
              }
            } else {
              out.write_char('&')
              out.write_string(token)
              out.write_char(';')
            }
        }
        i = j + 1
        continue
      }
    }
    out.write_char(chars[i])
    i = i + 1
  }
  out.to_string()
}

///|
fn xml_slice_chars(chars : Array[Char], start : Int32, end : Int32) -> String {
  let out = StringBuilder()
  for i = start; i < end; i = i + 1 {
    out.write_char(chars[i])
  }
  out.to_string()
}

///|
fn xml_element_to_node(elem : @xml.XMLElement) -> XmlNode {
  let attrs : Array[(String, String)] = []
  for key, value in elem.attributes {
    attrs.push((key, xml_decode_entities(value)))
  }
  let children : Array[XmlNode] = []
  for child in elem.children {
    match child {
      @xml.XMLChildren::Element(sub) => children.push(xml_element_to_node(sub))
      @xml.XMLChildren::Text(text) => {
        let trimmed = text.trim().to_owned()
        if trimmed != "" {
          children.push(TextNode(trimmed))
        }
      }
      @xml.XMLChildren::Comment(comment) => children.push(CommentNode(comment))
      @xml.XMLChildren::CDATA(cdata) => children.push(CDataNode(cdata))
      @xml.XMLChildren::PI(pi) => children.push(PINode(pi))
      @xml.XMLChildren::Reference(ref_name) =>
        children.push(
          RefNode(
            if ref_name.has_prefix("&") {
              ref_name
            } else if ref_name.has_prefix("#") {
              "&" + ref_name
            } else {
              "&" + ref_name + ";"
            },
          ),
        )
      @xml.XMLChildren::WhiteSpace(_) => ()
    }
  }
  ElementNode(elem.name, attrs, children)
}

///|
/// 解析 XML 文本为可编辑树；空文本 / 非良构 XML 返回 `Err`。
pub fn parse_xml_tree(text : String) -> Result[XmlTreeDoc, String] {
  if text.trim().is_empty() {
    return Err("empty XML body")
  }
  if should_skip_xml_parse(text) {
    return Err("XML is too large or looks like HTML")
  }
  match @xml.xml_from_string(text) {
    None => return Err("invalid XML")
    Some(doc) => {
      let trimmed = text.trim()
      let prolog = if trimmed.has_prefix("<?xml") {
        match trimmed.find("?>") {
          Some(end_idx) => Some(trimmed[:end_idx + 2].to_owned())
          None => None
        }
      } else {
        None
      }
      let dtd = match doc.dtd {
        Some(d) => Some(d.to_string())
        None => None
      }
      Ok({ prolog, dtd, root: xml_element_to_node(doc.root), })
    }
  }
}

///|
fn xml_attrs_text(attrs : Array[(String, String)]) -> String {
  let out = StringBuilder()
  for (key, value) in attrs {
    out.write_char(' ')
    out.write_string(key)
    out.write_string("=\"")
    out.write_string(xml_escape_attr(value))
    out.write_char('"')
  }
  out.to_string()
}

///|
fn xml_emit_node(lines : Array[String], node : XmlNode, depth : Int32) -> Unit {
  let indent = spaces(depth * 2)
  match node {
    ElementNode(name, attrs, children) => {
      let open = "<" + name + xml_attrs_text(attrs)
      match children {
        [] => lines.push(indent + open + "/>")
        [TextNode(text)] if !text.contains("\n") =>
          lines.push(
            indent + open + ">" + xml_escape_text(text) + "</" + name + ">",
          )
        _ => {
          lines.push(indent + open + ">")
          for child in children {
            xml_emit_node(lines, child, depth + 1)
          }
          lines.push(indent + "</" + name + ">")
        }
      }
    }
    TextNode(text) =>
      for line in text.split("\n") {
        let trimmed = line.to_owned().trim().to_owned()
        if trimmed != "" {
          lines.push(indent + xml_escape_text(trimmed))
        }
      }
    CommentNode(comment) =>
      lines.push(indent + "<!-- " + comment.trim().to_owned() + " -->")
    CDataNode(cdata) => lines.push(indent + "<![CDATA[" + cdata + "]]>")
    PINode(pi) => lines.push(indent + "<?" + pi.trim().to_owned() + "?>")
    RefNode(ref_name) => lines.push(indent + ref_name)
  }
}

///|
/// XML 树 → 规范文本（2 空格缩进，自动转义）。
pub fn serialize_xml_tree(doc : XmlTreeDoc) -> String {
  let lines : Array[String] = []
  match doc.prolog {
    Some(prolog) => lines.push(prolog)
    None => ()
  }
  match doc.dtd {
    Some(dtd) => lines.push(dtd)
    None => ()
  }
  xml_emit_node(lines, doc.root, 0)
  lines.join("\n")
}

///|
pub fn xml_node_at(root : XmlNode, path : String) -> XmlNode? {
  let segments = tree_path_segments(path)
  let mut current : XmlNode? = Some(root)
  for index in segments {
    current = match current {
      None => None
      Some(ElementNode(_, _, children)) =>
        if index >= 0 && index < children.length() {
          Some(children[index])
        } else {
          None
        }
      Some(_) => None
    }
  }
  current
}

///|
fn xml_replace_in(
  node : XmlNode,
  segments : Array[Int32],
  pos : Int32,
  replacement : XmlNode,
) -> XmlNode {
  if pos >= segments.length() {
    return replacement
  }
  match node {
    ElementNode(name, attrs, children) => {
      let index = segments[pos]
      let out : Array[XmlNode] = []
      for i, child in children {
        if i == index {
          out.push(xml_replace_in(child, segments, pos + 1, replacement))
        } else {
          out.push(child)
        }
      }
      ElementNode(name, attrs, out)
    }
    other => other
  }
}

///|
pub fn xml_replace_at(
  doc : XmlTreeDoc,
  path : String,
  replacement : XmlNode,
) -> XmlTreeDoc {
  let segments = tree_path_segments(path)
  let root = xml_replace_in(doc.root, segments, 0, replacement)
  { ..doc, root, }
}

///|
fn xml_add_child_in(
  node : XmlNode,
  segments : Array[Int32],
  pos : Int32,
  child : XmlNode,
) -> XmlNode {
  if pos >= segments.length() {
    return match node {
      ElementNode(name, attrs, children) => {
        let out = children.copy()
        out.push(child)
        ElementNode(name, attrs, out)
      }
      other => other
    }
  }
  match node {
    ElementNode(name, attrs, children) => {
      let index = segments[pos]
      let out : Array[XmlNode] = []
      for i, item in children {
        if i == index {
          out.push(xml_add_child_in(item, segments, pos + 1, child))
        } else {
          out.push(item)
        }
      }
      ElementNode(name, attrs, out)
    }
    other => other
  }
}

///|
pub fn xml_add_child_at(
  doc : XmlTreeDoc,
  parent_path : String,
  child : XmlNode,
) -> XmlTreeDoc {
  let segments = tree_path_segments(parent_path)
  let root = xml_add_child_in(doc.root, segments, 0, child)
  { ..doc, root, }
}

///|
fn xml_remove_child_in(
  node : XmlNode,
  segments : Array[Int32],
  pos : Int32,
  target : Int32,
) -> XmlNode {
  match node {
    ElementNode(name, attrs, children) => {
      let out : Array[XmlNode] = []
      for i, child in children {
        if pos + 1 < segments.length() && i == segments[pos] {
          out.push(xml_remove_child_in(child, segments, pos + 1, target))
        } else if pos + 1 >= segments.length() && i == target {
          continue
        } else {
          out.push(child)
        }
      }
      ElementNode(name, attrs, out)
    }
    other => other
  }
}

///|
/// 删除 `path` 指向的非根节点；根元素不可删（原样返回）。
pub fn xml_delete_at(doc : XmlTreeDoc, path : String) -> XmlTreeDoc {
  let segments = tree_path_segments(path)
  if segments.is_empty() {
    return doc
  }
  let target = segments[segments.length() - 1]
  let root = xml_remove_child_in(doc.root, segments, 0, target)
  { ..doc, root, }
}

///|
fn xml_modify_element_in(
  node : XmlNode,
  segments : Array[Int32],
  pos : Int32,
  action : (String, Array[(String, String)], Array[XmlNode]) -> XmlNode,
) -> XmlNode {
  match node {
    ElementNode(name, attrs, children) => {
      if pos >= segments.length() {
        return action(name, attrs, children)
      }
      let index = segments[pos]
      let out : Array[XmlNode] = []
      for i, child in children {
        if i == index {
          out.push(xml_modify_element_in(child, segments, pos + 1, action))
        } else {
          out.push(child)
        }
      }
      ElementNode(name, attrs, out)
    }
    other => other
  }
}

///|
fn xml_set_attr_at(
  doc : XmlTreeDoc,
  elem_path : String,
  attr_index : Int32,
  attr_name : String?,
  attr_value : String?,
) -> XmlTreeDoc {
  let segments = tree_path_segments(elem_path)
  let root = xml_modify_element_in(doc.root, segments, 0, fn(
    name,
    attrs,
    children,
  ) {
    let out : Array[(String, String)] = []
    for i, attr in attrs {
      if i == attr_index {
        out.push((attr_name.unwrap_or(attr.0), attr_value.unwrap_or(attr.1)))
      } else {
        out.push(attr)
      }
    }
    ElementNode(name, out, children)
  })
  { ..doc, root, }
}

///|
pub fn xml_set_attr_name(
  doc : XmlTreeDoc,
  elem_path : String,
  attr_index : Int32,
  name : String,
) -> XmlTreeDoc {
  xml_set_attr_at(doc, elem_path, attr_index, Some(name), None)
}

///|
pub fn xml_set_attr_value(
  doc : XmlTreeDoc,
  elem_path : String,
  attr_index : Int32,
  value : String,
) -> XmlTreeDoc {
  xml_set_attr_at(doc, elem_path, attr_index, None, Some(value))
}

///|
pub fn xml_add_attr_at(
  doc : XmlTreeDoc,
  elem_path : String,
  name : String,
  value : String,
) -> XmlTreeDoc {
  let segments = tree_path_segments(elem_path)
  let root = xml_modify_element_in(doc.root, segments, 0, fn(
    node_name,
    attrs,
    children,
  ) {
    let attrs_out = attrs.copy()
    attrs_out.push((name, value))
    ElementNode(node_name, attrs_out, children)
  })
  { ..doc, root, }
}

///|
pub fn xml_delete_attr_at(
  doc : XmlTreeDoc,
  elem_path : String,
  attr_index : Int32,
) -> XmlTreeDoc {
  let segments = tree_path_segments(elem_path)
  let root = xml_modify_element_in(doc.root, segments, 0, fn(
    node_name,
    attrs,
    children,
  ) {
    let attrs_out : Array[(String, String)] = []
    for i, attr in attrs {
      if i != attr_index {
        attrs_out.push(attr)
      }
    }
    ElementNode(node_name, attrs_out, children)
  })
  { ..doc, root, }
}

///|
/// XML 元素下是否已有同名属性。
pub fn xml_has_attr(
  attrs : Array[(String, String)],
  name : String,
  ignore_index~ : Int32 = -1,
) -> Bool {
  for i, attr in attrs {
    if i != ignore_index && attr.0 == name {
      return true
    }
  }
  false
}
