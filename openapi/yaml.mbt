///|
/// YAML → `Json`：直接吃 `moonbit-community/yaml` 的事件流，自己拼 `Json`。
///
/// 不走 `@yaml.Yaml::to_json()`，因为它有两处会直接把人劝退：
///
/// 1. 映射键不是字符串就整个文档报错（`yaml.mbt doesn't support non-string key`）；
///    OpenAPI 里 `responses: { 200: ... }`（未加引号的 200）非常常见。
/// 2. `BadValue` 会 panic（比如 `*alias` 指向不存在的锚点）。
///
/// 事件流是稳定的公开接口，所以这里自己维护一个容器栈：`Json` 数组 / 对象。
/// 锚点别名（`&anchor` / `*alias`）也一并接上，不会退化成 null。

///|
let max_yaml_depth : Int32 = 128

///|
let max_yaml_nodes : Int32 = 200_000

///|
priv struct Loader {
  /// 容器栈：每层是一个还没收尾的 `Json` 数组或对象
  stack : Array[Json]
  /// 每层的待填键。`Some(k)` = 下一个值填到 `k` 上；`None` = 下一个标量是键
  keys : Array[String?]
  /// 每层容器的锚点 id（`> 0` 才登记）
  ids : Array[Int32]
  /// 每层容器累计展开节点权重（防 YAML 别名指数爆炸）
  weights : Array[Int32]
  anchors : Map[Int32, Json]
  anchor_weights : Map[Int32, Int32]
  mut total_nodes : Int32
  mut error : String?
  docs : Array[Json]
}

///|
fn Loader::new() -> Loader {
  {
    stack: [],
    keys: [],
    ids: [],
    weights: [],
    anchors: Map([]),
    anchor_weights: Map([]),
    total_nodes: 0,
    error: None,
    docs: [],
  }
}

///|
fn Loader::charge(self : Loader, nodes : Int32) -> Bool {
  if self.error is Some(_) {
    return false
  }
  let next = self.total_nodes.to_int64() + nodes.to_int64()
  if next > max_yaml_nodes.to_int64() {
    self.error = Some(
      "yaml document exceeds maximum expanded size (\{max_yaml_nodes} nodes)",
    )
    return false
  }
  self.total_nodes = next.to_int()
  true
}

///|
/// 标量按 YAML 1.2 core schema 推断：纯量（plain）才猜类型，
/// 引号 / 块标量一律当字符串。
fn scalar_of(value : String, style : @yaml.TScalarStyle) -> Json {
  match style {
    @yaml.TScalarStyle::Plain => ()
    _ => return Json::string(value)
  }
  match value {
    "" | "~" | "null" | "Null" | "NULL" => return Json::null()
    "true" | "True" | "TRUE" => return Json::boolean(true)
    "false" | "False" | "FALSE" => return Json::boolean(false)
    _ => ()
  }
  let digits = match value {
    ['+', .. rest] | ['-', .. rest] => rest
    _ => value
  }
  if digits != "" && digits.iter().all(fn(c) { c.is_ascii_digit() }) {
    let parsed : Int64? = try @string.parse_int64(value) catch {
      _ => None
    } noraise {
      i => Some(i)
    }
    match parsed {
      Some(i) => return Json::number(i.to_double(), repr=value)
      None => ()
    }
  }
  match float_of(value) {
    Some(d) => Json::number(d, repr=value)
    None => Json::string(value)
  }
}

///|
fn float_of(v : String) -> Double? {
  match v {
    ".inf" | ".Inf" | ".INF" | "+.inf" | "+.Inf" | "+.INF" =>
      Some(@double.infinity)
    "-.inf" | "-.Inf" | "-.INF" => Some(@double.neg_infinity)
    ".nan" | ".NaN" | ".NAN" | "+.nan" => Some(@double.not_a_number)
    _ =>
      // 至少得带个数字，否则 `parse_double("e")` 这类会误判
      if v.iter().any(fn(c) { c.is_ascii_digit() }) {
        try @string.parse_double(v) catch {
          _ => None
        } noraise {
          d => Some(d)
        }
      } else {
        None
      }
  }
}

