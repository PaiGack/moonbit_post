# runner fixtures

`runner_collection.json` 是 P4 的 demo collection：

- `auth/login`：断言全过（`pm.test` 糖 + `header contains` + `json_path ==` + `response_time <`）
- `users/list users`：断言失败
- `users/get user`：`{{missingUserId}}` 未定义，请求没发出去，记 errored

配合一个本地环回服务（或任意实现了 `/auth/login`、`/users` 的服务端）跑：

```bash
# 仓库自带的最小服务端，监听 127.0.0.1:8080
python3 examples/demo_server.py

# 另一个终端
moon run cmd/mpost -- run runner/fixtures/runner_collection.json
```
