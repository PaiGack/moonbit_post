///|
/// 边界模糊测试（2.1 保存完整性 / 2.3 超时与限制配置）：
/// 固定种子的随机化用例，覆盖编辑保存字段合并、限制值解析、优先级与 settings 容错。

///|
struct FzWbRng {
  mut state : UInt64
}

///|
fn FzWbRng::new(seed : UInt64) -> FzWbRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
fn FzWbRng::next(self : FzWbRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn FzWbRng::below(self : FzWbRng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    (self.next() % n.to_uint64()).to_int()
  }
}

///|
fn FzWbRng::text(self : FzWbRng, pool : String, max_len : Int32) -> String {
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
fn fzw_json_obj(m : Map[String, Json]) -> Json {
  Json::object(m)
}

///|
async test "fuzz: 编辑保存字段完整性随机合并（description/extra/禁用项/oauth2）" {
  let rng = FzWbRng::new(0x5A7E1E55UL)
  let text_pool = "abcXYZ012_-./{}[]\"\\ \t中文"
  for iter in 0..<60 {
    // ---- 随机造一条包含各种元数据/禁用项的旧请求 ----
    let header_json : Array[Json] = []
    let old_enabled_headers : Array[String] = []
    for j in 0..<rng.below(4) {
      let key = "H" + j.to_string()
      let disabled = rng.below(3) == 0
      let m : Map[String, Json] = Map([])
      m.set("key", Json::string(key))
      m.set("value", Json::string(rng.text(text_pool, 8)))
      if disabled {
        m.set("disabled", Json::boolean(true))
      } else {
        old_enabled_headers.push(key)
      }
      if rng.below(2) == 0 {
        m.set("description", Json::string(rng.text(text_pool, 8)))
      }
      m.set("x_h", Json::string(rng.text(text_pool, 6)))
      header_json.push(fzw_json_obj(m))
    }
    let query_json : Array[Json] = []
    let old_enabled_query : Array[String] = []
    for j in 0..<rng.below(4) {
      let key = "Q" + j.to_string()
      let disabled = rng.below(3) == 0
      let m : Map[String, Json] = Map([])
      m.set("key", Json::string(key))
      m.set("value", Json::string(rng.text(text_pool, 8)))
      if disabled {
        m.set("disabled", Json::boolean(true))
      } else {
        old_enabled_query.push(key)
      }
      if rng.below(2) == 0 {
        m.set("description", Json::string(rng.text(text_pool, 8)))
      }
      m.set("x_q", Json::number(rng.below(100).to_double()))
      query_json.push(fzw_json_obj(m))
    }
    let body_json : Array[Json] = []
    let old_enabled_body : Array[String] = []
    for j in 0..<rng.below(4) {
      let key = "B" + j.to_string()
      let disabled = rng.below(3) == 0
      let m : Map[String, Json] = Map([])
      m.set("key", Json::string(key))
      m.set("value", Json::string(rng.text(text_pool, 8)))
      if disabled {
        m.set("disabled", Json::boolean(true))
      } else {
        old_enabled_body.push(key)
      }
      if rng.below(2) == 0 {
        m.set("description", Json::string(rng.text(text_pool, 8)))
      }
      m.set("x_p", Json::string(rng.text(text_pool, 6)))
      body_json.push(fzw_json_obj(m))
    }
    let url_m : Map[String, Json] = Map([])
    url_m.set("raw", Json::string("http://old.test/old?q=1"))
    url_m.set("host", Json::string("old.test"))
    url_m.set("path", Json::array([Json::string("old")]))
    url_m.set("query", Json::array(query_json))
    url_m.set("x_url", Json::string(rng.text(text_pool, 6)))
    let body_m : Map[String, Json] = Map([])
    body_m.set("mode", Json::string("urlencoded"))
    body_m.set("urlencoded", Json::array(body_json))
    let options_m : Map[String, Json] = Map([])
    options_m.set("keep", Json::boolean(true))
    body_m.set("options", fzw_json_obj(options_m))
    let auth_m : Map[String, Json] = Map([])
    auth_m.set("type", Json::string("oauth2"))
    let auth_conf : Map[String, Json] = Map([])
    auth_conf.set("key", Json::string("accessToken"))
    auth_conf.set("value", Json::string("old-token"))
    auth_m.set("oauth2", Json::array([fzw_json_obj(auth_conf)]))
    let req_m : Map[String, Json] = Map([])
    req_m.set("method", Json::string("POST"))
    req_m.set("url", fzw_json_obj(url_m))
    req_m.set("header", Json::array(header_json))
    req_m.set("body", fzw_json_obj(body_m))
    req_m.set("auth", fzw_json_obj(auth_m))
    if rng.below(2) == 0 {
      req_m.set("description", Json::string(rng.text(text_pool, 8)))
    }
    req_m.set("x_req", Json::string(rng.text(text_pool, 8)))
    let prev = match @collection.request_from_json(fzw_json_obj(req_m)) {
      Some(req) => req
      None => fail("iter \{iter}: request_from_json failed")
    }

    // ---- 随机造编辑后的新列表（包含旧启用项改名/改值与全新 key）----
    let new_headers : Array[@collection.Header] = []
    let new_header_keys : Array[String] = []
    for key in old_enabled_headers {
      if rng.below(2) == 0 {
        new_headers.push(@collection.Header::make(key, rng.text(text_pool, 8)))
        new_header_keys.push(key)
      }
    }
    for j in 0..<rng.below(3) {
      let key = "NH" + j.to_string()
      new_headers.push(@collection.Header::make(key, rng.text(text_pool, 8)))
      new_header_keys.push(key)
    }
    let new_query : Array[@collection.Param] = []
    let new_query_keys : Array[String] = []
    for key in old_enabled_query {
      if rng.below(2) == 0 {
        new_query.push(@collection.Param::make(key, rng.text(text_pool, 8)))
        new_query_keys.push(key)
      }
    }
    for j in 0..<rng.below(3) {
      let key = "NQ" + j.to_string()
      new_query.push(@collection.Param::make(key, rng.text(text_pool, 8)))
      new_query_keys.push(key)
    }
    let new_body_params : Array[@collection.Param] = []
    let new_body_keys : Array[String] = []
    for key in old_enabled_body {
      if rng.below(2) == 0 {
        new_body_params.push(
          @collection.Param::make(key, rng.text(text_pool, 8)),
        )
        new_body_keys.push(key)
      }
    }
    for j in 0..<rng.below(3) {
      let key = "NB" + j.to_string()
      new_body_params.push(@collection.Param::make(key, rng.text(text_pool, 8)))
      new_body_keys.push(key)
    }
    let new_method = if rng.below(2) == 0 { "GET" } else { "PATCH" }
    let new_url = "http://new.test/new?" + rng.text(text_pool, 8)
    let updated = prev.with_editor_fields(
      http_method=new_method,
      url_raw=new_url,
      headers=new_headers,
      query=new_query,
      body=Some(
        @collection.Body::make("urlencoded", urlencoded=new_body_params),
      ),
      auth=None,
    )

    // ---- 不变量：编辑不覆盖的字段必须原样保留 ----
    if updated.http_method != new_method || updated.url.raw != new_url {
      fail("iter \{iter}: edited fields not applied")
    }
    if updated.description != prev.description {
      fail("iter \{iter}: description lost")
    }
    if updated.extra.get("x_req") != prev.extra.get("x_req") {
      fail("iter \{iter}: request extra lost")
    }
    if updated.url.host != prev.url.host ||
      updated.url.path != prev.url.path ||
      updated.url.extra.get("x_url") != prev.url.extra.get("x_url") {
      fail("iter \{iter}: url metadata lost")
    }
    // 旧禁用 header / query / body 项必须补回
    for h in prev.headers {
      if h.disabled &&
        !updated.headers.any(fn(x) {
          x.key == h.key && x.disabled && x.value == h.value
        }) {
        fail("iter \{iter}: disabled header lost")
      }
    }
    for q in prev.url.query {
      if q.disabled &&
        !updated.url.query.any(fn(x) {
          x.key == q.key && x.disabled && x.value == q.value
        }) {
        fail("iter \{iter}: disabled query lost")
      }
    }
    let prev_body = match prev.body {
      Some(body) => body
      None => fail("iter \{iter}: old body missing")
    }
    for p in prev_body.urlencoded {
      if p.disabled &&
        !updated.body.unwrap().urlencoded.any(fn(x) {
          x.key == p.key && x.disabled && x.value == p.value
        }) {
        fail("iter \{iter}: disabled body param lost")
      }
    }
    // 新列表的值全部生效，且匹配到旧启用项时保留 description / extra
    for nh in new_headers {
      let mut found = false
      for out_h in updated.headers {
        if out_h.key == nh.key && out_h.value == nh.value {
          found = true
        }
      }
      if !found {
        fail("iter \{iter}: new header not applied")
      }
      for old_h in prev.headers {
        if !old_h.disabled && old_h.key == nh.key {
          for out_h in updated.headers {
            if out_h.key == nh.key {
              if out_h.description != old_h.description {
                fail("iter \{iter}: header description lost")
              }
              if out_h.extra.get("x_h") != old_h.extra.get("x_h") {
                fail("iter \{iter}: header extra lost")
              }
            }
          }
        }
      }
    }
    for nq in new_query {
      let mut found = false
      for out_q in updated.url.query {
        if out_q.key == nq.key && out_q.value == nq.value {
          found = true
        }
      }
      if !found {
        fail("iter \{iter}: new query not applied")
      }
      for old_q in prev.url.query {
        if !old_q.disabled && old_q.key == nq.key {
          for out_q in updated.url.query {
            if out_q.key == nq.key {
              if out_q.description != old_q.description {
                fail("iter \{iter}: query description lost")
              }
              if out_q.extra.get("x_q") != old_q.extra.get("x_q") {
                fail("iter \{iter}: query extra lost")
              }
            }
          }
        }
      }
    }
    let new_body = match updated.body {
      Some(body) => body
      None => fail("iter \{iter}: body disappeared")
    }
    if new_body.mode != "urlencoded" ||
      new_body.extra.get("options") != prev_body.extra.get("options") {
      fail("iter \{iter}: body mode/extra lost")
    }
    for nb in new_body_params {
      if !new_body.urlencoded.any(fn(x) {
          x.key == nb.key && x.value == nb.value
        }) {
        fail("iter \{iter}: new body param not applied")
      }
    }
    for p in prev_body.urlencoded {
      if !p.disabled {
        for nb in new_body_params {
          if nb.key == p.key {
            for out_p in new_body.urlencoded {
              if out_p.key == p.key {
                if out_p.description != p.description {
                  fail("iter \{iter}: body param description lost")
                }
                if out_p.extra.get("x_p") != p.extra.get("x_p") {
                  fail("iter \{iter}: body param extra lost")
                }
              }
            }
          }
        }
      }
    }
    // 未知 auth 类型（oauth2）在编辑器 auth=None 时必须保留
    match updated.auth {
      Some(auth) =>
        if auth.type_ != "oauth2" ||
          auth.params.get("accessToken") != Some("old-token") {
          fail("iter \{iter}: unsupported auth lost")
        }
      None => fail("iter \{iter}: oauth2 auth dropped")
    }
    // JSON 往返不得漂移
    let j1 = updated.to_json()
    let back = match @collection.request_from_json(j1) {
      Some(req) => req
      None => fail("iter \{iter}: to_json roundtrip parse failed")
    }
    if back.to_json().stringify() != j1.stringify() {
      fail("iter \{iter}: to_json roundtrip drifted")
    }
  }
}

///|
fn fzw_layer(rng : FzWbRng, seed_base : Int32) -> LimitsLayer {
  let timeout_ms : Int32? = if rng.below(3) == 0 {
    None
  } else {
    Some(1 + rng.below(100000))
  }
  let connect_timeout_ms : Int32? = if rng.below(3) == 0 {
    None
  } else {
    Some(1 + rng.below(100000))
  }
  let max_body_bytes : Int32? = if rng.below(3) == 0 {
    None
  } else {
    Some(1 + rng.below(100000))
  }
  let verify_tls : Bool? = if rng.below(3) == 0 {
    None
  } else {
    Some(rng.below(2) == 0)
  }
  let follow_redirects : Bool? = if rng.below(3) == 0 {
    None
  } else {
    Some(rng.below(2) == 0)
  }
  let _ = seed_base
  {
    timeout_ms,
    connect_timeout_ms,
    max_body_bytes,
    verify_tls,
    follow_redirects,
    extra: Map([]),
  }
}

///|
fn fzw_pick_bool(a : Bool?, b : Bool?, c : Bool?, fallback : Bool) -> Bool {
  match a {
    Some(v) => v
    None =>
      match b {
        Some(v) => v
        None =>
          match c {
            Some(v) => v
            None => fallback
          }
      }
  }
}

///|
fn fzw_pick3(a : Int32?, b : Int32?, c : Int32?, fallback : Int32) -> Int32 {
  match a {
    Some(v) => v
    None =>
      match b {
        Some(v) => v
        None =>
          match c {
            Some(v) => v
            None => fallback
          }
      }
  }
}

///|
fn fzw_expected_limit(d : Double) -> Int32? {
  if d.is_nan() || d.is_inf() || d != d.floor() || d < 1.0 || d > 2147483647.0 {
    None
  } else {
    Some(d.to_int64().to_int())
  }
}

///|
test "fuzz: 限制值解析与优先级随机化（2.3 超时设置边界）" {
  let rng = FzWbRng::new(0x71E0A11FUL)
  // 解析函数对任意随机输入都不 panic，接受的值必须落在正整数 Int32 范围
  let parse_pool = "0123456789+- _.\t\nabcxyz"
  for iter in 0..<400 {
    let text = rng.text(parse_pool, 18)
    match parse_positive_int(text) {
      Some(n) =>
        if n < 1 || n > 2147483647 {
          fail("iter \{iter}: parse_positive_int out of range")
        }
      None => ()
    }
    match @tui.parse_setting_value(text) {
      Some(n) =>
        if n < 1 || n > 2147483647 {
          fail("iter \{iter}: parse_setting_value out of range")
        }
      None => ()
    }
  }
  // 固定边界
  assert_eq(parse_positive_int("1"), Some(1))
  assert_eq(parse_positive_int(" 42 "), Some(42))
  assert_eq(parse_positive_int("2147483647"), Some(2147483647))
  assert_eq(parse_positive_int("2147483648"), None)
  assert_eq(parse_positive_int("0"), None)
  assert_eq(parse_positive_int("-1"), None)
  assert_eq(parse_positive_int("+1"), None)
  assert_eq(parse_positive_int("1_000"), None)
  assert_eq(parse_positive_int(""), None)
  assert_eq(@tui.parse_setting_value("2147483647"), Some(2147483647))
  assert_eq(@tui.parse_setting_value("2147483648"), None)
  assert_eq(@tui.parse_setting_value("0"), None)

  // 优先级随机化：每层随机缺失/给出，生效值必须是第一个 Some
  for iter in 0..<200 {
    let cli = fzw_layer(rng, 1)
    let env = fzw_layer(rng, 2)
    let ws = fzw_layer(rng, 3)
    let out = resolve_limits([cli, env, ws])
    let exp_timeout = fzw_pick3(
      cli.timeout_ms,
      env.timeout_ms,
      ws.timeout_ms,
      30_000,
    )
    let exp_connect = fzw_pick3(
      cli.connect_timeout_ms,
      env.connect_timeout_ms,
      ws.connect_timeout_ms,
      10_000,
    )
    let exp_body = fzw_pick3(
      cli.max_body_bytes,
      env.max_body_bytes,
      ws.max_body_bytes,
      4 * 1024 * 1024,
    )
    let exp_verify = fzw_pick_bool(
      cli.verify_tls,
      env.verify_tls,
      ws.verify_tls,
      true,
    )
    let exp_follow = fzw_pick_bool(
      cli.follow_redirects,
      env.follow_redirects,
      ws.follow_redirects,
      true,
    )
    if out.timeout_ms != exp_timeout ||
      out.connect_timeout_ms != exp_connect ||
      out.max_body_bytes != exp_body ||
      out.verify_tls != exp_verify ||
      out.follow_redirects != exp_follow {
      fail("iter \{iter}: resolve_limits precedence mismatch")
    }
  }
  // 全空回默认
  let defaults = resolve_limits([
    LimitsLayer::empty(),
    LimitsLayer::empty(),
    LimitsLayer::empty(),
  ])
  assert_eq(defaults.timeout_ms, 30_000)
  assert_eq(defaults.connect_timeout_ms, 10_000)
  assert_eq(defaults.max_body_bytes, 4 * 1024 * 1024)
  assert_true(defaults.verify_tls)
  assert_true(defaults.follow_redirects)

  // workspace settings 的数值容错随机化：只收 (1..Int32.MAX) 的整数值
  let value_pool : Array[Json] = [
    Json::number(-100.0),
    Json::number(0.0),
    Json::number(0.5),
    Json::number(1.0),
    Json::number(42.0),
    Json::number(2147483647.0),
    Json::number(2147483648.0),
    Json::number(1.0e300),
    Json::string("12"),
    Json::boolean(true),
    Json::null(),
  ]
  for iter in 0..<150 {
    let m : Map[String, Json] = Map([])
    let mut timeout_expected : Int32? = None
    let mut connect_expected : Int32? = None
    let mut body_expected : Int32? = None
    if rng.below(2) == 0 {
      let v = value_pool[rng.below(value_pool.length())]
      m.set("timeout_ms", v)
      match v {
        Number(d, ..) => timeout_expected = fzw_expected_limit(d)
        _ => ()
      }
    }
    if rng.below(2) == 0 {
      let v = value_pool[rng.below(value_pool.length())]
      m.set("connect_timeout_ms", v)
      match v {
        Number(d, ..) => connect_expected = fzw_expected_limit(d)
        _ => ()
      }
    }
    if rng.below(2) == 0 {
      let v = value_pool[rng.below(value_pool.length())]
      m.set("max_body_bytes", v)
      match v {
        Number(d, ..) => body_expected = fzw_expected_limit(d)
        _ => ()
      }
    }
    m.set("x_keep", Json::string("v"))
    let settings = @workspace.WorkspaceSettings::from_json(fzw_json_obj(m))
    if settings.timeout_ms != timeout_expected ||
      settings.connect_timeout_ms != connect_expected ||
      settings.max_body_bytes != body_expected {
      fail("iter \{iter}: WorkspaceSettings::from_json filter mismatch")
    }
    let saved = settings.to_json().stringify()
    if !saved.contains("\"x_keep\":\"v\"") {
      fail("iter \{iter}: settings unknown field lost")
    }
    let again = @workspace.WorkspaceSettings::from_json(settings.to_json())
    if again.to_json().stringify() != saved {
      fail("iter \{iter}: settings roundtrip drifted")
    }
    let layer = limits_from_workspace(settings)
    if layer.timeout_ms != settings.timeout_ms ||
      layer.connect_timeout_ms != settings.connect_timeout_ms ||
      layer.max_body_bytes != settings.max_body_bytes {
      fail("iter \{iter}: limits_from_workspace mismatch")
    }
  }
}
