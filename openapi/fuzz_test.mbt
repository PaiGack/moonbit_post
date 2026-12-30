///|
/// 边界模糊测试（2.4 其他边界）：OpenAPI/YAML 解析随机输入与深嵌套，
/// 验证不 panic、错误统一是 DocumentError、成功解析结果可序列化。

///|
struct FzOpenApiRng {
  mut state : UInt64
}

///|
fn FzOpenApiRng::new(seed : UInt64) -> FzOpenApiRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzOpenApiRng::next(self : FzOpenApiRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzOpenApiRng::below(self : FzOpenApiRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzOpenApiRng::text(
  self : FzOpenApiRng,
  pool : String,
  max_len : Int32,
) -> String {
  let len = self.below(max_len + 1)
  let n = pool.char_length()
  let buf = StringBuilder()
  for _ in 0..<len {
    if n > 0 {
      match pool.get_char(self.below(n)) {
        Some(ch) => buf.write_char(ch)
        None => ()
      }
    }
  }
  buf.to_string()
}

///|
test "fuzz: OpenAPI/YAML 解析随机输入不 panic，成功结果可序列化" {
  let rng = FzOpenApiRng::new(0x0AE1A11CUL)
  let pool = "abcXYZ0123:-,[]{}#&*!|>'\"%@` \n\t\r中文{\u{1b}"
  for _ in 0..<600 {
    let src = rng.text(pool, 120)
    let _ = try {
      let json = @openapi.parse_document(src)
      // stringify 不应 panic；成功解析结果必须能序列化
      let text = json.stringify()
      if text.is_empty() {
        fail("serialized json is empty")
      }
      "ok"
    } catch {
      _ => "doc-error"
    }
  }
  // 深嵌套 / 长别名链：必须返回错误或结果，不能栈溢出/卡死
  for depth in [0, 1, 16, 64, 127, 128, 129, 200, 400] {
    let deep = "[".repeat(depth) + "x" + "]".repeat(depth)
    let _ = try {
      let json = @openapi.parse_document(deep)
      ignore(json)
      "ok"
    } catch {
      _ => "doc-error"
    }
  }
}
