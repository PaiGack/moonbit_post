///|
/// SSE / 流式响应：建连 + 发请求 + 读响应头后**不**一次读干 body，
/// 而是按 `next_event()` 增量吐事件。
///
/// 与 `send` 共用 `open_once` / `read_response_from_head`：只有响应头里
/// `Content-Type: text/event-stream` 才走流式，其余照常读干返回 `Full`。
///
/// 超时语义：连接 + 响应头仍受 `timeout_ms` 管；之后每次读的**空闲**超时
/// 也是 `timeout_ms`（这么长时间没有新字节才算死），长连接才不会被整包超时掐掉。

///|
/// `open_stream` 的两种结果：SSE 流，或普通响应（已读干）。
pub(all) enum StreamOpen {
  /// 响应是 `text/event-stream`，用 `next_event()` 增量读
  Sse(SseStream)
  /// 不是 SSE，body 已按常规读完
  Full(HttpResponse)
}

///|
/// SSE 流：持有一条连接 + 增量解析器。
#warnings("-pub_struct_all_private")
pub struct SseStream {
  priv conn : Conn
  priv chunked : Bool
  priv mut off : Int32
  priv mut consumed : Int64
  /// 定长 body 还剩多少字节没喂给解析器；`None` = 读到 EOF
  priv mut remaining : Int32?
  priv parser : SseParser
  priv queue : Array[SseEvent]
  priv mut qidx : Int32
  /// 对端已关（或分块结尾块到了），不再读
  priv mut eof : Bool
  priv mut flushed : Bool
  priv head : ResponseHead
  priv opts : RequestOptions
  priv timeline : Array[TimelineEntry]
  priv started : Int64
  priv cookies_stored : Int32
}

///|
/// 响应状态码。
pub fn SseStream::status(self : SseStream) -> Int32 {
  self.head.status
}

///|
/// 响应原因短语。
pub fn SseStream::reason(self : SseStream) -> String {
  self.head.reason
}

///|
/// 响应头（原始列表）。
pub fn SseStream::headers(self : SseStream) -> Array[Header] {
  self.head.headers
}

///|
/// 取一个响应头（大小写不敏感合并）。
pub fn SseStream::header(self : SseStream, name : String) -> String? {
  header_merged(self.head.headers, name)
}

///|
/// 时间线（设置项、请求头、响应头）。
pub fn SseStream::timeline(self : SseStream) -> Array[TimelineEntry] {
  self.timeline
}

///|
/// 从建连到现在的墙钟毫秒数。
pub fn SseStream::elapsed_ms(self : SseStream) -> Int64 {
  @async.now() - self.started
}

///|
/// 关掉底层连接（幂等；`next_event` 结束后也调一次即可）。
pub fn SseStream::close(self : SseStream) -> Unit {
  self.eof = true
  self.conn.transport.close()
}

///|
/// 建连/重定向链上写入 Cookie Jar 的条数。
pub fn SseStream::cookies_stored(self : SseStream) -> Int32 {
  self.cookies_stored
}

///|
/// 打开发起一次流式请求。响应头里 `Content-Type: text/event-stream` 走流式，
/// 否则读干 body 返回 `Full`（调用方把它当普通响应处理）。
pub async fn open_stream(
  req : HttpRequest,
  options? : RequestOptions,
) -> StreamOpen raise HttpError {
  let opts = options.unwrap_or(RequestOptions::default())
  if req.url.is_ws() {
    raise UnsupportedScheme(req.url.scheme)
  }
  let started = @async.now()
  let timeline = options_timeline(opts)
  let explicit_cookie = req.has_header("Cookie")
  let jar = opts.cookie_jar
  let result = @async.with_timeout_opt(opts.timeout_ms, () => {
    async fn inner() -> StreamOpen raise HttpError {
      let mut current_req = req
      let mut stored_total = 0
      for hop = 0; ; hop = hop + 1 {
        let now = @async.now()
        let hop_req = prepare_hop_request(
          current_req, jar, explicit_cookie, now,
        )
        let (conn, head, body_start) = open_once(hop_req, opts, timeline)
        // 取消与响应头读取撞在同一轮调度时，IOCP 的读可能先以已完成的值返回，
        // 此时 @async.with_timeout_opt 会优先返回 f 的结果而不是 None。
        // 在把连接交给 SSE 流之前补一次取消检查，确保外层走超时分支。
        if @async.is_being_cancelled() {
          conn.transport.close()
          rethrow_if_cancelled()
        }
        // 取消检查可能已经消化了随响应头一起读进 buf 的 body 字节；
        // 重新从缓冲起算偏移，避免 Content-Length: 0 的响应漏掉初始 EOF 而卡住。
        let body_start = if body_start > conn.buf.length() {
          0
        } else {
          body_start
        }
        stored_total = stored_total +
          absorb_set_cookie(head, hop_req.url, jar, timeline, now)
        let location = if is_redirect_status(head.status) &&
          opts.follow_redirects {
          header_merged(head.headers, "Location")
        } else {
          None
        }
        match location {
          Some(loc) => {
            if hop >= opts.max_redirects {
              conn.transport.close()
              raise BadResponse(
                "too many redirects (max \{opts.max_redirects})",
              )
            }
            let next_url = current_req.url.resolve(loc) catch {
              UnsupportedScheme(scheme) => {
                conn.transport.close()
                raise UnsupportedScheme(
                  "redirect to unsupported scheme: " + scheme,
                )
              }
              err => {
                conn.transport.close()
                raise err
              }
            }
            if next_url.is_ws() {
              conn.transport.close()
              raise UnsupportedScheme(
                "redirect to unsupported scheme: " + next_url.scheme,
              )
            }
            let (next_req, mode_label) = redirect_request(
              current_req,
              head.status,
              next_url,
            )
            timeline.push({
              kind: Info,
              text: "Redirect \{head.status} -> \{next_url.to_string()} (\{mode_label})",
            })
            conn.transport.close()
            current_req = next_req
            continue
          }
          None => ()
        }
        if is_event_stream(head) {
          let mode = body_mode(head, Some(current_req.verb))
          let (chunked, remaining) = match mode {
            Chunked => (true, None)
            Fixed(n) => (false, Some(n))
            UntilEof => (false, None)
            Empty => (false, Some(0))
          }
          let initial_eof = match remaining {
            Some(rem) => rem <= 0
            None => false
          }
          let stream : SseStream = {
            conn,
            chunked,
            off: body_start,
            consumed: 0L,
            remaining,
            parser: SseParser::new(),
            queue: [],
            qidx: 0,
            eof: initial_eof,
            flushed: false,
            head,
            opts,
            timeline,
            started,
            cookies_stored: stored_total,
          }
          return Sse(stream)
        }
        defer conn.transport.close()
        let resp = read_response_from_head(
          conn,
          head,
          body_start,
          hop_req.verb,
          started,
          opts,
          timeline,
          stored_total,
        )
        rethrow_if_cancelled()
        return Full(resp)
      }
      abort("unreachable")
    }
    Ok(inner()) catch {
      e => Err(e)
    }
  }) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(opts.timeout_ms)
    Some(Ok(open)) => open
    Some(Err(e)) => raise e
  }
}

