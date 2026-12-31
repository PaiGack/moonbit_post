///|
/// 请求历史浮层状态、发送元数据与 TUI 侧采集/队列辅助。

///|
/// 历史浮层状态（只展示打开时选中的请求）。
#derive(Eq, Debug)
pub(all) struct HistoryViewState {
  request_key : String
  request_id : String?
  mut cursor : Int32
  /// 右侧详情竖向滚动偏移
  mut detail_scroll : Int32
  /// 详情长行水平滚动偏移
  mut detail_hscroll : Int32
  mut detail_focus : Bool
  mut loading : Bool
  mut warning : String?
  /// 没有可查看历史的请求时的提示（普通请求没有历史时仍用默认文案）
  empty_message : String?
}

///|
pub fn HistoryViewState::new(
  request_key : String,
  request_id : String?,
) -> HistoryViewState {
  {
    request_key,
    request_id,
    cursor: 0,
    detail_scroll: 0,
    detail_hscroll: 0,
    detail_focus: false,
    loading: false,
    warning: None,
    empty_message: None,
  }
}

///|
/// 没有选中请求时的历史浮层占位：仍弹出浮层，只是提示去选请求。
pub fn HistoryViewState::without_request() -> HistoryViewState {
  {
    request_key: "",
    request_id: None,
    cursor: 0,
    detail_scroll: 0,
    detail_hscroll: 0,
    detail_focus: false,
    loading: false,
    warning: None,
    empty_message: Some("Select a request in Workspace to view its history."),
  }
}

///|
/// 全部请求历史在 `history_cache` 中的保留键。
let all_history_key : String = "*"

///|
/// 顶栏 `[History]`：全部请求的历史浮层状态。
pub fn HistoryViewState::all_requests() -> HistoryViewState {
  {
    request_key: all_history_key,
    request_id: None,
    cursor: 0,
    detail_scroll: 0,
    detail_hscroll: 0,
    detail_focus: false,
    loading: false,
    warning: None,
    empty_message: Some("(no history yet)"),
  }
}

///|
pub fn HistoryViewState::move_selection(
  self : HistoryViewState,
  count : Int32,
  delta : Int32,
) -> Unit {
  if count <= 0 {
    self.cursor = 0
    return
  }
  self.cursor = clamp(self.cursor + delta, 0, count - 1)
  self.detail_scroll = 0
  self.detail_hscroll = 0
}

///|
pub fn HistoryViewState::scroll_detail(
  self : HistoryViewState,
  delta : Int32,
) -> Unit {
  self.detail_scroll = max(self.detail_scroll + delta, 0)
}

///|
pub fn HistoryViewState::scroll_detail_horizontal(
  self : HistoryViewState,
  delta : Int32,
) -> Unit {
  self.detail_hscroll = max(self.detail_hscroll + delta, 0)
}

///|

///|
/// 当前可查看历史的请求键：优先取列表当前行，列表未选中行时回退到已加载的
/// `details`（与 `row_request_key` 同口径）。
fn AppState::history_request_key(self : AppState) -> String? {
  match self.current_request_key() {
    Some(key) => Some(key)
    None =>
      match self.details {
        Some(details) if details.request is Some(_) =>
          Some(
            match details.id {
              Some(id) => "id:" + id
              None => "path:" + details.path
            },
          )
        _ => None
      }
  }
}

///|
pub fn AppState::open_history(self : AppState) -> Unit {
  let key = match self.history_request_key() {
    Some(key) => key
    None => {
      // 没有选中请求时也弹出同一个历史浮层，避免只在状态行报错
      self.history_view = Some(HistoryViewState::without_request())
      return
    }
  }
  let request_id = match self.details {
    Some(details) => details.id
    None => None
  }
  self.open_history_for(key, request_id)
}

///|
/// 打开指定请求的历史浮层（Response 面板下拉选中条目时复用同一入口）。
/// `cursor` 是条目下标（0 = 最新）。
pub fn AppState::open_history_for(
  self : AppState,
  request_key : String,
  request_id : String?,
  cursor~ : Int32 = 0,
) -> Unit {
  let view = HistoryViewState::new(request_key, request_id)
  view.cursor = max(cursor, 0)
  let need_load = !self.history_loaded.contains(request_key)
  if need_load {
    match (self.backend, request_id, self.read_only) {
      (Some(_), Some(id), false) =>
        if !self.history_load_inflight.contains(request_key) {
          self.history_load_inflight.set(request_key, ())
          view.loading = true
          self.pending_effect = Some(LoadHistory(id))
        } else {
          view.loading = true
        }
      _ => self.history_loaded.set(request_key, ())
    }
  }
  self.history_view = Some(view)
}

