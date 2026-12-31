///|
/// Cookie 管理器浮层的绘制（`b`）：浏览列表、编辑表单与删除/清空确认。

///|
fn cookie_masked_value(cookie : @cookie.Cookie, show_values : Bool) -> String {
  if show_values || cookie.value == "" {
    cookie.value
  } else {
    "****"
  }
}

///|
fn cookie_expires_text(cookie : @cookie.Cookie) -> String {
  match cookie.expires_at {
    Some(t) => "exp=" + t.to_string()
    None => "session"
  }
}

///|
fn cookie_row_text(cookie : @cookie.Cookie, show_values : Bool) -> String {
  let mut attrs = ""
  if cookie.secure {
    attrs = attrs + " secure"
  }
  if cookie.http_only {
    attrs = attrs + " HttpOnly"
  }
  let domain_tag = if cookie.host_only { "" } else { " (+sub)" }
  "[\{cookie.domain}\{domain_tag}] \{cookie.path}  \{cookie.name}=\{cookie_masked_value(cookie, show_values)}  \{cookie_expires_text(cookie)}\{attrs}"
}

///|
fn draw_cookie_browse_body(
  screen : Screen,
  frame : Frame,
  manager : CookieManagerState,
  left : Int32,
  top : Int32,
  width : Int32,
  bottom : Int32,
) -> Unit {
  if manager.cookies.is_empty() {
    screen.write_styled(
      left,
      top,
      truncate_to_width(
        "(no cookies)  press a to add",
        width,
        ascii=frame.accessible,
      ),
      style_dim,
    )
    return
  }
  let height = max(bottom - top + 1, 1)
  let start = manager.visible_start(height)
  let mut row = top
  let mut index = start
  while row <= bottom && index < manager.cookies.length() {
    let cookie = manager.cookies[index]
    let selected = index == manager.cursor
    let prefix = if selected {
      if frame.accessible {
        "> "
      } else {
        "▸ "
      }
    } else {
      "  "
    }
    let text = prefix + cookie_row_text(cookie, manager.show_values)
    screen.write_styled(
      left,
      row,
      truncate_to_width(text, width, ascii=frame.accessible),
      if selected {
        style_selected
      } else {
        style_default
      },
    )
    row = row + 1
    index = index + 1
  }
}

///|
fn draw_cookie_edit_body(
  screen : Screen,
  frame : Frame,
  editor : CookieEditorState,
  left : Int32,
  top : Int32,
  width : Int32,
  bottom : Int32,
) -> Unit {
  let last = if editor.error is Some(_) { max(bottom - 1, top) } else { bottom }
  let mut row = top
  for i = 0; i < cookie_field_count; i = i + 1 {
    if row > last {
      break
    }
    let selected = i == editor.active
    let prefix = if selected {
      if frame.accessible {
        "> "
      } else {
        "▸ "
      }
    } else {
      "  "
    }
    let label = pad_to_width(cookie_field_name(i), 16)
    let value = if cookie_field_is_bool(i) {
      "[" + editor.fields[i].text() + "]"
    } else {
      editor.fields[i].text()
    }
    let text = prefix + label + value
    if selected {
      write_spans(screen, left, row, width, [
        Span::new(
          truncate_to_width(text, width, ascii=frame.accessible),
          style_selected,
        ),
      ])
    } else {
      screen.write_text(
        left,
        row,
        truncate_to_width(text, width, ascii=frame.accessible),
      )
    }
    row = row + 1
  }
  match editor.error {
    Some(message) =>
      screen.write_styled(
        left,
        bottom,
        truncate_to_width(message, width, ascii=frame.accessible),
        style_removed,
      )
    None => ()
  }
}

///|
fn draw_cookie_confirm_body(
  screen : Screen,
  frame : Frame,
  manager : CookieManagerState,
  left : Int32,
  top : Int32,
  width : Int32,
  bottom : Int32,
) -> Unit {
  let message = match manager.mode {
    ConfirmDelete(name, domain, path) =>
      "Delete cookie \{name} (domain \{domain}, path \{path}) ?"
    ConfirmClear => "Clear ALL cookies in this session jar ?"
    _ => ""
  }
  screen.write_styled(
    left,
    top,
    truncate_to_width(message, width, ascii=frame.accessible),
    style_title,
  )
  if top + 1 <= bottom {
    screen.write_styled(
      left,
      top + 1,
      truncate_to_width(
        "Press y to confirm, or Esc / any other key to cancel.",
        width,
        ascii=frame.accessible,
      ),
      style_dim,
    )
  }
}

///|
fn draw_cookie_manager(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  manager : CookieManagerState,
) -> Unit {
  let title = match manager.mode {
    Browse => "Cookies (\{manager.cookies.length()})"
    Edit(_) => "Cookies · Edit"
    ConfirmDelete(_, _, _) => "Cookies · Delete"
    ConfirmClear => "Cookies · Clear"
  }
  let pane = match centered_popup_pane(layout, title, 88, 18) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  match manager.mode {
    Browse =>
      draw_cookie_browse_body(screen, frame, manager, left, top, width, bottom)
    Edit(editor) =>
      draw_cookie_edit_body(screen, frame, editor, left, top, width, bottom)
    ConfirmDelete(_, _, _) | ConfirmClear =>
      draw_cookie_confirm_body(screen, frame, manager, left, top, width, bottom)
  }
}
