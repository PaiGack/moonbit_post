# GraphQL 请求体（`body.mode = "graphql"`）

Postman Collection v2.1 的形态：

```json
"body": {
  "mode": "graphql",
  "graphql": { "query": "query { viewer { login } }", "variables": "{\"id\":1}" }
}
```

发出去是标准 HTTP：`POST` + `Content-Type: application/json`，body 为
`{"query":"...","variables":{...}}`；method 仍由用户自己选（不强制 POST）。

## 各层分工

| 层 | 做什么 |
| --- | --- |
| `collection/types.mbt` | `Body` 增 `graphql_query` / `graphql_variables`（可空，与 `raw` / `file_src` 同风格） |
| `collection/parse.mbt` | `mode == "graphql"` 时读 `graphql.query` / `graphql.variables`（variables 既可能是 JSON 文本，也可能是内联对象，都收敛成文本）；`graphql` 不再重复进 `extra` |
| `collection/emit.mbt` | 对称写回 `graphql: { query, variables }`，两样都空则不写键，parse→emit→parse 往返一致 |
| `collection/graphql.mbt` | 外壳拼装 `graphql_body_json` + variables 校验 `graphql_variables_error`，TUI / `http_client` / curl 导出共用一份 |
| `http_client/request.mbt` | `body_bytes` 的 `"graphql"` 分支走同一个外壳函数，`Content-Type: application/json`；variables 不是合法 JSON 对象/数组时抛 `InvalidGraphQLVariables` |
| `tui/` | `BodyMode::GraphQL`、`BodyConfig.graphql_query / graphql_variables`、编辑器两块多行框（`EditField::GraphQLQuery` / `GraphQLVariables`）、浏览态展示与非法 JSON 提示 |

## 插值

`query` 与 `variables` 里的 `{{var}}` 走与其它字段同一条插值路径（环境 > collection 变量），
未定义变量照样原样保留并在 `undefined_vars` 里报出来。

编辑态校验用**模板**口径：先把 `{{var}}` 替成 `0` 再判 JSON，免得用户刚打出
`{"id": {{userId}}}` 就被报「不合法」。真正的拦截在发送前（`AppState::request_send`）
与 `http_client` 组装时。

## 不做

- 不校验 GraphQL 语法、不验 operationName、不做 introspection
- 不做 subscription / WebSocket 传输