///|
/// 把值放进当前容器：数组追加、对象填到待填键上。
fn Loader::insert(self : Loader, v : Json, weight : Int32) -> Unit {
  if self.error is Some(_) {
    return
  }
  match self.stack.last() {
    None => self.docs.push(v)
    Some(Array(arr)) => {
      arr.push(v)
      let top = self.weights.length() - 1
      let sum = self.weights[top].to_int64() + weight.to_int64()
      self.weights[top] = if sum > max_yaml_nodes.to_int64() {
        max_yaml_nodes + 1
      } else {
        sum.to_int()
      }
    }
    Some(Object(m)) =>
      match self.keys.last() {
        Some(Some(k)) => {
          m.set(k, v)
          self.keys[self.keys.length() - 1] = None
          let top = self.weights.length() - 1
          let sum = self.weights[top].to_int64() + weight.to_int64()
          self.weights[top] = if sum > max_yaml_nodes.to_int64() {
            max_yaml_nodes + 1
          } else {
            sum.to_int()
          }
        }
        _ => ()
      }
    _ => ()
  }
}

///|
fn Loader::push(self : Loader, node : Json, id : Int32) -> Unit {
  if !self.charge(1) {
    return
  }
  if self.stack.length() >= max_yaml_depth {
    self.error = Some("yaml nesting too deep (> \{max_yaml_depth})")
    return
  }
  self.stack.push(node)
  self.keys.push(None)
  self.ids.push(id)
  self.weights.push(1)
}

///|
/// 收尾一层容器：登记锚点，再插进上层。
fn Loader::pop(self : Loader) -> Unit {
  if self.error is Some(_) {
    return
  }
  match self.stack.pop() {
    Some(node) => {
      let weight = self.weights.pop().unwrap_or(1)
      match self.ids.pop() {
        Some(id) =>
          if id > 0 {
            self.anchors.set(id, node)
            self.anchor_weights.set(id, weight)
          }
        None => ()
      }
      ignore(self.keys.pop())
      self.insert(node, weight)
    }
    None => ()
  }
}

///|
impl @yaml.MarkedEventReceiver for Loader with fn on_event(self, ev, _mark) {
  if self.error is Some(_) {
    return
  }
  match ev {
    @yaml.Event::StreamStart
    | @yaml.Event::StreamEnd
    | @yaml.Event::DocumentStart
    | @yaml.Event::DocumentEnd => ()
    @yaml.Event::MappingStart(id~, ..) => self.push(Json::object(Map([])), id)
    @yaml.Event::MappingEnd => self.pop()
    @yaml.Event::SequenceStart(id~, ..) => self.push(Json::array([]), id)
    @yaml.Event::SequenceEnd => self.pop()
    @yaml.Event::Scalar(value~, style~, id~, ..) => {
      let pending : String? = match self.keys.last() {
        Some(k) => k
        None => None
      }
      match (self.stack.last(), pending) {
        (Some(Object(_)), None) =>
          if self.charge(1) {
            self.keys[self.keys.length() - 1] = Some(value)
          }
        _ => {
          if !self.charge(1) {
            return
          }
          let v = scalar_of(value, style)
          if id > 0 {
            self.anchors.set(id, v)
            self.anchor_weights.set(id, 1)
          }
          self.insert(v, 1)
        }
      }
    }
    @yaml.Event::Alias(id~) =>
      match self.anchors.get(id) {
        Some(v) => {
          let w = self.anchor_weights.get(id).unwrap_or(1)
          if !self.charge(w) {
            return
          }
          self.insert(v, w)
        }
        None => {
          if !self.charge(1) {
            return
          }
          self.insert(Json::null(), 1)
        }
      }
  }
}

///|
/// YAML 文本 → 每份文档一个 `Json`。语法错误或超限炸弹抛 `DocumentError`。
fn yaml_to_json(text : StringView) -> Array[Json] raise DocumentError {
  let loader = Loader::new()
  let parser = @yaml.Parser::Parser(text)
  parser.load(loader, true) catch {
    err =>
      raise InvalidDocument("neither JSON nor YAML: " + yaml_error_text(err))
  }
  match loader.error {
    Some(msg) => raise InvalidDocument(msg)
    None => loader.docs
  }
}