///|
/// 顶栏 `[History]`：打开工作区全部请求的历史浮层。
pub fn AppState::open_all_history(self : AppState) -> Unit {
  let view = HistoryViewState::all_requests()
  let existing = match self.history_cache.get(all_history_key) {
    Some(entries) => entries
    None => []
  }
  let merged = merge_all_history_entries(
    existing,
    collect_history_cache_entries(self),
  )
  self.history_cache.set(all_history_key, merged)
  let need_load = !self.history_loaded.contains(all_history_key)
  if need_load {
    match (self.backend, self.read_only) {
      (Some(_), false) =>
        if !self.history_load_inflight.contains(all_history_key) {
          self.history_load_inflight.set(all_history_key, ())
          view.loading = true
          self.pending_effect = Some(LoadAllHistory)
        } else {
          view.loading = true
        }
      _ => self.history_loaded.set(all_history_key, ())
    }
  }
  self.history_view = Some(view)
}

///|
pub fn AppState::close_history(self : AppState) -> Unit {
  self.history_view = None
}

///|
pub fn AppState::history_entries_for_view(
  self : AppState,
) -> Array[@history.HistoryEntry] {
  match self.history_view {
    Some(view) =>
      match self.history_cache.get(view.request_key) {
        Some(entries) => entries
        None => []
      }
    None => []
  }
}

///|
pub fn AppState::copy_history_detail(self : AppState) -> Unit {
  let entries = self.history_entries_for_view()
  if entries.is_empty() {
    self.set_status("no history entry to copy", error=true)
    return
  }
  let cursor = match self.history_view {
    Some(view) => clamp(view.cursor, 0, entries.length() - 1)
    None => 0
  }
  let time_text = format_request_datetime(entries[cursor].timestamp_ms)
  let text = @history.history_detail_text(entries[cursor], time_text)
  self.pending_effect = Some(CopyText(text))
  self.set_status_now("copied history entry")
}

///|
/// 发送中的元数据（每个 send_id 一份）。
pub struct SendMetadata {
  send_id : String
  request_key : String
  request_id : String?
  request_name : String
  http_method : String
  redacted_url : String
  environment : String?
  secret_values : Array[String]
  started_at_ms : Int64
  mut stream : String?
  mut status : Int32?
  mut reason : String?
  mut headers : Array[(String, String)]
  mut event_count : Int32
  mut preview_head : String
  mut preview_tail : String
  mut preview_truncated : Bool
  mut head_closed : Bool
}

///|
let stream_preview_half_bytes : Int32 = 900

///|
fn history_utf8_len(text : String) -> Int32 {
  @utf8.encode(text).length()
}

///|
fn truncate_utf8_suffix(text : String, max_bytes : Int32) -> String {
  let chars : Array[Char] = []
  for ch in text {
    chars.push(ch)
  }
  let mut used = 0
  let mut start = chars.length()
  while start > 0 {
    let size = history_utf8_len(chars[start - 1].to_string())
    if used + size > max_bytes {
      break
    }
    used = used + size
    start = start - 1
  }
  let out = StringBuilder()
  for i = start; i < chars.length(); i = i + 1 {
    out.write_char(chars[i])
  }
  out.to_string()
}

///|
fn append_stream_preview_chunk(meta : SendMetadata, chunk : String) -> Unit {
  if chunk == "" {
    return
  }
  let chunk_bytes = history_utf8_len(chunk)
  if meta.preview_head == "" && chunk_bytes > stream_preview_half_bytes {
    let (head, _) = @history.truncate_utf8_bytes(
      chunk, stream_preview_half_bytes,
    )
    meta.preview_head = head
    meta.preview_tail = truncate_utf8_suffix(chunk, stream_preview_half_bytes)
    meta.preview_truncated = true
    meta.head_closed = true
    return
  }
  let head_sep = if meta.preview_head == "" { "" } else { "\n" }
  let head_need = history_utf8_len(head_sep) + chunk_bytes
  if !meta.head_closed &&
    history_utf8_len(meta.preview_head) + head_need <= stream_preview_half_bytes {
    meta.preview_head = meta.preview_head + head_sep + chunk
  } else {
    meta.head_closed = true
    let tail_sep = if meta.preview_tail == "" { "" } else { "\n" }
    let combined = meta.preview_tail + tail_sep + chunk
    if history_utf8_len(combined) > stream_preview_half_bytes {
      meta.preview_truncated = true
      meta.preview_tail = truncate_utf8_suffix(
        combined, stream_preview_half_bytes,
      )
    } else {
      meta.preview_tail = combined
    }
  }
}

