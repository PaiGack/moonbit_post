///|
fn cookie_doc() -> Json {
  {
    "openapi": "3.0.0",
    "info": { "title": "cookie demo", "version": "1" },
    "servers": [{ "url": "https://api.example.com" }],
    "components": {
      "securitySchemes": {
        "cookieKey": { "type": "apiKey", "in": "cookie", "name": "sid" },
        "headerKey": { "type": "apiKey", "in": "header", "name": "X-Key" },
      },
    },
    "paths": {
      "/required": {
        "get": {
          "operationId": "requiredCookie",
          "parameters": [
            {
              "name": "session",
              "in": "cookie",
              "required": true,
              "example": "abc",
              "schema": { "type": "string" },
            },
            {
              "name": "theme",
              "in": "cookie",
              "required": false,
              "schema": { "type": "string", "default": "dark" },
            },
          ],
          "responses": { "200": { "description": "ok" } },
        },
      },
      "/optional": {
        "get": {
          "operationId": "optionalCookie",
          "parameters": [
            {
              "name": "prefs",
              "in": "cookie",
              "required": false,
              "example": "compact",
              "schema": { "type": "string" },
            },
          ],
          "responses": { "200": { "description": "ok" } },
        },
      },
      "/secured": {
        "get": {
          "operationId": "securedCookie",
          "security": [{ "cookieKey": [] }],
          "parameters": [
            {
              "name": "lang",
              "in": "cookie",
              "required": true,
              "example": "zh",
              "schema": { "type": "string" },
            },
          ],
          "responses": { "200": { "description": "ok" } },
        },
      },
      "/header": {
        "get": {
          "operationId": "headerKeyOp",
          "security": [{ "headerKey": [] }],
          "responses": { "200": { "description": "ok" } },
        },
      },
    },
  }
}

///|
fn find_cookie_header(req : @collection.Request) -> @collection.Header? {
  for header in req.headers {
    if header.key.to_lower() == "cookie" {
      return Some(header)
    }
  }
  None
}

///|
fn find_request(
  c : @collection.Collection,
  name : String,
) -> @collection.Request raise {
  for item in c.request_items() {
    if item.name == name {
      return item.request.unwrap()
    }
  }
  raise Failure("missing request " + name)
}

///|
test "openapi: in: cookie 参数合并与必填启用/可选 disabled" {
  let c = @openapi.import_json(cookie_doc())
  let req = find_request(c, "requiredCookie")
  let cookie = find_cookie_header(req).unwrap()
  assert_eq(cookie.value, "session=abc; theme=dark")
  assert_false(cookie.disabled)
  // Cookie 参数不产生任何同名普通请求头
  assert_false(
    req.headers.any(fn(h) { h.key == "session" || h.key == "theme" }),
  )
  let optional = find_request(c, "optionalCookie")
  let opt_cookie = find_cookie_header(optional).unwrap()
  assert_eq(opt_cookie.value, "prefs=compact")
  assert_true(opt_cookie.disabled)
}

///|
test "openapi: apiKey in: cookie 映射为 Cookie 头而非普通 header" {
  let c = @openapi.import_json(cookie_doc())
  let req = find_request(c, "securedCookie")
  let cookie = find_cookie_header(req).unwrap()
  assert_eq(cookie.value, "lang=zh; sid={{apiKey}}")
  assert_false(cookie.disabled)
  assert_true(req.auth is None)
  assert_false(req.headers.any(fn(h) { h.key == "sid" }))
  // 仍正常的 header apiKey 不受影响
  let header_req = find_request(c, "headerKeyOp")
  let auth = header_req.auth.unwrap()
  assert_eq(auth.type_, "apikey")
  assert_eq(auth.params.get("in"), Some("header"))
  assert_eq(auth.params.get("key"), Some("X-Key"))
}