///|
fn is_event_stream(head : ResponseHead) -> Bool {
  match header_merged(head.headers, "Content-Type") {
    Some(ct) => ct.to_lower().contains("text/event-stream")
    None => false
  }
}

///|
/// 一次从缓冲里能解出的最大字节数（防分块注水把内存吃光）。
let max_sse_decoded_per_step : Int32 = 8 * 1024 * 1024

///|
/// 把 `conn.buf` 里已有的新字节解出来喂给解析器（不读 socket）。
fn SseStream::step(self : SseStream) -> Unit raise HttpError {
  if self.eof {
    return
  }
  let data = self.conn.buf.to_bytes()
  if self.chunked {
    let decoded = @buffer.Buffer()
    let (next, state, truncated) = decode_chunked_step(
      data,
      self.off,
      decoded,
      max_sse_decoded_per_step,
    )
    if truncated {
      raise BadChunked(
        "chunked SSE payload exceeds " +
        max_sse_decoded_per_step.to_string() +
        " bytes",
      )
    }
    self.consumed = self.consumed + (next - self.off).to_int64()
    self.off = next
    if decoded.length() > 0 {
      for ev in self.parser.feed(decoded.to_bytes()) {
        self.queue.push(ev)
      }
    }
    if state is Done {
      self.eof = true
    }
  } else {
    let avail = data.length() - self.off
    let take = match self.remaining {
      Some(rem) => @cmp.minimum(rem, avail)
      None => avail
    }
    if take > 0 {
      for ev in self.parser.feed(data[self.off:self.off + take]) {
        self.queue.push(ev)
      }
      self.consumed = self.consumed + take.to_int64()
      self.off = self.off + take
      match self.remaining {
        Some(rem) => {
          let left = rem - take
          self.remaining = Some(left)
          if left <= 0 {
            self.eof = true
          }
        }
        None => ()
      }
    }
  }
  // 缓冲前缀压缩：长连接不能让已消费前缀一直堆在 `conn.buf` 里
  if self.off >= data.length() {
    self.conn.buf.reset()
    self.off = 0
  } else if self.off >= 65536 || self.off * 2 >= data.length() {
    self.conn.buf.reset()
    self.conn.buf.write_bytesview(data[self.off:])
    self.off = 0
  }
}

///|
/// 从连接再读一批字节（空闲超时 = `timeout_ms`）。返回 `false` 表示对端关闭。
async fn SseStream::pump_more(self : SseStream) -> Bool raise HttpError {
  let result : Result[Int32, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[Int32, HttpError] {
        let result = Ok(self.conn.pump(4096)) catch { e => Err(e) }
        rethrow_if_cancelled()
        result
      }
      once()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(self.opts.timeout_ms)
    Some(Ok(n)) => n > 0
    Some(Err(e)) => raise e
  }
}

///|
/// 取下一条事件；返回 `None` 表示流结束（对端关闭 / 分块结尾块到了）。
/// 没有新字节时会等（空闲超时 `timeout_ms`，超了抛 `Timeout`）。
pub async fn SseStream::next_event(
  self : SseStream,
) -> SseEvent? raise HttpError {
  while true {
    self.step()
    if self.qidx < self.queue.length() {
      let event = self.queue[self.qidx]
      self.qidx = self.qidx + 1
      if self.qidx >= self.queue.length() {
        self.queue.clear()
        self.qidx = 0
      }
      return Some(event)
    }
    if self.eof {
      if !self.flushed {
        self.flushed = true
        for ev in self.parser.finish() {
          self.queue.push(ev)
        }
        if self.qidx < self.queue.length() {
          continue
        }
      }
      return None
    }
    if self.chunked &&
      self.conn.buf.length() - self.off > max_sse_decoded_per_step + 65536 {
      raise BadChunked("chunked body too large")
    }
    if !self.pump_more() {
      if self.chunked && !self.eof {
        raise Io(
          "chunked body ended early: got " +
          self.consumed.to_string() +
          " bytes",
        )
      }
      match self.remaining {
        Some(rem) if rem > 0 =>
          raise Io("body ended early: " + rem.to_string() + " bytes remaining")
        _ => ()
      }
      self.eof = true
    }
  }
  abort("unreachable")
}