///|
fn send_metadata_stream_preview(meta : SendMetadata) -> (String?, Bool) {
  let text = if meta.preview_head != "" && meta.preview_tail != "" {
    meta.preview_head + "\n...\n" + meta.preview_tail
  } else if meta.preview_head != "" {
    meta.preview_head
  } else {
    meta.preview_tail
  }
  if text == "" {
    return (None, false)
  }
  let (cut, cut_truncated) = @history.truncate_utf8_bytes(
    text, @history.max_stream_preview_bytes,
  )
  (Some(cut), meta.preview_truncated || cut_truncated)
}

///|
fn headers_to_history(
  headers : Array[(String, String)],
) -> Array[@history.HistoryHeader] {
  let out : Array[@history.HistoryHeader] = []
  for (name, value) in headers {
    out.push(@history.HistoryHeader::new(name, value))
  }
  out
}

///|
fn clamp_elapsed_ms(diff_ms : Int64) -> Int32 {
  if diff_ms <= 0L {
    0
  } else if diff_ms > 2147483647L {
    2147483647
  } else {
    diff_ms.to_int()
  }
}

///|
/// 每次发送开始时生成元数据与发送序号（`request_send` 在选定请求时调用）。
fn AppState::begin_send_metadata(self : AppState, key : String) -> String {
  self.next_send_seq = self.next_send_seq + 1
  let send_id = "send-" + self.next_send_seq.to_string()
  let (request_name, request_id, http_method, redacted_url, is_ws) = match
    self.details {
    Some(details) =>
      match details.request {
        Some(request) =>
          (
            details.name,
            details.id,
            request.http_method,
            request.redacted_url,
            request.is_websocket(),
          )
        None => (details.name, details.id, "", "", false)
      }
    None => ("", None, "", "", false)
  }
  let meta : SendMetadata = {
    send_id,
    request_key: key,
    request_id,
    request_name,
    http_method,
    redacted_url,
    environment: self.active_env,
    secret_values: self.collection.secret_variable_values(),
    started_at_ms: @async.now(),
    stream: if is_ws {
      Some("ws")
    } else {
      None
    },
    status: None,
    reason: None,
    headers: [],
    event_count: 0,
    preview_head: "",
    preview_tail: "",
    preview_truncated: false,
    head_closed: false,
  }
  self.send_meta.set(send_id, meta)
  self.send_id_by_key.set(key, send_id)
  self.pending_send_id = Some(send_id)
  send_id
}

///|
fn AppState::take_pending_send_id(self : AppState) -> String {
  let id = match self.pending_send_id {
    Some(id) => id
    None => ""
  }
  self.pending_send_id = None
  id
}

///|
fn AppState::send_meta_id_for(
  self : AppState,
  send_id : String,
  key : String,
) -> String? {
  if send_id != "" {
    if self.send_meta.contains(send_id) {
      Some(send_id)
    } else {
      None
    }
  } else {
    match self.send_id_by_key.get(key) {
      Some(id) if self.send_meta.contains(id) => Some(id)
      _ => None
    }
  }
}

///|
fn AppState::update_send_meta_opened(
  self : AppState,
  send_id : String,
  key : String,
  stream : String,
  status : Int32,
  reason : String,
  headers : Array[(String, String)],
) -> Unit {
  match self.send_meta_id_for(send_id, key) {
    Some(id) =>
      match self.send_meta.get(id) {
        Some(meta) => {
          let next = meta
          next.stream = Some(stream)
          next.status = Some(status)
          next.reason = Some(reason)
          next.headers = headers.copy()
          self.send_meta.set(id, next)
        }
        None => ()
      }
    None => ()
  }
}

///|
fn AppState::update_send_meta_chunk(
  self : AppState,
  send_id : String,
  key : String,
  default_stream : String?,
  chunk : String,
  count_event : Bool,
) -> Unit {
  match self.send_meta_id_for(send_id, key) {
    Some(id) =>
      match self.send_meta.get(id) {
        Some(meta) => {
          let next = meta
          if next.stream is None {
            next.stream = default_stream
          }
          if count_event {
            next.event_count = next.event_count + 1
          }
          append_stream_preview_chunk(next, chunk)
          self.send_meta.set(id, next)
        }
        None => ()
      }
    None => ()
  }
}

///|
fn AppState::consume_send_meta(
  self : AppState,
  send_id : String,
  key : String,
) -> (String, SendMetadata)? {
  let id = self.send_meta_id_for(send_id, key)
  match id {
    Some(id) =>
      match self.send_meta.get(id) {
        Some(meta) => {
          self.send_meta.remove(id)
          match self.send_id_by_key.get(meta.request_key) {
            Some(active) if active == id =>
              self.send_id_by_key.remove(meta.request_key)
            _ => ()
          }
          match self.pending_send_id {
            Some(active) if active == id => self.pending_send_id = None
            _ => ()
          }
          Some((id, meta))
        }
        None => None
      }
    None => None
  }
}

