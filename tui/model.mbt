// Derived from PaiGack/moonbit_dive tui/model.mbt
// https://github.com/PaiGack/dive/blob/main/tui/model.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源由 image_analysis 换成 collection（请求/响应详情）

///|
/// 「collection → 详情数据源」：把选中的 item 变成右侧面板要的 `DetailSource`，
/// 并把一条请求翻译成发送器要的 `SendRequest`。
///
/// 这一层不碰 IO：`tui` 包里没有 HTTP 实现，发送由 `cmd/mpost` 以回调注入
/// （`Sender`）。于是「按 Enter 之后状态变成 Sending」这件事本身可单测，
/// 不用真发请求。

///|
/// 一条插值后的请求描述（发送器要的全部输入）。
#derive(Eq, Debug)
pub(all) struct SendRequest {
  http_method : String
  url : String
  headers : Array[(String, String)]
  body : String?
}

///|
/// 响应时间线条目类型：`*` 信息、`>` 请求、`<` 响应。
#derive(Eq, Debug)
pub(all) enum TimelineKind {
  Info
  Request
  Response
}

///|
/// 响应时间线单条记录。
#derive(Eq, Debug)
pub(all) struct TimelineEntry {
  kind : TimelineKind
  text : String
}

///|
/// 一次请求的响应结果。
///
/// P3 换成「原始字节 + 总大小」：响应可能是二进制（要十六进制 dump）、
/// 也可能大到要截断（只解析前 64KB），字符串视图交给 `text()` 现算。
#derive(Eq, Debug)
pub(all) struct SendOutcome {
  status : Int32
  reason : String
  headers : Array[(String, String)]
  /// 响应体原始字节（可能已被客户端按上限截断）
  body : Bytes
  /// 响应体总字节数（`Content-Length` 或实际读到的字节数）；未知时 `None`
  body_total : Int32?
  /// 读取时被截断过（超过上限）
  truncated : Bool
  elapsed_ms : Int32
  /// 请求/响应过程时间线
  timeline : Array[TimelineEntry]
}

///|
/// 响应体的字符串视图（坏字节替换成 U+FFFD）。
pub fn SendOutcome::text(self : SendOutcome) -> String {
  @utf8.decode_lossy(self.body)
}

///|
/// 响应体总大小：知道总数用总数，否则用手上的字节数。
pub fn SendOutcome::size(self : SendOutcome) -> Int32 {
  match self.body_total {
    Some(total) => max(total, self.body.length())
    None => self.body.length()
  }
}

///|
/// 取一个响应头的值（大小写不敏感，同名多值取最后一个之前合并的语义）。
pub fn outcome_header(self : SendOutcome, name : String) -> String? {
  let wanted = name.to_lower()
  for (key, value) in self.headers {
    if key.to_lower() == wanted {
      return Some(value)
    }
  }
  None
}

///|
/// 响应状态：P2 只做「发出去 → 显示响应」。
#derive(Eq, Debug)
pub(all) enum ResponseState {
  Idle
  Sending
  Received(SendOutcome)
  Failed(String)
}

///|
/// 发送器：由 `cmd/mpost` 注入（读到 `<collection.json>` 的程序知道怎么发请求）。
pub type Sender = async (SendRequest) -> SendOutcome

///|
/// 选中项的详情数据源。`request` 为 `None` 表示选中的是文件夹（或空列表），
/// 这时展示 `message`。
#derive(Debug)
pub(all) struct DetailSource {
  /// 选中行的名字（文件夹名 / 请求名）
  name : String
  /// 选中行的层级路径
  path : String
  /// 工作区原生请求 id（非空 = 这条请求能真落盘，`i` 编辑后写回工作区）
  id : String?
  /// 插值后的请求；文件夹为 `None`
  request : PreparedRequest?
  /// 插值里没定义到的变量名（渲染标红用）
  undefined_vars : Array[String]
  /// 没有请求可看时给的一句话
  message : String?
}

///|
/// 插值后的请求详情（展示用）。
#derive(Eq, Debug)
pub(all) struct PreparedRequest {
  http_method : String
  url : String
  headers : Array[(String, String)]
  body : String?
  description : String?
}

///|
/// 从选中的行 + collection 建详情数据源。空选择（collection 一条请求都没有）
/// 返回 `None`，渲染层据此画「(no selection)」。
pub fn detail_source_of(
  collection : @collection.Collection,
  row : Row?,
  vars : @collection.VarScope,
) -> DetailSource? {
  match row {
    None => None
    Some(row) => {
      let item = find_item(collection.items, row.path)
      match item {
        None => None
        Some(item) =>
          match item.request {
            None =>
              Some({
                name: item.name,
                path: row.path,
                id: item.id,
                request: None,
                undefined_vars: [],
                message: Some("(folder: pick a request under it)"),
              })
            Some(request) => {
              let (prepared, undefined_vars) = prepare_request(request, vars)
              Some({
                name: item.name,
                path: row.path,
                id: item.id,
                request: Some(prepared),
                undefined_vars,
                message: None,
              })
            }
          }
      }
    }
  }
}

