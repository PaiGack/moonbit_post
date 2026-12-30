///|
/// 边界模糊测试（2.4 其他边界）：变量插值随机模板/随机变量图、collection
/// 解析任意 JSON 结构，验证不 panic、错误类型可预期、往返稳定。

///|
struct FzCollRng {
  mut state : UInt64
}

///|
fn FzCollRng::new(seed : UInt64) -> FzCollRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzCollRng::next(self : FzCollRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzCollRng::below(self : FzCollRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzCollRng::pick(self : FzCollRng, pool : String) -> Char {
  let n = pool.char_length()
  if n <= 0 {
    return 'a'
  }
  match pool.get_char(self.below(n)) {
    Some(ch) => ch
    None => 'a'
  }
}

///|
fn FzCollRng::text(self : FzCollRng, pool : String, max_len : Int32) -> String {
  let len = self.below(max_len + 1)
  let buf = StringBuilder()
  for _ in 0..<len {
    buf.write_char(self.pick(pool))
  }
  buf.to_string()
}

///|
test "fuzz: 变量插值随机模板/随机变量图不 panic，循环检测生效" {
  let rng = FzCollRng::new(0x1A7E2B0BUL)
  let template_pool = "ab01{}: /中"
  let value_pool = "ab01 {}中文"
  for iter in 0..<800 {
    let n_vars = rng.below(7)
    let pairs : Array[(String, String)] = []
    for j in 0..<n_vars {
      let key = "v" + j.to_string()
      let value = if rng.below(2) == 0 {
        // 纯文本值
        rng.text(value_pool, 8)
      } else {
        // 引用其它变量（可能成环 / 链）
        let refs = rng.below(3)
        let buf = StringBuilder()
        for _ in 0..<refs {
          buf.write_string("{{v")
          buf.write_string(rng.below(n_vars).to_string())
          buf.write_string("}}")
        }
        buf.to_string()
      }
      pairs.push((key, value))
    }
    let scope = @collection.VarScope::new().with_collection(Map(pairs))
    let text = if rng.below(2) == 0 {
      rng.text(template_pool, 20)
    } else {
      let buf = StringBuilder()
      for _ in 0..<rng.below(5) {
        buf.write_string(rng.text("abc /中", 5))
        buf.write_string("{{v")
        buf.write_string(rng.below(7).to_string())
        buf.write_string("}}")
      }
      buf.to_string()
    }
    let outcome = try {
      let r = @collection.interpolate(text[:], scope)
      if r.text.length() > 4 * 1024 * 1024 {
        fail("interpolated output exceeds budget")
      }
      // 未定义变量不重复记录
      let seen : Array[String] = []
      for name in r.undefined {
        if seen.contains(name) {
          fail("duplicate undefined variable")
        }
        seen.push(name)
      }
      "ok"
    } catch {
      @collection.Circular(_) => "circular"
      @collection.Undefined(_) => "undefined"
      _ => "other"
    }
    if outcome == "other" {
      fail("iter \{iter}: unexpected interpolation error type")
    }
  }
}

///|
/// 随机 Json 值（对象/数组深度受控），喂 collection 解析器。
fn fz_coll_json(rng : FzCollRng, depth : Int32) -> Json {
  let pick = rng.below(if depth <= 0 { 4 } else { 7 })
  match pick {
    0 => Json::null()
    1 => Json::boolean(rng.below(2) == 0)
    2 => Json::number(rng.below(100).to_double() - 50.0)
    3 => Json::string(rng.text("abcXYZ01 {}[]:\"\\中\n\t", 10))
    4 => {
      let arr : Array[Json] = []
      for _ in 0..<rng.below(4) {
        arr.push(fz_coll_json(rng, depth - 1))
      }
      Json::array(arr)
    }
    5 => {
      let m : Map[String, Json] = Map([])
      let keys = [
        "item", "info", "request", "method", "url", "raw", "variable", "key", "value",
        "name", "x", "items",
      ]
      for _ in 0..<rng.below(4) {
        let key = keys[rng.below(keys.length())]
        m.set(key, fz_coll_json(rng, depth - 1))
      }
      Json::object(m)
    }
    _ => {
      let m : Map[String, Json] = Map([])
      let keys = [
        "mode", "raw", "disabled", "description", "header", "body", "auth", "type",
        "query", "path",
      ]
      for _ in 0..<rng.below(4) {
        let key = keys[rng.below(keys.length())]
        m.set(key, fz_coll_json(rng, depth - 1))
      }
      Json::object(m)
    }
  }
}

///|
test "fuzz: collection 解析任意随机 JSON 不 panic，成功解析往返稳定" {
  let rng = FzCollRng::new(0xC011EC7UL)
  for iter in 0..<300 {
    let some_json = fz_coll_json(rng, 3)
    let json = if rng.below(2) == 0 {
      // 用带 info/item 外壳包一层，深入解析 item/request 路径
      let m : Map[String, Json] = Map([])
      m.set("info", fz_coll_json(rng, 2))
      m.set("item", fz_coll_json(rng, 2))
      m.set("variable", fz_coll_json(rng, 2))
      m.set("x_extra", some_json)
      Json::object(m)
    } else {
      some_json
    }
    let outcome = try {
      let collection = @collection.parse_collection(json)
      let out = collection.to_json()
      let again = @collection.parse_collection(out)
      if again.to_json().stringify() != out.stringify() {
        fail("iter \{iter}: collection to_json roundtrip drifted")
      }
      "ok"
    } catch {
      @collection.InvalidJson(_) | @collection.NotCollection(_) => "parse-error"
      _ => "other"
    }
    if outcome == "other" {
      fail("iter \{iter}: unexpected collection parse error type")
    }
  }
}