///|
fn merge_history_cache(
  cached : Array[@history.HistoryEntry],
  loaded : Array[@history.HistoryEntry],
) -> Array[@history.HistoryEntry] {
  let combined : Array[@history.HistoryEntry] = []
  for entry in cached {
    combined.push(entry)
  }
  for entry in loaded {
    if !combined.contains(entry) {
      combined.push(entry)
    }
  }
  @history.take_history_entries(@history.sort_history_entries_desc(combined))
}

///|
fn AppState::enqueue_history_write(
  self : AppState,
  request_id : String,
  entry : @history.HistoryEntry,
) -> Unit {
  let queue = match self.history_write_queues.get(request_id) {
    Some(items) => items.copy()
    None => []
  }
  queue.push(entry)
  self.history_write_queues.set(request_id, queue)
  self.dispatch_history_write(request_id)
}

///|
fn AppState::dispatch_history_write(
  self : AppState,
  request_id : String,
) -> Unit {
  if self.history_write_inflight.contains(request_id) {
    return
  }
  let queue = match self.history_write_queues.get(request_id) {
    Some(items) => items
    None => []
  }
  if queue.is_empty() {
    return
  }
  let head = queue[0]
  let rest : Array[@history.HistoryEntry] = []
  for i = 1; i < queue.length(); i = i + 1 {
    rest.push(queue[i])
  }
  if rest.is_empty() {
    self.history_write_queues.remove(request_id)
  } else {
    self.history_write_queues.set(request_id, rest)
  }
  self.history_write_inflight.set(request_id, ())
  self.pending_effect = Some(RecordHistory(request_id, head))
}

///|
fn AppState::record_history_entry(
  self : AppState,
  meta : SendMetadata,
  entry : @history.HistoryEntry,
) -> Unit {
  let clean = @history.sanitize_history_entry(entry, meta.secret_values)
  let cache = match self.history_cache.get(meta.request_key) {
    Some(entries) => entries
    None => []
  }
  let next = @history.take_history_entries(
    @history.insert_history_entry_desc(cache, clean),
  )
  self.history_cache.set(meta.request_key, next)
  match self.history_cache.get(all_history_key) {
    Some(all) =>
      self.history_cache.set(
        all_history_key,
        @history.insert_history_entry_desc(all, clean),
      )
    None => ()
  }
  if self.backend is Some(_) && !self.read_only {
    match meta.request_id {
      Some(id) => self.enqueue_history_write(id, clean)
      None => ()
    }
  }
}

///|
fn AppState::finalize_normal_send(
  self : AppState,
  send_id : String,
  key : String,
  outcome : SendOutcome,
) -> Unit {
  match self.consume_send_meta(send_id, key) {
    Some((_id, meta)) => {
      let body_preview : String? = if looks_binary(outcome) ||
        !valid_utf8_bytes(outcome.body) {
        Some(@history.binary_body_preview(outcome.size()))
      } else {
        let text = outcome.text()
        if text == "" {
          None
        } else {
          Some(text)
        }
      }
      let body_truncated = if body_preview is None {
        false
      } else if looks_binary(outcome) || !valid_utf8_bytes(outcome.body) {
        true
      } else {
        outcome.truncated
      }
      let entry : @history.HistoryEntry = {
        timestamp_ms: @async.now(),
        request_name: meta.request_name,
        http_method: meta.http_method,
        url: meta.redacted_url,
        environment: meta.environment,
        status: Some(outcome.status),
        reason: Some(outcome.reason),
        elapsed_ms: outcome.elapsed_ms,
        error: None,
        headers: headers_to_history(outcome.headers),
        body_preview,
        body_truncated,
        stream: None,
        event_count: None,
        ending: None,
      }
      self.record_history_entry(meta, entry)
    }
    None => ()
  }
}

///|
fn AppState::finalize_stream_send(
  self : AppState,
  send_id : String,
  key : String,
  end : StreamEnd,
  force_stopped : Bool,
) -> Unit {
  match self.consume_send_meta(send_id, key) {
    Some((_id, meta)) => {
      let is_stream = meta.stream is Some(_)
      if !is_stream && !force_stopped && end is Closed {
        return
      }
      let now = @async.now()
      let elapsed_ms = clamp_elapsed_ms(now - meta.started_at_ms)
      let (body_preview, body_truncated, event_count) = if is_stream {
        let (preview, truncated) = send_metadata_stream_preview(meta)
        (preview, truncated, Some(meta.event_count))
      } else {
        (None, false, None)
      }
      let (error, ending) : (String?, String?) = if force_stopped {
        (None, if is_stream { Some("stopped by user") } else { None })
      } else {
        match end {
          Closed => (None, if is_stream { Some("closed") } else { None })
          Stopped =>
            (None, if is_stream { Some("stopped by user") } else { None })
          Failed(text) =>
            (Some(text), if is_stream { Some("failed: " + text) } else { None })
        }
      }
      if !is_stream && !force_stopped && end is Closed {
        return
      }
      let should_record = is_stream || error is Some(_) || force_stopped
      if !should_record {
        return
      }
      let entry : @history.HistoryEntry = {
        timestamp_ms: now,
        request_name: meta.request_name,
        http_method: meta.http_method,
        url: meta.redacted_url,
        environment: meta.environment,
        status: meta.status,
        reason: meta.reason,
        elapsed_ms,
        error,
        headers: headers_to_history(meta.headers),
        body_preview,
        body_truncated,
        stream: meta.stream,
        event_count,
        ending,
      }
      self.record_history_entry(meta, entry)
    }
    None => ()
  }
}

