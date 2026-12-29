///|
/// `graphql` 请求体的成品外壳：`{"query":"...","variables":{...}}`。
///
/// 只有 `query` 与 `variables` 两样都空时才返回 `None`。`variables` 必须是
/// JSON 对象/数组才内联成对象；解不出（正在打字 / 用户写歪了）就原样当字符串
/// 塞进去——真正的拦截交给 `graphql_variables_error` 与 `http_client`。
pub fn graphql_body_json(query : String, variables : String) -> String? {
  let trimmed_vars = variables.trim().to_owned()
  if query.trim() == "" && trimmed_vars == "" {
    return None
  }
  let m : Map[String, Json] = Map([])
  m.set("query", Json::string(query))
  if trimmed_vars != "" {
    let parsed : Json? = try @json.parse(trimmed_vars) catch {
      _ => None
    } noraise {
      json =>
        match json {
          Object(_) | Array(_) => Some(json)
          _ => None
        }
    }
    match parsed {
      Some(json) => m.set("variables", json)
      None => m.set("variables", Json::string(trimmed_vars))
    }
  }
  Some(Json::object(m).stringify())
}

///|
/// `graphql` variables 的校验：空（= 不发 variables）或 JSON 对象/数组算通过。
/// 返回 `None` 表示通过，`Some(错误文案)` 表示要拦下。
pub fn graphql_variables_error(variables : String) -> String? {
  let trimmed = variables.trim().to_owned()
  if trimmed == "" {
    return None
  }
  let parsed : Result[Json, @json.ParseError] = try @json.parse(trimmed) catch {
    err => Err(err)
  } noraise {
    json => Ok(json)
  }
  match parsed {
    Err(_) => Some("graphql variables is not valid JSON")
    Ok(json) =>
      match json {
        Object(_) | Array(_) => None
        _ => Some("graphql variables must be a JSON object or array")
      }
  }
}

///|
/// `Body::graphql_body_json`：直接用 `body` 上的原始 query / variables
///（不插值，`{{var}}` 原样留在里面，curl 导出要用这种）。
///
/// 与 `graphql_body_json` 的区别：variables 原样当 JSON 文本贴进去（不做
/// 「解不出就当字符串」的兜底），命令里看到的还是用户自己写的那段。
pub fn Body::graphql_body_json(self : Body) -> String? {
  let query = self.graphql_query.unwrap_or("")
  let variables = self.graphql_variables.unwrap_or("").trim().to_owned()
  if query.trim() == "" && variables == "" {
    return None
  }
  let buf = StringBuilder()
  buf.write_string("{\"query\":")
  buf.write_string(Json::string(query).stringify())
  if variables != "" {
    buf.write_string(",\"variables\":")
    buf.write_string(variables)
  }
  buf.write_string("}")
  Some(buf.to_string())
}
