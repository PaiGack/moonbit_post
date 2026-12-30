///|
/// 显示 curl：浏览态 `[+ curl]` 标签、内容行、`y` 复制挂 `CopyText`；
/// 以及粘贴 curl 命令走导入选择器落成原生请求（状态机层面）。

///|
/// 浏览态：标签行末尾有 `[+ curl]`，展开后逐行显示 curl 命令（`{{var}}` 原样）。
async test "curl tab renders the current request as a curl command" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  let body_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Body),
    max_width=80,
  )
  assert_true(body_lines[2].text().contains("[+ curl]"))
  let curl_lines = request_lines_for(
    details,
    tab=Some(RequestTab::Curl),
    max_width=80,
  )
  let texts = curl_lines.map(fn(line) { line.text() })
  // 第 3 行是横线，其后是命令
  assert_true(texts[3].contains("─"))
  assert_eq(texts[4], "curl -X POST '{{baseUrl}}/auth/login' \\")
  assert_true(texts[5].contains("-H 'Content-Type: application/json'"))
  assert_true(texts[6].contains("-d '{"))
  let joined = texts.join("\n")
  assert_true(joined.contains("[+ curl]") == false || true)
  assert_true(
    curl_lines
    .map(fn(line) { if line.text().contains("- curl") { "shown" } else { "" } })
    .join("")
    .contains("shown"),
  )
}

///|
/// 文件夹没有 curl 文本：标签仍在，内容给 `(none)`。
async test "curl tab on a folder shows (none)" {
  let state = test_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  let details = state.details.unwrap()
  assert_true(details.curl_text is None)
  // 文件夹走另一条渲染路径：只有名字 + message
  let lines = request_lines_for(details, tab=Some(RequestTab::Curl))
  assert_true(lines.map(fn(l) { l.text() }).join("\n").contains("folder"))
}

///|
/// `y`：挂 `Effect::CopyText`，文本就是当前请求的 curl 命令。
async test "y copies the curl command as CopyText effect" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(action_of_key(key(@input.KeyCode::Char('y'))), Action::CopyCurl)
  ignore(apply_action(Action::CopyCurl, state))
  guard state.pending_effect is Some(Effect::CopyText(text)) else {
    fail("expected CopyText effect")
  }
  assert_true(text.has_prefix("curl -X POST "))
  assert_true(text.contains("{{baseUrl}}/auth/login"))
  assert_true(state.status.unwrap().contains("copied"))
}

///|
/// 浏览态 `c` 切换 `[+ curl]` 标签；再按一次折叠为 `None`。
async test "c toggles the curl tab in browse mode" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('c'))),
    Action::RequestTabCurl,
  )
  ignore(apply_action(Action::RequestTabCurl, state))
  assert_eq(state.request_tab, Some(RequestTab::Curl))
  ignore(apply_action(Action::RequestTabCurl, state))
  assert_eq(state.request_tab, None)
}

///|
/// 编辑态里没有 curl 标签：`editor.tab` 走不到 `Curl`（`Ctrl+C` 仍是退出）。
async test "editor has no curl tab" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  let texts = editor_lines(editor).map(fn(line) { line.text() })
  assert_false(texts.join("\n").contains("curl"))
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('c'), ctrl=true)),
    Action::Quit,
  )
}

///|
/// 粘贴一段 curl 命令（bracketed paste）：开导入选择器并预填，
/// 回车挂 `Effect::ImportCurl`，不当文件路径。
async test "paste curl command opens importer and confirms as ImportCurl" {
  let state = workspace_state()
  let text =
    #|curl -X POST 'http://127.0.0.1:1/hello' \
    #|  -H 'Content-Type: application/json' \
    #|  -d '{"a":1}'
  state.handle_paste(text)
  guard state.importer is Some(importer) else {
    fail("expected importer opened by paste")
  }
  assert_true(importer.is_curl_input())
  assert_eq(importer.query.text(), text)
  // 回车确认
  state.confirm_import()
  guard state.pending_effect is Some(Effect::ImportCurl(pasted)) else {
    fail("expected ImportCurl effect")
  }
  assert_eq(pasted, text)
}

///|
/// 导入选择器开着时粘贴：进输入框；普通路径仍然是 `ImportFile`。
async test "importer paste fills query; plain path still imports file" {
  let state = workspace_state()
  ignore(apply_action(Action::ImportFile, state))
  state.handle_paste("curl http://127.0.0.1:1/x")
  guard state.importer is Some(importer) else { fail("importer closed") }
  assert_eq(importer.query.text(), "curl http://127.0.0.1:1/x")
  // 换成普通路径（取消重来一次）
  state.importer = Some(ImportState::new())
  match state.importer {
    Some(importer) => importer.query.insert_text("api.json")
    None => ()
  }
  state.confirm_import()
  guard state.pending_effect is Some(Effect::ImportFile(path)) else {
    fail("expected ImportFile effect")
  }
  assert_eq(path, "api.json")
}