///|
fn valid_utf8_bytes(bytes : Bytes) -> Bool {
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b = bytes[i].to_int()
    if b < 0x80 {
      i = i + 1
    } else if b >= 0xc2 && b <= 0xdf {
      if i + 1 >= n ||
        bytes[i + 1].to_int() < 0x80 ||
        bytes[i + 1].to_int() > 0xbf {
        return false
      }
      i = i + 2
    } else if b == 0xe0 {
      if i + 2 >= n ||
        bytes[i + 1].to_int() < 0xa0 ||
        bytes[i + 1].to_int() > 0xbf ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf {
        return false
      }
      i = i + 3
    } else if (b >= 0xe1 && b <= 0xec) || (b >= 0xee && b <= 0xef) {
      if i + 2 >= n ||
        bytes[i + 1].to_int() < 0x80 ||
        bytes[i + 1].to_int() > 0xbf ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf {
        return false
      }
      i = i + 3
    } else if b == 0xed {
      if i + 2 >= n ||
        bytes[i + 1].to_int() < 0x80 ||
        bytes[i + 1].to_int() > 0x9f ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf {
        return false
      }
      i = i + 3
    } else if b == 0xf0 {
      if i + 3 >= n ||
        bytes[i + 1].to_int() < 0x90 ||
        bytes[i + 1].to_int() > 0xbf ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf ||
        bytes[i + 3].to_int() < 0x80 ||
        bytes[i + 3].to_int() > 0xbf {
        return false
      }
      i = i + 4
    } else if b >= 0xf1 && b <= 0xf3 {
      if i + 3 >= n ||
        bytes[i + 1].to_int() < 0x80 ||
        bytes[i + 1].to_int() > 0xbf ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf ||
        bytes[i + 3].to_int() < 0x80 ||
        bytes[i + 3].to_int() > 0xbf {
        return false
      }
      i = i + 4
    } else if b == 0xf4 {
      if i + 3 >= n ||
        bytes[i + 1].to_int() < 0x80 ||
        bytes[i + 1].to_int() > 0x8f ||
        bytes[i + 2].to_int() < 0x80 ||
        bytes[i + 2].to_int() > 0xbf ||
        bytes[i + 3].to_int() < 0x80 ||
        bytes[i + 3].to_int() > 0xbf {
        return false
      }
      i = i + 4
    } else {
      return false
    }
  }
  true
}

///|
fn AppState::has_history_write_inflight(self : AppState) -> Bool {
  !self.history_write_inflight.is_empty()
}

///|
/// 退出排空用：取一个尚未发出的历史写入并标成在途（不通过 pending_effect）。
fn AppState::take_next_history_write_effect(self : AppState) -> Effect? {
  let mut chosen : String? = None
  for id, queue in self.history_write_queues {
    if !queue.is_empty() && !self.history_write_inflight.contains(id) {
      chosen = Some(id)
      break
    }
  }
  match chosen {
    Some(id) => {
      let queue = self.history_write_queues.get(id).unwrap_or([])
      if queue.is_empty() {
        return None
      }
      let head = queue[0]
      let rest : Array[@history.HistoryEntry] = []
      for i = 1; i < queue.length(); i = i + 1 {
        rest.push(queue[i])
      }
      if rest.is_empty() {
        self.history_write_queues.remove(id)
      } else {
        self.history_write_queues.set(id, rest)
      }
      self.history_write_inflight.set(id, ())
      Some(RecordHistory(id, head))
    }
    None => None
  }
}

///|
/// 历史浮层几何：尽量覆盖 Workspace + Request + Response 主体区域，
/// 四周各留 2 列 / 1 行能看到底层界面，提示「下面还有内容」。
pub fn history_popup_pane(layout : Layout) -> Pane? {
  if !popup_fits(layout) {
    return None
  }
  let w = max(layout.cols - 4, 20)
  let h = if layout.hide_header {
    max(layout.rows - 3, 6)
  } else {
    max(layout.body_bottom - layout.body_top + 1 - 1, 6)
  }
  Some({
    id: Popup,
    rect: clamp_overlay_rect(layout.cols, layout.rows, w, h),
    bordered: true,
    title: "Request History",
    focusable: false,
  })
}

