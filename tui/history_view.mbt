///|
/// 请求历史浮层状态、发送元数据与 TUI 侧采集/队列辅助。

///|
/// 历史浮层状态（只展示打开时选中的请求）。
#derive(Eq, Debug)
pub(all) struct HistoryViewState {
  request_key : String
  request_id : String?
  mut cursor : Int32
  mut detail_scroll : Int32
  mut detail_focus : Bool
  mut loading : Bool
  mut warning : String?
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
    detail_focus: false,
    loading: false,
    warning: None,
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
}

///|
pub fn HistoryViewState::scroll_detail(
  self : HistoryViewState,
  delta : Int32,
) -> Unit {
  self.detail_scroll = max(self.detail_scroll + delta, 0)
}

///|
pub fn AppState::open_history(self : AppState) -> Unit {
  self.close_response_history_menu()
  let key = match self.current_request_key() {
    Some(key) => key
    None => {
      self.set_status("no request selected for history", error=true)
      return
    }
  }
  let request_id = match self.details {
    Some(details) => details.id
    None => None
  }
  let view = HistoryViewState::new(key, request_id)
  let need_load = !self.history_loaded.contains(key)
  if need_load {
    match (self.backend, request_id, self.read_only) {
      (Some(_), Some(id), false) =>
        if !self.history_load_inflight.contains(key) {
          self.history_load_inflight.set(key, ())
          view.loading = true
          self.pending_effect = Some(LoadHistory(id))
        } else {
          view.loading = true
        }
      _ => self.history_loaded.set(key, ())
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
/// 绘制历史浮层（居中；宽屏左右分栏，窄屏单栏用 Tab/Enter 切换列表/详情）。
fn draw_history_overlay(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  view : HistoryViewState,
  entries : Array[@history.HistoryEntry],
) -> Unit {
  let pane = match centered_popup_pane(layout, "Request History", 84, 18) {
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
      "(no history for this request)"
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
    let list_w = min(max(w * 36 / 100, 24), 38)
    let detail_x = x + list_w + 2
    let detail_w = max(w - list_w - 2, 1)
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
    let detail_lines = @history.history_detail_lines(
      entries[cur],
      format_request_datetime(entries[cur].timestamp_ms),
    )
    let max_scroll = max(detail_lines.length() - rows, 0)
    let scroll = clamp(view.detail_scroll, 0, max_scroll)
    for row = 0; row < rows; row = row + 1 {
      let idx = scroll + row
      if idx < detail_lines.length() {
        screen.write_styled(
          detail_x,
          top + row,
          truncate_to_width(detail_lines[idx], detail_w, ascii=frame.accessible),
          if row == 0 && scroll == 0 {
            style_title
          } else {
            style_default
          },
        )
      }
    }
  } else if view.detail_focus {
    let detail_lines = @history.history_detail_lines(
      entries[cur],
      format_request_datetime(entries[cur].timestamp_ms),
    )
    let max_scroll = max(detail_lines.length() - rows, 0)
    let scroll = clamp(view.detail_scroll, 0, max_scroll)
    for row = 0; row < rows; row = row + 1 {
      let idx = scroll + row
      if idx < detail_lines.length() {
        screen.write_text(
          x,
          top + row,
          truncate_to_width(detail_lines[idx], w, ascii=frame.accessible),
        )
      }
    }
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
  }
}

///|
fn AppState::apply_history_outcome(
  self : AppState,
  result : HistoryOutcome,
) -> Unit {
  match result.op {
    LoadOp => {
      let key = "id:" + result.request_id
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
        let merged = merge_history_cache(cached, result.entries)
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
/// Response 面板正在只读查看的历史条目。
#derive(Eq, Debug)
pub(all) struct ResponseHistorySelection {
  request_key : String
  entry : @history.HistoryEntry
}

///|
/// Response 面板历史下拉与只读查看所需的帧快照。
#derive(Eq, Debug)
pub(all) struct ResponseHistoryFrame {
  menu_open : Bool
  cursor : Int32
  entries : Array[@history.HistoryEntry]
  selected : @history.HistoryEntry?
  loading : Bool
}

///|
/// Response 面板历史按钮文本（`History ▾` / `History ▴`）。
pub fn response_history_button_label(open : Bool, ascii : Bool) -> String {
  if ascii {
    if open {
      "History ^"
    } else {
      "History v"
    }
  } else if open {
    "History ▴"
  } else {
    "History ▾"
  }
}

///|
/// Response 标签行为历史下拉按钮预留的列宽（面板太窄时不显示）。
pub fn response_history_button_reserve(width : Int32) -> Int32 {
  if width >= 30 {
    display_width("History▾")
  } else {
    0
  }
}

///|
pub fn AppState::current_response_history_entries(
  self : AppState,
) -> Array[@history.HistoryEntry] {
  match self.current_request_key() {
    Some(key) =>
      match self.history_cache.get(key) {
        Some(entries) => entries
        None => []
      }
    None => []
  }
}

///|
pub fn AppState::current_response_history_entry(
  self : AppState,
) -> @history.HistoryEntry? {
  match (self.current_request_key(), self.response_history_selected) {
    (Some(key), Some(selection)) if selection.request_key == key =>
      Some(selection.entry)
    _ => None
  }
}

///|
pub fn AppState::response_history_button_visible(self : AppState) -> Bool {
  self.current_request_key() is Some(_)
}

///|
pub fn AppState::response_history_frame(
  self : AppState,
) -> ResponseHistoryFrame? {
  match self.current_request_key() {
    Some(key) => {
      let entries = match self.history_cache.get(key) {
        Some(items) => items
        None => []
      }
      Some({
        menu_open: self.response_history_menu,
        cursor: self.response_history_cursor,
        entries,
        selected: self.current_response_history_entry(),
        loading: self.history_load_inflight.contains(key),
      })
    }
    None => None
  }
}

///|
pub fn AppState::open_response_history_menu(self : AppState) -> Unit {
  if self.response_history_menu {
    self.close_response_history_menu()
    return
  }
  let key = match self.current_request_key() {
    Some(key) => key
    None => {
      self.set_status("no request selected for history", error=true)
      return
    }
  }
  self.response_history_menu = true
  self.response_history_cursor = 0
  if self.response_view is None {
    self.response_view = Some(Body)
  }
  if !self.history_loaded.contains(key) {
    let request_id = match self.details {
      Some(details) => details.id
      None => None
    }
    match (self.backend, request_id, self.read_only) {
      (Some(_), Some(id), false) =>
        if !self.history_load_inflight.contains(key) {
          self.history_load_inflight.set(key, ())
          self.pending_effect = Some(LoadHistory(id))
        }
      _ => self.history_loaded.set(key, ())
    }
  }
}

///|
pub fn AppState::close_response_history_menu(self : AppState) -> Unit {
  self.response_history_menu = false
  self.response_history_cursor = 0
}

///|
pub fn AppState::clear_response_history_selection(self : AppState) -> Unit {
  self.response_history_selected = None
  self.response_history_menu = false
  self.response_history_cursor = 0
}

///|
pub fn AppState::move_response_history_cursor(
  self : AppState,
  delta : Int32,
) -> Unit {
  let entries = self.current_response_history_entries()
  let max_cursor = entries.length()
  self.response_history_cursor = clamp(
    self.response_history_cursor + delta,
    0,
    max_cursor,
  )
}

///|
pub fn AppState::select_response_history_menu_row(self : AppState) -> Unit {
  let key = match self.current_request_key() {
    Some(key) => key
    None => {
      self.close_response_history_menu()
      return
    }
  }
  let entries = self.current_response_history_entries()
  let cursor = clamp(self.response_history_cursor, 0, entries.length())
  if cursor == 0 {
    self.response_history_selected = None
  } else {
    self.response_history_selected = Some({
      request_key: key,
      entry: entries[cursor - 1],
    })
  }
  self.close_response_history_menu()
  self.response_cursor = 0
  self.response_scroll.to_top()
  self.folds.clear()
  self.folds_version = self.folds_version + 1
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
/// Response 历史下拉浮层的屏幕矩形（0-based，带边框）。
pub fn response_history_menu_rect(
  layout : Layout,
  entries_count : Int32,
) -> Rect? {
  let pane = match
    layout.pane(if layout.single_column { PaneId::List } else { Response }) {
    Some(pane) => pane
    None => return None
  }
  let inner_w = pane.inner_width()
  let menu_w = min(inner_w, max(layout.cols - 2, 20))
  if menu_w < 12 {
    return None
  }
  let desired_inner_left = pane.inner_left()
  let left = max(desired_inner_left - 1, 0)
  let right = min(left + menu_w + 1, layout.cols - 1)
  let top = pane.inner_top() + 1
  let max_bottom = max(layout.rows - 2, top + 2)
  let needed_rows = 2 + 1 + entries_count
  let height = min(needed_rows, max_bottom - top + 1)
  if height < 3 || right - left < 4 {
    return None
  }
  Some({ left, top, right, bottom: min(top + height - 1, layout.rows - 1), })
}

///|
fn response_history_menu_window(
  cursor : Int32,
  total : Int32,
  visible : Int32,
) -> Int32 {
  if total <= visible || visible <= 0 {
    0
  } else {
    clamp(cursor - visible + 1, 0, total - visible)
  }
}

///|
/// 把历史条目转成 Response 面板内容行（第 0 行占位给标签行）。
pub fn history_response_lines(
  entry : @history.HistoryEntry,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = [DetailLine::plain("", style_default)]
  let detail = @history.history_detail_lines(
    entry,
    format_request_datetime(entry.timestamp_ms),
  )
  for i, text in detail {
    lines.push(
      DetailLine::plain(text, if i == 0 { style_title } else { style_default }),
    )
  }
  lines
}

///|
/// 绘制 Response 面板的历史下拉浮层。
fn draw_response_history_menu(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  history : ResponseHistoryFrame,
) -> Unit {
  let rect = match
    response_history_menu_rect(layout, history.entries.length()) {
    Some(rect) => rect
    None => return
  }
  let pane : Pane = {
    id: Popup,
    rect,
    bordered: true,
    title: "History",
    focusable: false,
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let w = pane.inner_width()
  let rows = pane.inner_height()
  let entries = history.entries
  let cursor = clamp(history.cursor, 0, entries.length())
  if entries.is_empty() {
    let row0 = if cursor == 0 { "> Live response" } else { "  Live response" }
    screen.write_styled(
      x,
      y,
      truncate_to_width(row0, w, ascii=frame.accessible),
      if cursor == 0 {
        style_title
      } else {
        style_default
      },
    )
    if rows > 1 {
      let message = if history.loading {
        "(loading history...)"
      } else {
        "(no history for this request)"
      }
      screen.write_styled(
        x,
        y + 1,
        truncate_to_width("  " + message, w, ascii=frame.accessible),
        style_dim,
      )
    }
    return
  }
  let total = 1 + entries.length()
  let start = response_history_menu_window(cursor, total, rows)
  for row = 0; row < rows; row = row + 1 {
    let idx = start + row
    if idx >= total {
      break
    }
    let selected = idx == cursor
    if idx == 0 {
      let is_live = history.selected is None
      let mark = if selected { "> " } else if is_live { "* " } else { "  " }
      screen.write_styled(
        x,
        y + row,
        truncate_to_width(mark + "Live response", w, ascii=frame.accessible),
        if selected {
          style_title
        } else if is_live {
          style_active
        } else {
          style_default
        },
      )
    } else {
      let entry = entries[idx - 1]
      let is_current = match history.selected {
        Some(current) => current == entry
        None => false
      }
      let mark = if selected { "> " } else if is_current { "* " } else { "  " }
      let summary = @history.history_summary_line(
        entry,
        format_request_clock(entry.timestamp_ms),
      )
      screen.write_styled(
        x,
        y + row,
        truncate_to_width(mark + summary, w, ascii=frame.accessible),
        if selected {
          style_title
        } else {
          style_default
        },
      )
    }
  }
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
