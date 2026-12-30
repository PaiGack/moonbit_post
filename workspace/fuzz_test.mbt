///|
/// 边界模糊测试（2.4 其他边界）：文件名 / 请求 id 校验（堵路径穿越），
/// 随机字符串对照 `[A-Za-z0-9_-]{1,64}` 规则检查接受/拒绝与生成路径安全。

///|
struct FzWsRng {
  mut state : UInt64
}

///|
fn FzWsRng::new(seed : UInt64) -> FzWsRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzWsRng::next(self : FzWsRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzWsRng::below(self : FzWsRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzWsRng::text(self : FzWsRng, pool : String, max_len : Int32) -> String {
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
fn fzw_expected_id(s : String) -> Bool {
  let chars = s.to_array()
  if chars.is_empty() || chars.length() > 64 {
    return false
  }
  for ch in chars {
    let ok = (ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' ||
      ch == '-'
    if !ok {
      return false
    }
  }
  true
}

///|
test "fuzz: id 校验随机字符串对照字符集，拒绝路径穿越" {
  let rng = FzWsRng::new(0x1D5AFE70UL)
  let pool = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./\\: \u{0}\u{1b}中文"
  for iter in 0..<1000 {
    let s = rng.text(pool, 70)
    let expected = fzw_expected_id(s)
    let actual = @workspace.is_valid_id(s)
    if actual != expected {
      fail("iter \{iter}: is_valid_id mismatch for \"\{s}\"")
    }
    let rejected = try {
      @workspace.check_id(s)
      false
    } catch {
      _ => true
    }
    if rejected == expected {
      fail("iter \{iter}: check_id accept/reject mismatch for \"\{s}\"")
    }
    let path_result = Some(@workspace.request_path("root", s)) catch {
      _ => None
    }
    match path_result {
      Some(path) =>
        if !expected {
          fail("iter \{iter}: request_path accepted invalid id \"\{s}\"")
        } else if path.contains("..") ||
          !path.has_suffix(s + ".json") ||
          !(path.contains("requests/") || path.contains("requests\\")) {
          fail("iter \{iter}: unsafe request path \"\{path}\"")
        }
      None =>
        if expected {
          fail("iter \{iter}: request_path rejected valid id \"\{s}\"")
        }
    }
  }
  // 经典穿越样本逐项钉住
  for
    bad in [
      "",
      ".",
      "..",
      "../x",
      "a/b",
      "a\\b",
      "a b",
      "a:b",
      "a\u{0}b",
      "a".repeat(65),
    ] {
    if @workspace.is_valid_id(bad) {
      fail("traversal-like id accepted: \"\{bad}\"")
    }
  }
  if !@workspace.is_valid_id("a".repeat(64)) {
    fail("64-char valid id rejected")
  }
}