///|
/// 按水平偏移裁切一行文本：跳过前 `hscroll` 列，最多保留 `max_width` 列，
/// 超宽时右侧以 `…`（ASCII 模式 `...`）提示还有内容。
fn history_line_window(
  text : String,
  max_width : Int32,
  hscroll : Int32,
  ascii : Bool,
) -> String {
  if max_width <= 0 {
    return ""
  }
  let ellipsis = if ascii { "..." } else { "…" }
  let ellipsis_w = if ascii { 3 } else { 1 }
  let budget = if max_width > ellipsis_w {
    max_width - ellipsis_w
  } else {
    max_width
  }
  let mut skip = max(hscroll, 0)
  let mut used = 0
  let shown = StringBuilder()
  for cluster in graphemes(text) {
    let cw = cluster_width(cluster)
    if skip > 0 {
      if cw <= skip {
        skip = skip - cw
      } else {
        let rem = cw - skip
        if used + rem > budget {
          break
        }
        shown.write_string(spaces(rem))
        used += rem
        skip = 0
      }
      continue
    }
    if used + cw > budget {
      break
    }
    shown.write_string(cluster.to_owned())
    used += cw
  }
  let fitted = shown.to_string()
  let total = if max_width > ellipsis_w {
    fitted + ellipsis + spaces(max_width - used - ellipsis_w)
  } else {
    fitted + spaces(max_width - used)
  }
  total
}

///|
/// 绘制历史浮层（大尺寸居中；宽屏左右分栏，窄屏单栏用 Tab/Enter 切换列表/详情）。
fn draw_history_overlay(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  view : HistoryViewState,
  entries : Array[@history.HistoryEntry],
) -> Unit {
  let pane = match history_popup_pane(layout) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let w = pane.inner_width()
  let bottom = pane.inner_bottom()
  let mut top = y
  match view.warning {
    Some(warning) =>
      if top <= bottom {
        screen.write_styled(
          x,
          top,
          truncate_to_width("warning: " + warning, w, ascii=frame.accessible),
          style_removed,
        )
        top = top + 1
      }
    None => ()
  }
  if entries.is_empty() {
    let message = if view.loading {
      "(loading history...)"
    } else {
      match view.empty_message {
        Some(message) => message
        None => "(no history for this request)"
      }
    }
    screen.write_styled(
      x,
      top,
      truncate_to_width(message, w, ascii=frame.accessible),
      style_dim,
    )
    return
  }
  let cur = clamp(view.cursor, 0, entries.length() - 1)
  let rows = max(bottom - top + 1, 1)
  let wide = w >= 64
  if wide {
    let list_w = min(max(w * 36 / 100, 24), 48)
    let sep_x = x + list_w
    let detail_x = sep_x + 2
    let detail_w = max(w - list_w - 3, 1)
    let start = if cur >= rows { cur - rows + 1 } else { 0 }
    for row = 0; row < rows; row = row + 1 {
      let idx = start + row
      if idx < entries.length() {
        let selected = idx == cur
        let mark = if selected { "> " } else { "  " }
        let summary = @history.history_summary_line(
          entries[idx],
          format_request_clock(entries[idx].timestamp_ms),
        )
        screen.write_styled(
          x,
          top + row,
          truncate_to_width(mark + summary, list_w, ascii=frame.accessible),
          if selected {
            style_title
          } else {
            style_default
          },
        )
      }
    }
    let sep = if frame.accessible { "|" } else { "│" }
    for row = 0; row < rows; row = row + 1 {
      screen.set_styled(sep_x, top + row, sep, style_dim)
    }
    paint_scrollbar(
      screen,
      sep_x,
      top,
      bottom,
      start,
      entries.length(),
      rows,
      ascii=frame.accessible,
      style=style_focus,
    )
    let detail_lines = @history.history_detail_lines(
      entries[cur],
      format_request_datetime(entries[cur].timestamp_ms),
    )
    let detail_scrollbar = if detail_lines.length() > rows { 1 } else { 0 }
    let text_w = max(detail_w - detail_scrollbar, 1)
    let max_scroll = max(detail_lines.length() - rows, 0)
    let scroll = clamp(view.detail_scroll, 0, max_scroll)
    for row = 0; row < rows; row = row + 1 {
      let idx = scroll + row
      if idx < detail_lines.length() {
        screen.write_styled(
          detail_x,
          top + row,
          history_line_window(
            detail_lines[idx],
            text_w,
            view.detail_hscroll,
            frame.accessible,
          ),
          if row == 0 && scroll == 0 {
            style_title
          } else {
            style_default
          },
        )
      }
    }
    // 详情内容超出宽度/高度时，在右边界画滚动条提示还有内容
    paint_scrollbar(
      screen,
      pane.inner_right(),
      top,
      bottom,
      scroll,
      detail_lines.length(),
      rows,
      ascii=frame.accessible,
      style=style_title,
    )
  } else if view.detail_focus {
    let detail_lines = @history.history_detail_lines(
      entries[cur],
      format_request_datetime(entries[cur].timestamp_ms),
    )
    let detail_scrollbar = if detail_lines.length() > rows { 1 } else { 0 }
    let text_w = max(w - detail_scrollbar, 1)
    let max_scroll = max(detail_lines.length() - rows, 0)
    let scroll = clamp(view.detail_scroll, 0, max_scroll)
    for row = 0; row < rows; row = row + 1 {
      let idx = scroll + row
      if idx < detail_lines.length() {
        screen.write_styled(
          x,
          top + row,
          history_line_window(
            detail_lines[idx],
            text_w,
            view.detail_hscroll,
            frame.accessible,
          ),
          style_default,
        )
      }
    }
    paint_scrollbar(
      screen,
      pane.rect.right,
      top,
      bottom,
      scroll,
      detail_lines.length(),
      rows,
      ascii=frame.accessible,
      style=style_title,
    )
  } else {
    let start = if cur >= rows { cur - rows + 1 } else { 0 }
    for row = 0; row < rows; row = row + 1 {
      let idx = start + row
      if idx < entries.length() {
        let selected = idx == cur
        let mark = if selected { "> " } else { "  " }
        let summary = @history.history_summary_line(
          entries[idx],
          format_request_clock(entries[idx].timestamp_ms),
        )
        screen.write_styled(
          x,
          top + row,
          truncate_to_width(mark + summary, w, ascii=frame.accessible),
          if selected {
            style_title
          } else {
            style_default
          },
        )
      }
    }
    paint_scrollbar(
      screen,
      pane.rect.right,
      top,
      bottom,
      start,
      entries.length(),
      rows,
      ascii=frame.accessible,
      style=style_title,
    )
  }
}

