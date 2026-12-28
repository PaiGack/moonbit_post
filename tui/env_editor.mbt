///|
/// 工作区变量（env）编辑器：`v` 打开，一段 `KEY=VALUE` 多行文本，`Ctrl+S` 写回。
///
/// 与请求编辑器同款路子：`tui` 包不碰磁盘，确认后只挂 `Effect::SaveVariables`，
/// 由 `cmd/mpost` 的 `Backend` 写 `workspace.json`。
///
/// 解析口径（与 `.env` 一致，够用就好）：
///
/// - 一行 `key=value`，`#` 开头的行与空行跳过
/// - 值两边的空白与成对引号去掉，值里的 `=` 原样保留
/// - 没有 `=` 的行、空 key 的行跳过（不报错，免得一行手滑把整份存不进去）

///|
#derive(Eq, Debug)
pub(all) struct EnvEditorState {
  buf : TextBuffer
}

///|
pub fn EnvEditorState::from_variables(
  variables : Array[@collection.Variable],
) -> EnvEditorState {
  let lines : Array[String] = []
  for variable in variables {
    if variable.disabled {
      continue
    }
    lines.push("\{variable.key}=\{variable.value}")
  }
  { buf: TextBuffer::from_string(lines.join("\n")), }
}

///|
/// env 文本 → 键值对。空行 / 注释 / 没 `=` 的行跳过；同 key 只认最后一次。
pub fn parse_env_lines(text : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for line in text.split("\n") {
    let raw = trim_cr_end(line)
    let trimmed = raw.trim()
    if trimmed == "" || trimmed.has_prefix("#") {
      continue
    }
    match trimmed.find("=") {
      Some(eq) => {
        let key = trimmed[:eq].trim().to_owned()
        if key == "" {
          continue
        }
        let value = unquote(trimmed[eq + 1:].trim().to_owned())
        let mut replaced = false
        for i = 0; i < out.length(); i = i + 1 {
          if out[i].0 == key {
            out[i] = (key, value)
            replaced = true
          }
        }
        if !replaced {
          out.push((key, value))
        }
      }
      None => ()
    }
  }
  out
}

///|
fn trim_cr_end(view : StringView) -> String {
  let text = view.to_owned()
  if text.has_suffix("\r") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
/// 去掉成对引号（`"v"` / `'v'`）。
fn unquote(text : String) -> String {
  if text.length() >= 2 {
    let first = text.get_char(0)
    let last = text.get_char(text.length() - 1)
    if (first == Some('"') && last == Some('"')) ||
      (first == Some('\'') && last == Some('\'')) {
      return text[1:text.length() - 1].to_owned()
    }
  }
  text
}

///|
/// 键值对 → env 文本（写进编辑器 / 单测用）。
pub fn format_env_lines(pairs : Array[(String, String)]) -> String {
  let lines : Array[String] = []
  for (key, value) in pairs {
    lines.push("\{key}=\{value}")
  }
  lines.join("\n")
}