///|
/// 按层级路径取**未插值**的请求（编辑器用）：存回磁盘时得留着 `{{var}}` 原文，
/// 不能把插值后的结果写进去。找不到 / 选中的是文件夹给 `None`。
pub fn raw_request_of(
  collection : @collection.Collection,
  path : String,
) -> PreparedRequest? {
  let item = match find_item(collection.items, path) {
    None => return None
    Some(item) => item
  }
  match item.request {
    None => None
    Some(request) => {
      let headers : Array[(String, String)] = []
      for header in request.headers {
        if header.disabled {
          continue
        }
        headers.push((header.key, header.value))
      }
      let body = match request.body {
        Some(body) =>
          match body.raw {
            Some(raw) => Some(raw)
            None => None
          }
        None => None
      }
      Some({
        http_method: request.http_method,
        url: request.url.to_string(),
        headers,
        body,
        description: request.description,
      })
    }
  }
}

///|
/// 按层级路径找回 `Item`（路径口径与 `list_view` 的 `join_path` 一致：
/// `父/子/...`，同层重名带 `#2` 后缀）。
fn find_item(
  items : Array[@collection.Item],
  path : String,
) -> @collection.Item? {
  let segments : Array[String] = path
    .split("/")
    .map(fn(s) { s.to_owned() })
    .collect()
  find_segment(items, segments, 0)
}

///|
fn find_segment(
  items : Array[@collection.Item],
  segments : Array[String],
  index : Int32,
) -> @collection.Item? {
  if index >= segments.length() {
    return None
  }
  let wanted = strip_suffix_index(segments[index])
  for item in items {
    if item.name == wanted {
      if index + 1 >= segments.length() {
        return Some(item)
      }
      return find_segment(item.items, segments, index + 1)
    }
  }
  None
}

///|
/// 去掉 `#2` 这类重名后缀。
fn strip_suffix_index(segment : String) -> String {
  // 后缀形如 `#<数字>`，只认末尾那一段
  let mut index = segment.length() - 1
  while index > 0 {
    if segment.code_unit_at(index) == '#' {
      return segment[:index].to_owned()
    }
    index = index - 1
  }
  segment
}

///|
/// 把一条 collection 请求插值成可发送的形态：url 用 `raw`、header 跳过 disabled、
/// body 按 `mode` 取。未定义的变量原样保留，同时把名字报出来。
fn prepare_request(
  request : @collection.Request,
  vars : @collection.VarScope,
) -> (PreparedRequest, Array[String]) {
  let undefined : Array[String] = []
  let url = interpolate_into(request.url.to_string(), vars, undefined)
  let headers : Array[(String, String)] = []
  for header in request.headers {
    if header.disabled {
      continue
    }
    headers.push((header.key, interpolate_into(header.value, vars, undefined)))
  }
  let body = match request.body {
    Some(body) =>
      match body.mode {
        "raw" =>
          match body.raw {
            Some(raw) => Some(interpolate_into(raw, vars, undefined))
            None => None
          }
        "urlencoded" => {
          let pairs : Array[String] = []
          for param in body.urlencoded {
            if param.disabled {
              continue
            }
            pairs.push(
              "\{param.key}=\{interpolate_into(param.value, vars, undefined)}",
            )
          }
          if pairs.is_empty() {
            None
          } else {
            Some(pairs.join("&"))
          }
        }
        "formdata" => {
          let pairs : Array[String] = []
          for param in body.formdata {
            if param.disabled {
              continue
            }
            pairs.push(
              "\{param.key}=\{interpolate_into(param.value, vars, undefined)}",
            )
          }
          if pairs.is_empty() {
            None
          } else {
            Some(pairs.join("&"))
          }
        }
        _ => None
      }
    None => None
  }
  (
    {
      http_method: request.http_method,
      url,
      headers,
      body,
      description: request.description,
    },
    undefined,
  )
}

///|
/// 插值一段文本，把没定义到的变量名并进 `undefined`（去重）。
fn interpolate_into(
  text : String,
  vars : @collection.VarScope,
  undefined : Array[String],
) -> String {
  let resolution = try @collection.interpolate(text[:], vars) catch {
    _ => return text
  } noraise {
    resolution => resolution
  }
  for name in resolution.undefined {
    if !undefined.contains(name) {
      undefined.push(name)
    }
  }
  resolution.text
}

///|
/// 详情数据源 → 发送器要的请求。没有请求（文件夹）时给 `None`。
pub fn PreparedRequest::to_send_request(self : PreparedRequest) -> SendRequest {
  {
    http_method: self.http_method,
    url: self.url,
    headers: self.headers,
    body: self.body,
  }
}

///|
pub extend SendRequest with Eq::{equal, not_equal}

///|
pub extend SendRequest with @debug.Debug::{to_repr}

///|
pub extend SendOutcome with Eq::{equal, not_equal}

///|
pub extend SendOutcome with @debug.Debug::{to_repr}

///|
pub extend ResponseState with Eq::{equal, not_equal}

///|
pub extend ResponseState with @debug.Debug::{to_repr}

///|
pub extend DetailSource with @debug.Debug::{to_repr}

///|
pub extend PreparedRequest with Eq::{equal, not_equal}

///|
pub extend PreparedRequest with @debug.Debug::{to_repr}