///|
fn AppState::apply_history_outcome(
  self : AppState,
  result : HistoryOutcome,
) -> Unit {
  match result.op {
    LoadOp | LoadAllOp => {
      let key = match result.op {
        LoadAllOp => all_history_key
        _ => "id:" + result.request_id
      }
      self.history_load_inflight.remove(key)
      match self.history_view {
        Some(view) if view.request_key == key => view.loading = false
        _ => ()
      }
      if result.ok {
        let cached = match self.history_cache.get(key) {
          Some(entries) => entries
          None => []
        }
        let merged = match result.op {
          LoadAllOp => merge_all_history_entries(cached, result.entries)
          _ => merge_history_cache(cached, result.entries)
        }
        self.history_cache.set(key, merged)
        self.history_loaded.set(key, ())
        match result.warning {
          Some(warning) => {
            match self.history_view {
              Some(view) if view.request_key == key =>
                view.warning = Some(warning)
              _ => ()
            }
            self.set_status("history: " + warning)
          }
          None => ()
        }
      }
    }
    RecordOp => {
      self.history_write_inflight.remove(result.request_id)
      self.dispatch_history_write(result.request_id)
    }
  }
}

///|
/// Response 面板历史入口的帧快照（`Some` 表示当前请求可打开历史浮层）。
#derive(Eq, Debug)
pub(all) struct ResponseHistoryFrame {
  loading : Bool
}

///|
/// Response 面板历史按钮文本（`History ▾`）。
pub fn response_history_button_label(ascii : Bool) -> String {
  if ascii {
    "History v"
  } else {
    "History ▾"
  }
}

///|
/// Response 标签行为历史按钮预留的列宽（面板太窄时不显示）。
pub fn response_history_button_reserve(width : Int32) -> Int32 {
  if width >= 30 {
    display_width("History ▾")
  } else {
    0
  }
}

///|
pub fn AppState::response_history_button_visible(self : AppState) -> Bool {
  self.history_request_key() is Some(_)
}

///|
pub fn AppState::response_history_frame(
  self : AppState,
) -> ResponseHistoryFrame? {
  match self.history_request_key() {
    Some(key) => Some({ loading: self.history_load_inflight.contains(key), })
    None => None
  }
}

