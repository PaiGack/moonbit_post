///|
/// 报告输出：`text` 给人看，`json` 给机器读。两种都从 `RunReport` 来，纯函数。
///
/// text 形态：
///
/// ```text
/// moonbit_post demo — 3 passed, 1 failed, 0 errored (4 total)
///
/// PASS  POST  http://127.0.0.1:8080/auth/login  200  12ms
/// FAIL  GET   http://127.0.0.1:8080/users       500  8ms
///       json_path $.token exists → json_path $.token: not found
/// ERROR DELETE http://127.0.0.1:8080/users/42   connect failed: ...
/// ```
///
/// json 形态是一个对象：`{ collection, summary: {...}, cases: [...] }`。

///|

///|
/// 清洗将直接打印到终端的外部文本（响应头/响应体失败信息、URL、错误文案）：
/// 把 ESC/CSI/OSC 等 C0/C1 控制符替换成可见 `?`，换行/制表收成空格，防止终端转义注入。
fn sanitize_report_text(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    let code = ch.to_int()
    if code == 0x09 || code == 0x0a || code == 0x0d {
      out.write_char(' ')
    } else if code < 0x20 || (code >= 0x7f && code <= 0x9f) {
      out.write_char('?')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 清洗要打印的响应体：保留换行（方便阅读 JSON / 逐行文本），其余控制字符
/// 处理同 `sanitize_report_text`，防止响应体里的终端转义注入。
fn sanitize_report_body(text : String) -> String {
  let out = StringBuilder()
  let mut last_cr = false
  for ch in text {
    let code = ch.to_int()
    if code == 0x0d {
      out.write_char('\n')
      last_cr = true
    } else if code == 0x0a {
      if !last_cr {
        out.write_char('\n')
      }
      last_cr = false
    } else {
      last_cr = false
      if code == 0x09 {
        out.write_char(' ')
      } else if code < 0x20 || (code >= 0x7f && code <= 0x9f) {
        out.write_char('?')
      } else {
        out.write_char(ch)
      }
    }
  }
  out.to_string()
}

///|
/// text 形态的报告。
pub fn RunReport::to_text(self : RunReport) -> String {
  let buf = StringBuilder()
  buf.write_string(
    sanitize_report_text(self.collection_name) +
    " — " +
    self.passed_count().to_string() +
    " passed, " +
    self.failed_count().to_string() +
    " failed, " +
    self.errored_count().to_string() +
    " errored (" +
    self.cases.length().to_string() +
    " total)",
  )
  buf.write_char('\n')
  for c in self.cases {
    buf.write_char('\n')
    let status = match c.status {
      Some(s) => s.to_string()
      None => "-"
    }
    let head = match c.outcome {
      Passed => "PASS "
      AssertFailed(_) => "FAIL "
      Errored(_) => "ERROR"
    }
    buf.write_string(
      head +
      "  " +
      sanitize_report_text(c.http_method) +
      " " +
      sanitize_report_text(c.url) +
      "  " +
      status +
      "  " +
      c.elapsed_ms.to_string() +
      "ms",
    )
    for assertion in c.asserts.results {
      match assertion.verdict {
        Pass => ()
        Fail(msg) => {
          buf.write_char('\n')
          buf.write_string("       " + sanitize_report_text(msg))
        }
      }
    }
    match c.error {
      Some(err) => {
        buf.write_char('\n')
        buf.write_string("       " + sanitize_report_text(err))
      }
      None => ()
    }
    match c.body {
      Some(body) => {
        buf.write_char('\n')
        buf.write_string("       body")
        if c.body_truncated {
          buf.write_string(" (truncated)")
        }
        let clean = sanitize_report_body(body)
        if clean == "" {
          buf.write_string(": (empty)")
        } else {
          buf.write_char(':')
          for line in clean.split("\n") {
            buf.write_char('\n')
            buf.write_string("       " + line.to_owned())
          }
        }
      }
      None =>
        if c.body_truncated {
          buf.write_char('\n')
          buf.write_string("       body (truncated at max_body_bytes)")
        }
    }
  }
  if !self.warnings.is_empty() {
    buf.write_string("\n\nwarnings:")
    for w in self.warnings {
      buf.write_string(
        "\n  " + sanitize_report_text(w.0) + ": " + sanitize_report_text(w.1),
      )
    }
  }
  buf.write_char('\n')
  buf.to_string()
}

///|
/// JSON 形态的报告。
pub fn RunReport::to_json(self : RunReport) -> Json {
  let cases : Array[Json] = []
  for c in self.cases {
    let verdicts : Array[Json] = []
    for assertion in c.asserts.results {
      let v : Map[String, Json] = Map([])
      v.set("assert", Json::string(assertion.source))
      match assertion.verdict {
        Pass => v.set("status", Json::string("pass"))
        Fail(msg) => {
          v.set("status", Json::string("fail"))
          v.set("message", Json::string(msg))
        }
      }
      verdicts.push(Json::object(v))
    }
    let m : Map[String, Json] = Map([])
    m.set("name", Json::string(c.name))
    m.set("method", Json::string(c.http_method))
    m.set("url", Json::string(c.url))
    match c.outcome {
      Passed => m.set("outcome", Json::string("passed"))
      AssertFailed(_) => m.set("outcome", Json::string("failed"))
      Errored(_) => m.set("outcome", Json::string("errored"))
    }
    match c.status {
      Some(s) => m.set("status", Json::number(s.to_double()))
      None => m.set("status", Json::null())
    }
    m.set("elapsed_ms", Json::number(c.elapsed_ms.to_double()))
    match c.error {
      Some(err) => m.set("error", Json::string(err))
      None => ()
    }
    match c.body {
      Some(body) => m.set("body", Json::string(body))
      None => ()
    }
    m.set("body_truncated", Json::boolean(c.body_truncated))
    m.set("asserts", Json::array(verdicts))
    cases.push(Json::object(m))
  }
  let summary : Map[String, Json] = Map([])
  summary.set("total", Json::number(self.cases.length().to_double()))
  summary.set("passed", Json::number(self.passed_count().to_double()))
  summary.set("failed", Json::number(self.failed_count().to_double()))
  summary.set("errored", Json::number(self.errored_count().to_double()))
  let warnings : Array[Json] = []
  for entry in self.warnings {
    let (path, message) = entry
    warnings.push({
      "name": Json::string(path),
      "message": Json::string(message),
    })
  }
  let root : Map[String, Json] = Map([])
  root.set("collection", Json::string(self.collection_name))
  root.set("summary", Json::object(summary))
  root.set("cases", Json::array(cases))
  root.set("warnings", Json::array(warnings))
  Json::object(root)
}
