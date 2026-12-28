///|
/// 测试共用的 fixture collection：与 `collection/fixtures/postman_collection.json`
/// 同形（auth/login + users 两级 + nested 三级 + health），内联成字符串让 tui 包
/// 的单测不依赖文件路径。
fn test_collection() -> @collection.Collection {
  let json = @json.parse(test_collection_json()) catch {
    _ => abort("bad fixture json")
  }
  @collection.parse_collection(json) catch {
    _ => abort("bad fixture collection")
  }
}

///|
fn test_collection_json() -> String {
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
fn test_state() -> AppState {
  AppState::new(test_collection(), start=StartConfig::new())
}

///|
/// 一个 200 的响应（内容固定，测试断言用）。
fn test_outcome() -> SendOutcome {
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

///|
/// 一个「工作区」collection：两条带 id 的原生请求（`req-1` / `req-2`），
/// 树上的行挂着 id，`i` / `d` 才认得出是工作区请求。
fn workspace_collection() -> @collection.Collection {
  workspace_collection_after(
    [
      ("req-1", "one", "http://127.0.0.1:1/one"),
      ("req-2", "two", "http://127.0.0.1:1/two"),
    ],
    [("baseUrl", "http://127.0.0.1:8080"), ("token", "t0ken")],
  )
}

///|
/// 造一份工作区 collection：`requests` 是 `(id, name, url)`，`vars` 是变量。
fn workspace_collection_after(
  requests : Array[(String, String, String)],
  vars : Array[(String, String)],
) -> @collection.Collection {
  let items : Array[@collection.Item] = []
  for (id, name, url) in requests {
    let request = @collection.Request::new("GET", @collection.Url::make(url))
    items.push(@collection.Item::new(name, Some(request)).with_id(id))
  }
  let variables : Array[@collection.Variable] = []
  for (key, value) in vars {
    variables.push(@collection.Variable::new(key, value))
  }
  @collection.Collection::new(
    "ws demo",
    items,
    variables,
    Json::object(Map([])),
  )
}

///|
/// 假后端：不真写盘，只回一句成功（用例自己检查挂出来的 `Effect`）。
async fn noop_backend(_effect : Effect) -> EffectOutcome {
  @async.sleep(0)
  EffectOutcome::done()
}

///|
/// 挂了后端的 AppState（工作区原生请求 + 变量）。
fn workspace_state() -> AppState {
  AppState::new(
    workspace_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
}