///|
/// Response 面板内 `History ▾` 按钮的屏幕矩形（0-based）。
pub fn response_history_button_rect(
  layout : Layout,
  visible : Bool,
  reserve_wrap~ : Bool = true,
) -> Rect? {
  if !visible {
    return None
  }
  let pane = match
    layout.pane(if layout.single_column { PaneId::List } else { Response }) {
    Some(pane) => pane
    None => return None
  }
  let width = pane.inner_width()
  let hist_w = response_history_button_reserve(width)
  if hist_w <= 0 {
    return None
  }
  let wrap_w = if reserve_wrap { wrap_badge_reserve(width) } else { 0 }
  let left = pane.inner_left() + width - wrap_w - hist_w
  let row = pane.inner_top()
  if left < pane.inner_left() || row > pane.inner_bottom() {
    return None
  }
  Some({ left, top: row, right: left + hist_w - 1, bottom: row, })
}

///|
pub fn AppState::response_history_button_hit(
  self : AppState,
  layout : Layout,
  col : Int32,
) -> Bool {
  if !self.response_history_button_visible() {
    return false
  }
  let reserve_wrap = self.response != Idle && self.response_view is Some(_)
  match response_history_button_rect(layout, true, reserve_wrap~) {
    Some(rect) => {
      let col0 = col - 1
      col0 >= rect.left && col0 <= rect.right
    }
    None => false
  }
}

///|
/// 系统本地时区：首次格式化历史时间时解析一次，失败回落 UTC。
let cached_local_zone : Ref[@time.Zone?] = Ref(None)

///|
fn local_time_zone() -> @time.Zone {
  match cached_local_zone.val {
    Some(zone) => zone
    None => {
      let zone = @time.local_zone() catch { _ => @time.utc_zone }
      cached_local_zone.val = Some(zone)
      zone
    }
  }
}

///|
fn zero_pad_int(value : Int32, width : Int32) -> String {
  let negative = value < 0
  let digits = (if negative { -value } else { value }).to_string()
  let out = StringBuilder()
  if negative {
    out.write_char('-')
  }
  for i = digits.length(); i < width; i = i + 1 {
    out.write_char('0')
  }
  out.write_string(digits)
  out.to_string()
}

///|
fn format_clock_in_zone(timestamp_ms : Int64, zone : @time.Zone) -> String {
  let time = @time.unix(timestamp_ms / 1000L, zone~) catch {
    _ => return "--:--:--"
  }
  "\{zero_pad_int(time.hour(), 2)}:\{zero_pad_int(time.minute(), 2)}:\{zero_pad_int(time.second(), 2)}"
}

///|
fn format_datetime_in_zone(timestamp_ms : Int64, zone : @time.Zone) -> String {
  let time = @time.unix(timestamp_ms / 1000L, zone~) catch {
    _ => return "unknown time"
  }
  "\{zero_pad_int(time.year(), 4)}-\{zero_pad_int(time.month(), 2)}-\{zero_pad_int(time.day(), 2)} \{zero_pad_int(time.hour(), 2)}:\{zero_pad_int(time.minute(), 2)}:\{zero_pad_int(time.second(), 2)}"
}

///|
/// 历史列表里的请求时间（本地 `HH:MM:SS`）。
fn format_request_clock(timestamp_ms : Int64) -> String {
  format_clock_in_zone(timestamp_ms, local_time_zone())
}

///|
/// 历史详情里的请求时间（本地 `YYYY-MM-DD HH:MM:SS`）。
fn format_request_datetime(timestamp_ms : Int64) -> String {
  format_datetime_in_zone(timestamp_ms, local_time_zone())
}

///|
/// 历史条目的去重标识（用于合并全部请求历史）。
fn history_entry_identity(entry : @history.HistoryEntry) -> String {
  let status = match entry.status {
    Some(code) => code.to_string()
    None => "-"
  }
  let error = match entry.error {
    Some(text) => text
    None => ""
  }
  "\{entry.timestamp_ms}|\{entry.request_name}|\{entry.http_method}|\{entry.url}|\{status}|\{entry.elapsed_ms}|\{error}"
}

///|
/// 合并两份历史条目（去重）并按时间倒序；不裁剪总数。
fn merge_all_history_entries(
  a : Array[@history.HistoryEntry],
  b : Array[@history.HistoryEntry],
) -> Array[@history.HistoryEntry] {
  let map : Map[String, @history.HistoryEntry] = Map([])
  for entry in a {
    map.set(history_entry_identity(entry), entry)
  }
  for entry in b {
    map.set(history_entry_identity(entry), entry)
  }
  let out : Array[@history.HistoryEntry] = []
  for _, entry in map {
    out.push(entry)
  }
  @history.sort_history_entries_desc(out)
}

///|
/// 收集当前会话里各请求已缓存的历史条目（不含全部历史键）。
fn collect_history_cache_entries(
  self : AppState,
) -> Array[@history.HistoryEntry] {
  let out : Array[@history.HistoryEntry] = []
  for key, entries in self.history_cache {
    if key != all_history_key {
      for entry in entries {
        out.push(entry)
      }
    }
  }
  out
}
