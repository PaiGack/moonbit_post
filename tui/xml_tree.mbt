///|
/// XML 树形行构造（基于 `moonbit-community/XMLParser`，用于请求/响应体预览）。
///
/// 仅在文本整体符合良构 XML 时返回 `XMLDocument`，否则返回 `None` 回退到纯文本渲染。

///|
fn should_skip_xml_parse(text : String) -> Bool {
  if text.length() > 262144 {
    return true
  }
  let trimmed = text.trim()
  if trimmed.is_empty() || !trimmed.has_prefix("<") {
    return true
  }
  let lower = trimmed.to_lower()
  lower.has_prefix("<!doctype html") || lower.has_prefix("<html")
}

///|
/// 使用 `moonbit-community/XMLParser` 解析 XML 文本；HTML 或非良构 XML 返回 `None`。
fn try_xml_parse(text : String) -> (@xml.XMLDocument, String?)? {
  if should_skip_xml_parse(text) {
    return None
  }
  let doc = match @xml.xml_from_string(text) {
    Some(doc) => doc
    None => return None
  }
  let trimmed = text.trim()
  let prolog = if trimmed.has_prefix("<?xml") {
    match trimmed.find("?>") {
      Some(end_idx) => Some(trimmed[:end_idx + 2].to_owned())
      None => None
    }
  } else {
    None
  }
  Some((doc, prolog))
}

///|
fn push_xml_open_tag_spans(
  spans : Array[Span],
  tag : String,
  attrs : Map[String, String],
  self_closing : Bool,
) -> Unit {
  spans.push(Span::new("<", style_default))
  spans.push(Span::new(tag, style_key))
  for key, val in attrs {
    spans.push(Span::new(" ", style_default))
    spans.push(Span::new(key, style_bool))
    spans.push(Span::new("=", style_default))
    spans.push(Span::new("\"" + val + "\"", style_string))
  }
  spans.push(Span::new(if self_closing { " />" } else { ">" }, style_default))
}

///|
fn push_xml_close_tag_spans(spans : Array[Span], tag : String) -> Unit {
  spans.push(Span::new("</", style_default))
  spans.push(Span::new(tag, style_key))
  spans.push(Span::new(">", style_default))
}

///|
fn significant_children(
  children : Array[@xml.XMLChildren],
) -> Array[@xml.XMLChildren] {
  let out : Array[@xml.XMLChildren] = []
  for child in children {
    match child {
      @xml.XMLChildren::WhiteSpace(_) => ()
      @xml.XMLChildren::Text(t) =>
        if !t.trim().is_empty() {
          out.push(@xml.XMLChildren::Text(t.trim().to_owned()))
        }
      other => out.push(other)
    }
  }
  out
}

///|
fn is_single_inline_text(children : Array[@xml.XMLChildren]) -> String? {
  match children {
    [@xml.XMLChildren::Text(t)] =>
      if !t.contains("\n") {
        Some(t)
      } else {
        None
      }
    _ => None
  }
}

///|
let max_xml_render_depth : Int32 = 64

///|
fn emit_xml_element(
  out : Array[DetailLine],
  path : String,
  elem : @xml.XMLElement,
  depth : Int32,
  folds : Map[String, Unit],
) -> Unit {
  let indent = spaces(depth * 2)
  let spans : Array[Span] = []
  if indent != "" {
    spans.push(Span::new(indent, style_default))
  }
  if depth >= max_xml_render_depth {
    spans.push(Span::new("  ", style_default))
    push_xml_open_tag_spans(spans, elem.name, elem.attributes, false)
    spans.push(Span::new("...", style_dim))
    push_xml_close_tag_spans(spans, elem.name)
    out.push(DetailLine::new(spans, None))
    return
  }
  let children = significant_children(elem.children)
  if elem.empty_element {
    spans.push(Span::new("  ", style_default))
    push_xml_open_tag_spans(spans, elem.name, elem.attributes, true)
    out.push(DetailLine::new(spans, None))
  } else if children.is_empty() {
    spans.push(Span::new("  ", style_default))
    push_xml_open_tag_spans(spans, elem.name, elem.attributes, false)
    push_xml_close_tag_spans(spans, elem.name)
    out.push(DetailLine::new(spans, None))
  } else {
    match is_single_inline_text(children) {
      Some(text) => {
        spans.push(Span::new("  ", style_default))
        push_xml_open_tag_spans(spans, elem.name, elem.attributes, false)
        spans.push(Span::new(text, style_default))
        push_xml_close_tag_spans(spans, elem.name)
        out.push(DetailLine::new(spans, None))
      }
      None => {
        let collapsed = folds.contains(path)
        spans.push(Span::new(if collapsed { "+ " } else { "- " }, style_dim))
        push_xml_open_tag_spans(spans, elem.name, elem.attributes, false)
        if collapsed {
          spans.push(Span::new("...", style_dim))
          push_xml_close_tag_spans(spans, elem.name)
          out.push(DetailLine::new(spans, Some(path)))
        } else {
          out.push(DetailLine::new(spans, Some(path)))
          for index, child in children {
            emit_xml_child(
              out,
              path + "/" + index.to_string(),
              child,
              depth + 1,
              folds,
            )
          }
          let close_spans : Array[Span] = [
            Span::new(spaces(depth * 2 + 2), style_default),
          ]
          push_xml_close_tag_spans(close_spans, elem.name)
          out.push(DetailLine::new(close_spans, None))
        }
      }
    }
  }
}

///|
fn emit_xml_child(
  out : Array[DetailLine],
  path : String,
  child : @xml.XMLChildren,
  depth : Int32,
  folds : Map[String, Unit],
) -> Unit {
  match child {
    @xml.XMLChildren::Element(elem) =>
      emit_xml_element(out, path, elem, depth, folds)
    @xml.XMLChildren::Text(text) =>
      for line in text.split("\n") {
        let trimmed = line.to_owned().trim().to_owned()
        if trimmed != "" {
          out.push(
            DetailLine::plain(spaces(depth * 2 + 2) + trimmed, style_default),
          )
        }
      }
    @xml.XMLChildren::Comment(comment) =>
      out.push(
        DetailLine::plain(
          spaces(depth * 2 + 2) + "<!-- " + comment.trim().to_owned() + " -->",
          style_dim,
        ),
      )
    @xml.XMLChildren::CDATA(cdata) =>
      out.push(
        DetailLine::plain(
          spaces(depth * 2 + 2) + "<![CDATA[" + cdata + "]]>",
          style_string,
        ),
      )
    @xml.XMLChildren::PI(pi) =>
      out.push(
        DetailLine::plain(
          spaces(depth * 2 + 2) + "<?" + pi.trim().to_owned() + "?>",
          style_dim,
        ),
      )
    @xml.XMLChildren::Reference(ref_name) =>
      out.push(
        DetailLine::plain(
          spaces(depth * 2 + 2) + "&" + ref_name + ";",
          style_default,
        ),
      )
    @xml.XMLChildren::WhiteSpace(_) => ()
  }
}

///|
fn emit_xml_document(
  out : Array[DetailLine],
  base_path : String,
  parsed : (@xml.XMLDocument, String?),
  folds : Map[String, Unit],
) -> Unit {
  let (doc, prolog) = parsed
  match prolog {
    Some(pi) => out.push(DetailLine::plain("  " + pi, style_dim))
    None => ()
  }
  match doc.dtd {
    Some(dtd) => out.push(DetailLine::plain("  " + dtd.to_string(), style_dim))
    None => ()
  }
  emit_xml_element(out, base_path, doc.root, 0, folds)
}
