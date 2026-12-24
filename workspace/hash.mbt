///|
/// 内容摘要：`sha256` 的十六进制串，给 `workspace.json` 的 `sources[].hash` 用
/// （「原文变了就重导」的唯一判据，见 #38）。
///
/// 只用 `UInt32` / `UInt64` 的整数运算自己算，不引新依赖。

///|
/// SHA-256 的 64 个轮常量。
let sha256_k : FixedArray[UInt32] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U,
  0xab1c5ed5U, 0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU,
  0x9bdc06a7U, 0xc19bf174U, 0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU,
  0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU, 0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
  0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U, 0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU,
  0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U, 0xa2bfe8a1U, 0xa81a664bU,
  0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U, 0x19a4c116U,
  0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U,
  0xc67178f2U,
]

///|
fn sha256_rotr(x : UInt32, n : Int32) -> UInt32 {
  (x >> n) | (x << (32 - n))
}

///|
/// 32 位整数 → 8 位小写十六进制（定长，左边补 0）。
fn hex32(x : UInt32) -> String {
  let s = x.to_string(radix=16)
  "0".repeat(8 - s.length()) + s
}

///|
/// 一段字节的 SHA-256 十六进制串（小写、64 位）。
pub fn sha256_hex(data : BytesView) -> String {
  // 初始哈希值
  let mut h0 : UInt32 = 0x6a09e667U
  let mut h1 : UInt32 = 0xbb67ae85U
  let mut h2 : UInt32 = 0x3c6ef372U
  let mut h3 : UInt32 = 0xa54ff53aU
  let mut h4 : UInt32 = 0x510e527fU
  let mut h5 : UInt32 = 0x9b05688cU
  let mut h6 : UInt32 = 0x1f83d9abU
  let mut h7 : UInt32 = 0x5be0cd19U
  let len = data.length()
  // 补位：0x80 → 若干 0 → 64 位大端比特长度，总长凑成 64 的倍数
  let total = (len + 9 + 63) / 64 * 64
  let buf : FixedArray[Byte] = FixedArray::make(total, b'\x00')
  for i in 0..<len {
    buf[i] = data.at(i)
  }
  buf[len] = b'\x80'
  let bits : UInt64 = len.to_uint64() * 8UL
  for i in 0..<8 {
    buf[total - 8 + i] = (bits >> ((7 - i) * 8)).to_byte()
  }
  let w : FixedArray[UInt32] = FixedArray::make(64, 0U)
  let blocks = total / 64
  for block in 0..<blocks {
    for i in 0..<16 {
      let base = block * 64 + i * 4
      w[i] = (buf[base].to_uint() << 24) |
        (buf[base + 1].to_uint() << 16) |
        (buf[base + 2].to_uint() << 8) |
        buf[base + 3].to_uint()
    }
    for i in 16..<64 {
      let x = w[i - 15]
      let y = w[i - 2]
      let s0 = sha256_rotr(x, 7) ^ sha256_rotr(x, 18) ^ (x >> 3)
      let s1 = sha256_rotr(y, 17) ^ sha256_rotr(y, 19) ^ (y >> 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }
    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    let mut e = h4
    let mut f = h5
    let mut g = h6
    let mut h = h7
    for i in 0..<64 {
      let s1 = sha256_rotr(e, 6) ^ sha256_rotr(e, 11) ^ sha256_rotr(e, 25)
      let ch = (e & f) ^ (e.lnot() & g)
      let t1 = h + s1 + ch + sha256_k[i] + w[i]
      let s0 = sha256_rotr(a, 2) ^ sha256_rotr(a, 13) ^ sha256_rotr(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let t2 = s0 + maj
      h = g
      g = f
      f = e
      e = d + t1
      d = c
      c = b
      b = a
      a = t1 + t2
    }
    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
    h4 = h4 + e
    h5 = h5 + f
    h6 = h6 + g
    h7 = h7 + h
  }
  hex32(h0) +
  hex32(h1) +
  hex32(h2) +
  hex32(h3) +
  hex32(h4) +
  hex32(h5) +
  hex32(h6) +
  hex32(h7)
}
