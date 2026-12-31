# 断言与测试脚本

> 状态：已实现。本页是 `mpost run`、Postman test 脚本与工作区请求 `assertions` 的唯一断言语法参考。
> 关联：[architecture.md](architecture.md)（Runner 实现）、[import.md](import.md)（Postman 导入）、[workspace.md](workspace.md)（工作区请求文件）。

## 1. 断言来源与执行口径

- Postman Collection 的 `event[listen=test].script.exec`（字符串数组或整段字符串）；
  `prerequest` 脚本不执行。
- 工作区请求文件 `.mpost/requests/<id>.json` 的 `assertions` 字符串数组，内容使用同一套语法。
- `mpost run` 对每个请求依次执行其中可识别的断言；请求本身失败（连接、超时、变量未定义等）记为 `errored`。
- 不内嵌 JS 运行时：只解析声明式断言与下列常见 `pm.*` 写法，不执行任意 JavaScript。
- 没有任何断言的请求算通过；脚本里只有被忽略的变量设置 / `console.*` 行时也没有断言，算通过。
- **认不出的断言语句不再静默跳过**：会产生 `unsupported script line: ...` warning，并作为一条失败断言参与判定，该请求记为 `failed`、进程退出码为 `1`。
- 断言里的值都是字面量，不做 `{{变量}}` 插值；响应体按 UTF-8 宽松解码为文本后再参与断言。

## 2. 声明式语法

### 2.1 支持的目标与运算符

| 目标 | 支持写法 | 说明 |
|---|---|---|
| `status` | `status == 200`、`status > 0` | 按数值比较状态码；只支持 `==` 和 `>` |
| `response_time` | `response_time < 500` | 耗时（毫秒）；只支持 `<` |
| `header` | `header Name exists`、`header Name == value`、`header Name contains text`、`header Name < 10`、`header Name > 0` | 头名大小写不敏感；同名多值用 `, ` 连接 |
| `json_path` | `json_path $.a.b exists`、`json_path $.user.id == 42`、`json_path $.tags contains vip`、`json_path $.count < 10`、`json_path $.raw_size > 0` | 响应体必须是合法 JSON；路径见 2.2 |
| `body` | `body exists`、`body == value`、`body contains text`、`body > 0` | 按响应体文本判断；`exists` 表示非空；暂不支持 `body < ...` |

运算符全集：`==`、`contains`、`exists`、`<`、`>`；没有 `!=`、`>=`、`<=`、正则或布尔表达式组合。

### 2.2 值与路径语义

- `==`：右值能按 JSON 解析就按 JSON 值比较（`42`、`true`、`"abc"`、`null` 等），否则按字符串比较。字符串比较时字符串值取原文、数字不补 `.0`、布尔为 `true`/`false`。
- `contains`：`header` / `body` 做字符串子串判断；`json_path` 对数组先判断是否有元素等于该值，再退化为序列化文本的子串判断。
- `exists`：`header` 判断头是否存在；`json_path` 判断路径能否取到；`body` 判断响应体是否非空。
- `<` / `>`：两边都按数值解析后比较，非数值按失败处理。
- `header` 同名多值按出现顺序用 `, ` 拼接后再比较。
- `json_path` 路径子集：`$.a.b`、`$.a[0]`、`$['a b']`、`$["a b"]`；不支持 `[*]` 通配、过滤表达式和递归下降。响应体不是 JSON 或路径不存在时断言失败；若响应体因 `max_body_bytes` 被截断，失败文案追加 `(truncated at max_body_bytes)` 以便区分「本来不是 JSON」与「被截断」。

## 3. Postman `pm.*` 写法

以下写法会被翻译成等价断言（`.to.eql` / `.to.equal` / `.to.be.eql` / `.to.be.equal` 表示相等，
`.to.include` / `.to.contain` 表示包含）：

| `pm.*` 写法 | 等价断言 |
|---|---|
| `pm.response.to.have.status(200)` | `status == 200` |
| `pm.expect(pm.response.code).to.equal(200)` | `status == 200` |
| `pm.expect(pm.response.responseTime).to.be.below(500)` | `response_time < 500` |
| `pm.response.to.have.header("X-Trace-Id")` | `header X-Trace-Id exists` |
| `pm.expect(pm.response.headers.get("X-Trace-Id")).to.exist` | `header X-Trace-Id exists` |
| `pm.expect(pm.response.headers.get("X-Trace-Id")).to.eql("abc")` | `header X-Trace-Id == abc`（也支持 `.to.include` / `.to.contain`） |
| `pm.expect(pm.response.json().user.id).to.eql(42)` | `json_path $.user.id == 42`（也支持 `.to.include` / `.to.contain`） |
| `pm.expect(pm.response.text()).to.eql("abc")` | `body == abc`（也支持 `.to.include` / `.to.contain`） |
| `pm.response.to.have.body("abc")` | `body == abc` |

- `pm.test("name", function () { ... });` 支持单行和跨行写法，也支持带花括号函数体的箭头函数形式；按花括号配对提取函数体，`name` 只作为说明不参与判定。
- 普通语句按换行或分号切分；`//` 与 `#` 注释行会被忽略。
- `.to.not.*` 目前不支持，会作为无法识别的脚本行判失败。
- 以 `pm.collectionVariables.*`、`pm.environment.*`、`pm.variables.*`、`pm.globals.*`、`console.*` 开头的行静默跳过（不执行变量读写或打印）。
- 断言 Postman 变量本身（例如 `pm.expect(pm.variables.get("x")).to.eql("y")`）目前不支持，会作为无法识别的脚本行判失败。

## 4. 示例

Postman Collection 中：

```json
{
  "listen": "test",
  "script": {
    "exec": [
      "status == 200",
      "header Content-Type contains application/json",
      "json_path $.user_id == 43",
      "json_path $.username == \"superadmin\"",
      "body contains \"permission_codes\"",
      "pm.test(\"login ok\", function () {",
      "  pm.response.to.have.status(200);",
      "  pm.expect(pm.response.json().username).to.eql(\"superadmin\");",
      "});"
    ]
  }
}
```

工作区请求文件中：

```json
{
  "assertions": [
    "status == 200",
    "json_path $.token exists",
    "body contains \"ok\""
  ]
}
```

## 5. 能力边界

- 不执行任意 JavaScript：不支持变量提取（`pm.collectionVariables.set`、`pm.environment.set` 等）、局部变量、函数、循环、`pm.sendRequest`、`prerequest` 脚本。
- 不支持断言运行期变量或 `{{变量}}` 插值后的期望值；只能断言本次响应的状态码、响应头、响应体文本、JSON 字段与耗时。
- 不支持 `pm.response.to.have.status("OK")` 这类状态短语、双参数 `pm.response.to.have.header("X", "v")`、`.to.match(...)` 正则、`.to.be.oneOf(...)`、`.to.not.*`，以及 JSON 路径通配 / 过滤。
- 复杂 `pm.*` 或任意 JS 行无法识别时按失败处理并给出 `unsupported script line`，不会静默 PASS。

## 6. 报告与退出码

- 断言逐条进入报告：文本报告的失败原因缩进显示；`--json` 的 `cases[].asserts` 含 `assert` / `status`（`pass` / `fail`）及失败 `message`。
- 无法识别的脚本行同时进入顶层 `warnings`（`{ "name", "message" }`）。
- 退出码：全部通过 / 没有断言为 `0`；断言失败或请求出错为 `1`；参数、读取、解析或工作区定位错误为 `2`。
- 需要在报告中查看响应体时使用 `mpost run --show-body`；报告与响应体输出规则见 [architecture.md](architecture.md) 的 Runner 与断言一节。
