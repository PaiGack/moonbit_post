///|
/// 边界模糊测试（2.4 其他边界）：TUI 画布控制字符清洗、JSON/XML body 树
/// 随机输入与嵌套深度，验证不 panic、终端安全、成功结果可序列化再解析。

///|
struct FzTuiRng {
  mut state : UInt64
}

///|
fn FzTuiRng::new(seed : UInt64) -> FzTuiRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzTuiRng::next(self : FzTuiRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzTuiRng::below(self : FzTuiRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzTuiRng::pick(self : FzTuiRng, pool : String) -> Char {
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
fn FzTuiRng::text(self : FzTuiRng, pool : String, max_len : Int32) -> String {
  let len = self.below(max_len + 1)
  let buf = StringBuilder()
  for _ in 0..<len {
    buf.write_char(self.pick(pool))
  }
  buf.to_string()
}

///|
test "fuzz: 画布写入随机控制字符/宽字符后输出不含终端控制符" {
  let rng = FzTuiRng::new(0x7E12A1FUL)
  let pool = "abcXYZ012中👨‍🚀 \t\n\r\u{1b}[31m\u{9b}2J\u{7f}\u{85}\u{0}"
  for iter in 0..<500 {
    let cols = 1 + rng.below(24)
    let rows = 1 + rng.below(4)
    let screen = Screen::new(cols, rows)
    for _ in 0..<6 {
      let text = rng.text(pool, 30)
      let col = rng.below(cols + 6) - 3
      let row = rng.below(rows + 4) - 2
      screen.write_text(col, row, text[:])
    }
    for row in 0..<rows {
      let line = screen.row_string(row)
      for ch in line {
        let c = ch.to_int()
        if c < 0x20 || (c >= 0x7f && c <= 0x9f) {
          fail(
            "iter \{iter}: control char 0x\{c.to_string(radix=16)} leaked to screen",
          )
        }
      }
    }
  }
}

///|
test "fuzz: JSON/XML body 树随机输入不 panic，成功结果可序列化再解析" {
  let rng = FzTuiRng::new(0xB0D7A22EUL)
  let pool = "{}[]:,\"0123456789abcetrufalsn \n\t\\/\r<>?&;=!-'中文\u{1b}\u{0}"
  for iter in 0..<1000 {
    let text = rng.text(pool, 100)
    match parse_json_tree(text) {
      Ok(node) => {
        let out = serialize_json_tree(node)
        match parse_json_tree(out) {
          Ok(_) => ()
          Err(msg) =>
            fail("iter \{iter}: JSON reserialize not parseable: \{msg}")
        }
      }
      Err(_) => ()
    }
    match parse_xml_tree(text) {
      Ok(doc) => {
        let out = serialize_xml_tree(doc)
        match parse_xml_tree(out) {
          Ok(_) => ()
          Err(msg) =>
            fail("iter \{iter}: XML reserialize not parseable: \{msg}")
        }
      }
      Err(_) => ()
    }
  }
}

///|
test "fuzz: JSON/XML 嵌套深度随机边界不栈溢出" {
  let rng = FzTuiRng::new(0xDEE7B0A7UL)
  for iter in 0..<30 {
    let depth = rng.below(320)
    let text = if iter % 2 == 0 {
      "[".repeat(depth) + "0" + "]".repeat(depth)
    } else {
      "<a>".repeat(depth) + "x" + "</a>".repeat(depth)
    }
    if iter % 2 == 0 {
      match parse_json_tree(text) {
        Ok(_) => ()
        Err(msg) =>
          if depth > 128 && !msg.contains("nesting too deep") {
            fail(
              "iter \{iter}: deep JSON rejected with unexpected error: \{msg}",
            )
          }
      }
    } else {
      // XML 树的深度上限由解析/渲染层兜底：只要求返回结果、不 panic
      match parse_xml_tree(text) {
        Ok(_) => ()
        Err(_) => ()
      }
    }
    if depth <= 64 {
      // 不超上限时不该因为深度误报
      if iter % 2 == 0 &&
        parse_json_tree("[".repeat(depth) + "0" + "]".repeat(depth)) is Err(msg) &&
        msg.contains("nesting too deep") {
        fail("iter \{iter}: shallow JSON wrongly rejected")
      }
    }
  }
}
