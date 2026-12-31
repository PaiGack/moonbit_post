///|
/// WebSocket 发送配置（`x-mpost-ws`）：消息 + 预设消息的读写与未知字段保留。

///|
test "ws: 默认没有配置" {
  let request = @collection.Request::new(
    "GET",
    @collection.Url::make("ws://a/b"),
  )
  assert_eq(request.ws_message(), "")
  assert_eq(request.ws_presets(), [])
}

///|
test "ws: message / presets 写进 extra 并读回来" {
  let request = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://a/b"),
    )
    .with_ws_message("{\"hello\":1}")
    .with_ws_presets(["ping", "{\"hello\":1}"])
  assert_eq(request.ws_message(), "{\"hello\":1}")
  assert_eq(request.ws_presets(), ["ping", "{\"hello\":1}"])
}

///|
test "ws: 只换 message 不丢 presets，反之亦然" {
  let request = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://a/b"),
    )
    .with_ws_message("one")
    .with_ws_presets(["p1", "p2"])
    .with_ws_message("two")
  assert_eq(request.ws_message(), "two")
  assert_eq(request.ws_presets(), ["p1", "p2"])
  let request2 = request.with_ws_presets(["p3"])
  assert_eq(request2.ws_message(), "two")
  assert_eq(request2.ws_presets(), ["p3"])
}

///|
test "ws: 两样都空就把 x-mpost-ws 摘掉（不写空配置）" {
  let request = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://a/b"),
    )
    .with_ws_message("x")
    .with_ws_presets(["p"])
    .with_ws_message("")
    .with_ws_presets([])
  assert_true(request.extra.get("x-mpost-ws") is None)
}

///|
test "ws: 序列化 / 反序列化 round-trip 保留配置" {
  let request = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://a/b"),
    )
    .with_ws_message("{\"hello\":1}")
    .with_ws_presets(["ping"])
  let text = request.to_json().stringify()
  let back = @collection.request_from_json(
    @json.parse(text) catch {
      _ => abort("bad json")
    },
  ).unwrap()
  assert_eq(back.ws_message(), "{\"hello\":1}")
  assert_eq(back.ws_presets(), ["ping"])
}

///|
test "ws: 老请求（没有 x-mpost-ws）反序列化后给空配置" {
  let json : Json = { "method": "GET", "url": { "raw": "ws://a/b" } }
  let request = @collection.request_from_json(json).unwrap()
  assert_eq(request.ws_message(), "")
  assert_eq(request.ws_presets(), [])
}

///|
test "disabled_builtins: 规范化去重、空列表摘键与 round-trip" {
  let req = @collection.Request::new("GET", @collection.Url::make("http://a/b")).with_disabled_builtins([
      "User-Agent", "user-agent", " Accept ", "",
    ],
  )
  assert_eq(req.disabled_builtins(), ["user-agent", "accept"])
  let text = req.to_json().stringify()
  let back = @collection.request_from_json(
    @json.parse(text) catch {
      _ => abort("bad json")
    },
  ).unwrap()
  assert_eq(back.disabled_builtins(), ["user-agent", "accept"])
  let cleared = back.with_disabled_builtins([])
  assert_true(cleared.extra.get("x-mpost-disabled-headers") is None)
  assert_eq(cleared.disabled_builtins(), [])
}
