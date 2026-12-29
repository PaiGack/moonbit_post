///|
fn scope_of(pairs : Array[(String, String)]) -> @collection.VarScope {
  @collection.VarScope::new().with_collection(Map(pairs))
}

///|
test "interpolate: plain text and simple variable" {
  let s = scope_of([("host", "api.example.com")])
  let r = @collection.interpolate("https://{{host}}/users", s)
  assert_eq(r.text, "https://api.example.com/users")
  assert_false(r.has_undefined())
}

///|
test "interpolate: recursive expansion" {
  let s = scope_of([
    ("baseUrl", "{{scheme}}://api.example.com/{{version}}"),
    ("scheme", "https"),
    ("version", "v2"),
  ])
  let r = @collection.interpolate("{{baseUrl}}/users", s)
  assert_eq(r.text, "https://api.example.com/v2/users")
}

///|
test "interpolate: cycle detection raises Circular" {
  let s = scope_of([("a", "{{b}}"), ("b", "{{a}}")])
  let chain = try {
    ignore(@collection.interpolate("{{a}}", s))
    ""
  } catch {
    @collection.Circular(chain) => chain.join("->")
    _ => "wrong error"
  }
  assert_eq(chain, "a->b->a")
}

///|
test "interpolate: undefined variable is kept verbatim" {
  let s = scope_of([("host", "h")])
  let r = @collection.interpolate("Bearer {{token}} @ {{host}}", s)
  assert_eq(r.text, "Bearer {{token}} @ h")
  assert_eq(r.undefined, ["token"])
}

///|
test "interpolate: strict mode raises Undefined" {
  let s = scope_of([("host", "h")])
  let ok = try {
    ignore(@collection.interpolate_strict("{{token}}", s))
    false
  } catch {
    @collection.Undefined(names) => names == ["token"]
    _ => false
  }
  assert_true(ok)
}

///|
test "interpolate: scope priority env > collection" {
  let s = scope_of([("token", "from-collection")]).with_env(
    Map([("token", "from-env")]),
  )
  let r = @collection.interpolate("{{token}}", s)
  assert_eq(r.text, "from-env")
}

///|
test "interpolate: dynamic variables" {
  let s = scope_of([("host", "h")])
  let s = s.with_builtins(
    Map([
      ("$guid", "11111111-2222-3333-4444-555555555555"),
      ("$timestamp", "1700000000"),
    ]),
  )
  let r = @collection.interpolate("{{$guid}}@{{$timestamp}}", s)
  assert_eq(r.text, "11111111-2222-3333-4444-555555555555@1700000000")
  assert_false(r.has_undefined())
}

///|
test "interpolate: dynamic guid shape and timestamp" {
  let s = scope_of([("host", "h")])
  let r = @collection.interpolate("{{$guid}} {{$timestamp}}", s)
  assert_false(r.has_undefined())
  let parts = r.text.split(" ").map(fn(x) { x.to_owned() }).to_array()
  assert_eq(parts.length(), 2)
  // 8-4-4-4-12
  let g = parts[0]
  assert_eq(g.length(), 36)
  assert_eq(g.char_length(), 36)
  assert_true(g.get_char(8) == Some('-'))
  assert_true(g.get_char(13) == Some('-'))
  assert_true(g.get_char(18) == Some('-'))
  assert_true(g.get_char(23) == Some('-'))
  // 秒级时间戳：10 位上下
  assert_true(parts[1].length() >= 9)
}

///|
test "interpolate: empty name and unclosed braces are kept" {
  let s = scope_of([("a", "1")])
  assert_eq(@collection.interpolate("{{}}", s).text, "{{}}")
  assert_eq(@collection.interpolate("{{a", s).text, "{{a")
}

///|
test "interpolate: variable used twice in one string" {
  let s = scope_of([("host", "h")])
  let r = @collection.interpolate("{{host}}/x/{{host}}", s)
  assert_eq(r.text, "h/x/h")
}

///|
test "interpolate: 超过最大展开深度报 Circular 防栈溢出" {
  let pairs : Array[(String, String)] = []
  for i = 0; i < 40; i = i + 1 {
    pairs.push(("v" + i.to_string(), "{{v" + (i + 1).to_string() + "}}"))
  }
  pairs.push(("v40", "end"))
  let s = scope_of(pairs)
  let outcome = try {
    ignore(@collection.interpolate("{{v0}}", s))
    "no-error"
  } catch {
    @collection.Circular(_) => "circular"
    _ => "other"
  }
  assert_eq(outcome, "circular")
}

///|
test "interpolate: 指数级膨胀被输出预算拦截报 Circular" {
  let pairs : Array[(String, String)] = []
  for i = 0; i < 25; i = i + 1 {
    let next = "{{b" + (i + 1).to_string() + "}}"
    pairs.push(("b" + i.to_string(), next + next))
  }
  pairs.push(("b25", "x"))
  let s = scope_of(pairs)
  let outcome = try {
    ignore(@collection.interpolate("{{b0}}", s))
    "no-error"
  } catch {
    @collection.Circular(_) => "circular"
    _ => "other"
  }
  assert_eq(outcome, "circular")
}
