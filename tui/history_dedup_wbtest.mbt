///|
/// 全部历史合并：持久化 `send_id` 去重 + 同时间戳稳定定序 + 旧文件无 `send_id` 回退。
async test "merge all history: send_id dedup, stable tie order, legacy fallback" {
  let a = {
    ..@history.HistoryEntry::new(
      100L, "one", "GET", "http://127.0.0.1:1/one", 9,
    ),
    send_id: "send-1",
    status: Some(200),
  }
  let b = {
    ..@history.HistoryEntry::new(
      100L, "two", "GET", "http://127.0.0.1:1/two", 9,
    ),
    send_id: "send-2",
    status: Some(200),
  }
  let different_body = {
    ..@history.HistoryEntry::new(
      100L, "two", "GET", "http://127.0.0.1:1/two", 9,
    ),
    send_id: "send-2",
    status: Some(200),
    body_preview: Some("changed"),
  }
  // 同一 send_id 去重，先出现者优先（缓存优先于新加载）。
  let merged = merge_all_history_entries([a, b], [a, different_body])
  assert_eq(merged.length(), 2)
  assert_eq(merged[0].send_id, "send-1")
  assert_eq(merged[1].send_id, "send-2")
  assert_eq(merged[1].body_preview, None)
  let refreshed = merge_all_history_entries([], [a, different_body])
  assert_eq(refreshed.length(), 2)
  assert_eq(refreshed[1].body_preview, Some("changed"))
  // 同时间戳按 identity 字典序稳定定序，不依赖输入顺序。
  assert_eq(
    merge_all_history_entries([b, a], [different_body, a]).map(fn(e) {
      e.send_id
    }),
    ["send-1", "send-2"],
  )

  // 旧历史文件缺 send_id 时按完整条目 JSON 指纹去重，保留内容不同的同毫秒记录
  let legacy = {
    ..@history.HistoryEntry::new(
      100L, "one", "GET", "http://127.0.0.1:1/one", 9,
    ),
    send_id: "",
    status: Some(200),
  }
  let legacy_variant = { ..legacy, body_preview: Some("legacy-body"), }
  assert_eq(
    history_entry_identity(legacy),
    history_entry_identity({ ..legacy, }),
  )
  assert_true(
    history_entry_identity(legacy) != history_entry_identity(legacy_variant),
  )
  let legacy_merged = merge_all_history_entries([legacy], [
    legacy, legacy_variant,
  ])
  assert_eq(legacy_merged.length(), 2)
  assert_eq(legacy_merged[0].body_preview, None)
  assert_eq(legacy_merged[1].body_preview, Some("legacy-body"))
}