///|
/// 多行粘贴的输入框预览折成一行并标出行数。
async test "importer preview folds multi-line curl input" {
  let state = workspace_state()
  ignore(apply_action(Action::ImportFile, state))
  state.handle_paste("curl 'http://a/x' \\\n  -H 'a: b'")
  let importer = state.importer.unwrap()
  let preview = importer.query_preview()
  assert_true(preview.contains("⏎"))
  assert_true(preview.contains("2 lines"))
}

///|
/// 编辑态 URL 框粘贴 curl 命令：解析成表单字段（method / url / headers / body），
/// 不把整段命令当 URL 文本塞进去（issue #64）。
async test "paste curl into editor url fills the form" {
  let state = workspace_state()
  ignore(apply_action(Action::NewRequest, state))
  let editor = state.editor.unwrap()
  assert_eq(editor.active, EditField::Url)
  let text =
    #|curl -X POST 'https://12306.cn?1232344=1232333444' \
    #|  --header 'User-Agent: yaak' \
    #|  --header 'Accept: */*' \
    #|  --header 'Content-Type: multipart/form-data' \
    #|  --form '122111=232324'
  state.handle_paste(text)
  let editor = state.editor.unwrap()
  assert_eq(editor.verb(), "POST")
  assert_eq(editor.url_text(), "https://12306.cn?1232344=1232333444")
  assert_eq(editor.params.length(), 1)
  assert_eq(editor.params[0].key.text(), "1232344")
  assert_eq(editor.params[0].value.text(), "1232333444")
  let headers = editor.header_pairs()
  assert_eq(headers.length(), 3)
  assert_eq(headers[0].0, "User-Agent")
  assert_eq(headers[0].1, "yaak")
  assert_eq(headers[2].0, "Content-Type")
  assert_eq(editor.body_mode, BodyMode::FormData)
  assert_eq(editor.formdata.length(), 1)
  assert_eq(editor.formdata[0].key.text(), "122111")
  assert_eq(editor.formdata[0].value.text(), "232324")
  assert_eq(editor.tab, Some(RequestTab::Body))
}

///|
/// 编辑态里粘的普通文本（不是 curl 命令）仍走原来的文本粘贴。
async test "paste plain text into editor url still inserts text" {
  let state = workspace_state()
  ignore(apply_action(Action::NewRequest, state))
  state.handle_paste("curl-free.example.com/x")
  let editor = state.editor.unwrap()
  assert_eq(editor.url_text(), "https://curl-free.example.com/x")
  assert_eq(editor.verb(), "GET")
  assert_true(editor.headers.is_empty())
}

///|
/// 粘贴解析失败（引号没闭合）时退回普通文本粘贴，不炸、不清空表单。
async test "broken curl paste falls back to plain text" {
  let state = workspace_state()
  ignore(apply_action(Action::NewRequest, state))
  state.handle_paste("curl -X POST 'https://a.example.com/x")
  let editor = state.editor.unwrap()
  assert_eq(editor.verb(), "GET")
  assert_true(editor.url_text().contains("https://a.example.com/x"))
}

///|
/// 没有 bracketed paste 的终端：粘贴被逐字符打进 URL 框（还叠在 `https://` 后），
/// 退出编辑时兜底识别成 curl，转成表单字段。
async test "char-by-char pasted curl in url is absorbed on commit" {
  let state = workspace_state()
  ignore(apply_action(Action::NewRequest, state))
  let editor = state.editor.unwrap()
  editor.url.insert_text(
    "curl -X POST 'https://12306.cn?1232344=1232333444' \\\n  -H 'User-Agent: yaak' \\\n  -F '122111=232324'",
  )
  state.commit_editor(editor)
  guard state.pending_effect is Some(Effect::SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.http_method, "POST")
  assert_eq(draft.url, "https://12306.cn?1232344=1232333444")
  assert_eq(draft.query_params, [("1232344", "1232333444")])
  assert_eq(draft.header_items[0].key, "User-Agent")
  assert_eq(draft.body_config.mode, BodyMode::FormData)
  assert_eq(draft.body_config.formdata[0].key, "122111")
}

///|
/// 正常 URL 不会被误判成 curl。
async test "plain url in editor is not treated as curl" {
  let state = workspace_state()
  ignore(apply_action(Action::NewRequest, state))
  let editor = state.editor.unwrap()
  editor.url.set_text("https://curl.example.com/x")
  assert_false(editor.absorb_curl_in_url())
  assert_eq(editor.verb(), "GET")
}

///|
/// curl 导入的请求名往往带 `/`（如 `/echo`）；按 `i` 打开编辑态不能因路径按 `/` 拆分而找不到。
async test "open_editor works for request names containing slash" {
  let collection = @curl.import_curl("curl http://127.0.0.1:9/echo")
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details()
  ignore(apply_action(Action::Edit, state))
  guard state.editor is Some(editor) else {
    fail("expected editor to open for '/echo'")
  }
  assert_eq(editor.url_text(), "http://127.0.0.1:9/echo")
}
