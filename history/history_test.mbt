///|
fn sample_entry(timestamp_ms : Int64) -> @history.HistoryEntry {
  let entry = @history.HistoryEntry::new(
    timestamp_ms, "login", "POST", "http://127.0.0.1:8080/auth/login", 120,
  )
  {
    ..entry,
    status: Some(200),
    reason: Some("OK"),
    headers: [@history.HistoryHeader::new("content-type", "application/json")],
    body_preview: Some("{\"ok\":true}"),
  }
}

///|
test "history: outcome 分类优先级与兜底" {
  let base = sample_entry(1L)
  assert_eq(base.outcome(), @history.HistoryResult::Ok)
  assert_eq(
    { ..base, status: Some(404), }.outcome(),
    @history.HistoryResult::Fail,
  )
  assert_eq(
    { ..base, status: Some(500), error: Some("boom"), }.outcome(),
    @history.HistoryResult::Err,
  )
  assert_eq({ ..base, status: None, }.outcome(), @history.HistoryResult::Err)
  assert_eq(
    { ..base, status: Some(101), }.outcome(),
    @history.HistoryResult::Ok,
  )
}

///|
test "history: JSON 往返与可选字段 null/缺失、未知字段忽略" {
  let entry = {
    ..sample_entry(1766000000000L),
    environment: Some("dev"),
    stream: None,
  }
  let file = @history.HistoryFile::from_entries("req-abc", [entry])
  let text = file.to_text()
  let parsed = @history.parse_history_text(text, "req-abc")
  assert_eq(parsed.entries.length(), 1)
  assert_eq(parsed.entries[0], entry)
  // 未知字段忽略
  let json = file.to_json()
  match json {
    Object(m) => {
      m.set("unknown_top", Json::number(1.0))
      match m.get("entries") {
        Some(Array(items)) =>
          match items[0] {
            Object(em) => {
              em.set("unknown_field", Json::string("ignored"))
              em.set("reason", Json::null())
            }
            _ => fail("entry not object")
          }
        _ => fail("entries not array")
      }
    }
    _ => fail("root not object")
  }
  let reparsed = @history.HistoryFile::from_json(json, "req-abc")
  assert_eq(reparsed.entries[0].reason, None)
}

