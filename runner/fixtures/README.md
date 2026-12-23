# runner fixtures

`runner_collection.json` 是 P4 的 demo collection：

- `auth/login`：断言全过（`pm.test` 糖 + `header contains` + `json_path ==` + `response_time <`）
- `users/list users`：断言失败
- `users/get user`：`{{missingUserId}}` 未定义，请求没发出去，记 errored

配合一个本地环回服务（或任意实现了 `/auth/login`、`/users` 的服务端）跑：

```bash
moon run cmd/main -- run runner/fixtures/runner_collection.json
```
