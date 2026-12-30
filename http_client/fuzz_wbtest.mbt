///|
/// 边界模糊测试（2.4 请求头注入）：随机请求头名/值对照 tchar 与控制符规则，
/// 直接调用发送前的 `validate_request_head` 校验接受/拒绝一致。

///|
struct FzReqRng {
  mut state : UInt64
}

///|
fn FzReqRng::new(seed : UInt64) -> FzReqRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzReqRng::next(self : FzReqRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzReqRng::below(self : FzReqRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzReqRng::text(self : FzReqRng, pool : String, max_len : Int32) -> String {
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
fn fz_req_name_ok(name : String) -> Bool {
  if name.is_empty() {
    return false
  }
  for ch in name {
    let ok = (ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '!' ||
      ch == '#' ||
      ch == '$' ||
      ch == '%' ||
      ch == '&' ||
      ch == '\'' ||
      ch == '*' ||
      ch == '+' ||
      ch == '-' ||
      ch == '.' ||
      ch == '^' ||
      ch == '_' ||
      ch == '`' ||
      ch == '|' ||
      ch == '~'
    if !ok {
      return false
    }
  }
  true
}

///|
fn fz_req_value_ok(value : String) -> Bool {
  for ch in value {
    let c = ch.to_int()
    if c == 0x09 {
      continue
    }
    if c < 0x20 || c == 0x7f || (c >= 0x80 && c <= 0x9f) {
      return false
    }
  }
  true
}

///|
test "fuzz: 请求头名校验对照 tchar，头值拒绝控制字符（含 ESC）" {
  let rng = FzReqRng::new(0x4EADBEEFUL)
  let name_pool = "ABCxyz019_-!#$%&'*+.^`|~ :()<>@,;\\\"/[]?={}\t\r\n\u{1b}\u{0}中文"
  let value_pool = "abcXYZ012 \t;,\r\n\u{1b}\u{0}\u{7f}\u{85}中文"
  for iter in 0..<1000 {
    let name = rng.text(name_pool, 10)
    let value = rng.text(value_pool, 16)
    let expected = fz_req_name_ok(name) && fz_req_value_ok(value)
    let req = HttpRequest::new("GET", HttpUrl::parse("http://example.com/"))
    req.set_header(name, value)
    let accepted = try {
      validate_request_head(req)
      true
    } catch {
      _ => false
    }
    if accepted != expected {
      fail(
        "iter \{iter}: validate_request_head mismatch for name=\"\{name}\" value=\"\{value}\"",
      )
    }
  }
}
