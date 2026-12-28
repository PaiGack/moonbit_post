///|
/// 测试共用的 fixture collection：与 `collection/fixtures/postman_collection.json`
/// 同形（auth/login + users 两级 + nested 三级 + health），内联成字符串让 tui 包
/// 的单测不依赖文件路径。
pub fn wb_collection() -> @collection.Collection {
  let json = @json.parse(wb_collection_json()) catch {
    _ => abort("bad fixture json")
  }
  @collection.parse_collection(json) catch {
    _ => abort("bad fixture collection")
  }
}

///|
pub fn wb_collection_json() -> String {
  let text =
    #|{
    #|  "variable": [
    #|    { "key": "baseUrl", "value": "http://127.0.0.1:8080" },
    #|    { "key": "token", "value": "t0ken" },
    #|    { "key": "page", "value": "1" },
    #|    { "key": "userId", "value": "42" }
    #|  ],
    #|  "info": {
    #|    "name": "moonbit_post demo",
    #|    "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
    #|  },
    #|  "item": [
    #|    {
    #|      "name": "auth",
    #|      "item": [
    #|        {
    #|          "name": "login",
    #|          "request": {
    #|            "method": "POST",
    #|            "header": [
    #|              { "key": "Content-Type", "value": "application/json" },
    #|              { "key": "X-Legacy", "value": "1", "disabled": true }
    #|            ],
    #|            "body": { "mode": "raw", "raw": "{ \"user\": \"a\" }" },
    #|            "url": { "raw": "{{baseUrl}}/auth/login" }
    #|          }
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "name": "users",
    #|      "item": [
    #|        {
    #|          "name": "list users",
    #|          "request": {
    #|            "method": "GET",
    #|            "header": [
    #|              { "key": "Authorization", "value": "Bearer {{token}}" },
    #|              { "key": "X-Need", "value": "{{missing}}" }
    #|            ],
    #|            "url": { "raw": "{{baseUrl}}/users?page={{page}}" }
    #|          }
    #|        }
    #|      ]
    #|    },
    #|    {
    #|      "name": "health",
    #|      "request": {
    #|        "method": "GET",
    #|        "header": [],
    #|        "url": { "raw": "{{baseUrl}}/health" }
    #|      }
    #|    }
    #|  ]
    #|}
  text
}

///|
/// 一个建好的 AppState（用于状态机单测）。
pub fn wb_state() -> AppState {
  AppState::new(wb_collection(), start=StartConfig::new())
}

///|
/// 一个 200 的响应（内容固定，测试断言用）。
pub fn wb_outcome() -> SendOutcome {
  {
    status: 200,
    reason: "OK",
    headers: [("Content-Type", "application/json")],
    body: @utf8.encode("{\"token\":\"abc\"}"),
    body_total: None,
    truncated: false,
    elapsed_ms: 12,
    timeline: [],
  }
}
