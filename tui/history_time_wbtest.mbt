///|
/// 历史请求时间按指定时区格式化（不依赖运行机器的本地时区）。
test "history time: formats timestamp in the given zone" {
  let zone = @time.fixed_zone("test", 8 * 3600)
  assert_eq(format_clock_in_zone(1700000000000L, zone), "06:13:20")
  assert_eq(
    format_datetime_in_zone(1700000000000L, zone),
    "2023-11-15 06:13:20",
  )
  assert_eq(
    format_datetime_in_zone(1700000000000L, @time.utc_zone),
    "2023-11-14 22:13:20",
  )
}