///|
test "history: 严格校验版本、request_id、必需字段与类型" {
  let file = @history.HistoryFile::from_entries("req-abc", [sample_entry(1L)])
  // request_id 不一致
  let bad_id = try {
    ignore(@history.parse_history_text(file.to_text(), "req-other"))
    false
  } catch {
    _ => true
  }
  assert_true(bad_id)
  // version 非 1
  let json = file.to_json()
  match json {
    Object(m) => m.set("version", Json::number(2.0))
    _ => ()
  }
  let bad_version = try {
    ignore(@history.HistoryFile::from_json(json, "req-abc"))
    false
  } catch {
    _ => true
  }
  assert_true(bad_version)
  // 缺必需字段 url
  let missing = try {
    ignore(
      @history.parse_history_text(
        "{\"version\":1,\"request_id\":\"req-abc\",\"entries\":[{\"timestamp_ms\":1}]}",
        "req-abc",
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(missing)
  // body_truncated 类型不对
  let wrong_type = try {
    ignore(
      @history.parse_history_text(
        "{\"version\":1,\"request_id\":\"req-abc\",\"entries\":[{\"timestamp_ms\":1,\"request_name\":\"x\",\"method\":\"GET\",\"url\":\"http://x\",\"elapsed_ms\":1,\"headers\":[],\"body_truncated\":\"no\"}]}",
        "req-abc",
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(wrong_type)
}

///|
test "history: 读取外部文件倒序稳定排序并只保留最近 50 条" {
  let entries : Array[@history.HistoryEntry] = []
  for i = 0; i < 60; i = i + 1 {
    entries.push({
      ..sample_entry(100L + i.to_int64()),
      body_preview: Some("\{i}"),
    })
  }
  let tied = [
    { ..sample_entry(999L), body_preview: Some("first"), },
    { ..sample_entry(999L), body_preview: Some("second"), },
  ]
  let file = @history.HistoryFile::from_entries("req-abc", entries + tied)
  let parsed = @history.parse_history_text(file.to_text(), "req-abc")
  assert_eq(parsed.entries.length(), 50)
  assert_eq(parsed.entries[0].timestamp_ms, 999L)
  assert_eq(parsed.entries[1].timestamp_ms, 999L)
  assert_eq(parsed.entries[0].body_preview, Some("first"))
  assert_eq(parsed.entries[1].body_preview, Some("second"))
  assert_eq(parsed.entries[2].timestamp_ms, 159L)
  assert_eq(parsed.entries[49].timestamp_ms, 112L)
}

///|
test "history: URL 脱敏 userinfo、敏感 query，头脱敏" {
  let url = "https://alice:secret@example.com/a?token=abc&page=2&MyToken=x"
  let redacted = @history.redact_url(url)
  assert_true(redacted.contains("<REDACTED>@example.com"))
  assert_false(redacted.contains("alice"))
  assert_true(redacted.contains("token=<REDACTED>"))
  assert_true(redacted.contains("MyToken=<REDACTED>"))
  assert_true(redacted.contains("page=2"))
  let headers = [
    @history.HistoryHeader::new("Set-Cookie", "sid=1"),
    @history.HistoryHeader::new("X-Trace", "ok"),
    @history.HistoryHeader::new("x-api-key", "k"),
  ]
  let red_headers = @history.redact_headers(headers)
  assert_eq(red_headers[0].value, "<REDACTED>")
  assert_eq(red_headers[1].value, "ok")
  assert_eq(red_headers[2].value, "<REDACTED>")
}

///|
test "history: Secret 值替换与错误文本中的 URL 脱敏" {
  let text = "failed at https://u:p@example.com/x?token=abc&ok=1 with s3cr3t-value"
  let cleaned = @history.redact_text(text, ["s3cr3t-value"])
  assert_false(cleaned.contains("s3cr3t-value"))
  assert_false(cleaned.contains("u:p@"))
  assert_false(cleaned.contains("token=abc"))
  assert_true(cleaned.contains("token=<REDACTED>"))
  assert_true(cleaned.contains("ok=1"))
}

///|
test "history: 字段预算截断、头前缀保留与 64KB 单条硬上限" {
  let long_text = StringBuilder()
  for i = 0; i < 10000; i = i + 1 {
    long_text.write_string("界")
  }
  let headers : Array[@history.HistoryHeader] = []
  for i = 0; i < 40; i = i + 1 {
    headers.push(@history.HistoryHeader::new("x-h-\{i}", "v"))
  }
  let entry = {
    ..sample_entry(1L),
    body_preview: Some(long_text.to_string()),
    headers,
  }
  let sanitized = @history.sanitize_history_entry(entry, [])
  assert_eq(sanitized.headers.length(), 32)
  match sanitized.body_preview {
    Some(body) => {
      let (_, cut) = @history.truncate_utf8_bytes(body, 8192)
      assert_false(cut)
      assert_true(sanitized.body_truncated)
    }
    None => fail("expected body preview")
  }
  // 极端转义（控制字符）时压到 64 KB 以内
  let ctrl = "\u{0001}".repeat(8000)
  let bulky = {
    ..sample_entry(1L),
    url: "http://example.com/" + "\u{0001}".repeat(4000),
    error: Some(ctrl),
    reason: Some(ctrl),
    ending: Some(ctrl),
    headers: [@history.HistoryHeader::new("x-big", "\u{0001}".repeat(4000))],
    body_preview: Some(ctrl),
    stream: Some("sse"),
  }
  let shrunk = @history.sanitize_history_entry(bulky, [])
  let encoded = shrunk.to_json().stringify()
  assert_true(@utf8.encode(encoded).length() <= 64 * 1024)
}

///|
test "history: 追加排序规则与新记录同时间戳在前、1MB 预算裁剪" {
  let e1 = { ..sample_entry(100L), body_preview: Some("old"), }
  let e_new = { ..sample_entry(100L), body_preview: Some("new"), }
  let file = @history.build_history_file("req-abc", [e1], Some(e_new), [])
  assert_eq(file.entries.length(), 2)
  assert_eq(file.entries[0].body_preview, Some("new"))
  assert_eq(file.entries[1].body_preview, Some("old"))
  let many : Array[@history.HistoryEntry] = []
  for i = 0; i < 60; i = i + 1 {
    many.push({ ..sample_entry(i.to_int64()), body_preview: Some("e"), })
  }
  let file50 = @history.build_history_file(
    "req-abc",
    many,
    Some({ ..sample_entry(1000L), body_preview: Some("latest"), }),
    [],
  )
  assert_eq(file50.entries.length(), 50)
  assert_eq(file50.entries[0].timestamp_ms, 1000L)
  let text = file50.to_text()
  assert_true(@utf8.encode(text).length() <= 1024 * 1024)
}

///|
test "history: 展示文本清洗控制字符并格式化摘要/详情" {
  let entry = {
    ..sample_entry(1000L),
    error: Some("bad\u{001b}[31mred\nsecond line"),
    headers: [@history.HistoryHeader::new("x", "a\u{0007}b")],
    body_preview: Some("line1\u{0000}\nline2"),
    body_truncated: true,
  }
  let summary = @history.history_summary_line(entry, "08:00:01")
  assert_false(summary.contains("\u{001b}"))
  assert_true(summary.has_prefix("08:00:01"))
  assert_true(summary.contains("ERR"))
  let detail = @history.history_detail_lines(entry, "1970-01-01 08:00:01").join(
    "\n",
  )
  assert_false(detail.contains("\u{001b}"))
  assert_false(detail.contains("\u{0007}"))
  assert_true(detail.contains("time: 1970-01-01 08:00:01"))
  assert_true(detail.contains("body (truncated):"))
  assert_eq(@history.format_elapsed_ms(1500), "1.5s")
}
