# curl 导入方案

对应 [todo.md](todo.md) `1.7 支持 curl 导入`，沿用 [import.md](import.md)确立的「导入来源只是入口，内部模型只有一个 `@collection.Collection`」架构，覆盖**文件导入**、**CLI 标准输入**与 **TUI 直接粘贴命令**三类场景。

---

## 一、架构与依赖边界

保持单向依赖，不改动 `collection/` 的公共模型：

```
collection/          公共模型（Collection / Item / Request / Url / Body / Auth）
   ▲
   ├── openapi/      OpenAPI / Swagger → Collection
   └── curl/         [新增] curl 命令文本 → Collection
cmd/mpost/import.mbt 入口分发（先识别 curl，再走 JSON/YAML → OpenAPI / Postman）
```

### 为什么在 `import_text` 最前端识别 curl

[cmd/mpost/import.mbt](file:///workspace/cmd/mpost/import.mbt) 的 `import_text(text)` 当前直接调用 `@openapi.parse_document(text)`。`curl ...` 命令是 shell 文本，不是合法 JSON，直接送入 YAML 解析器会被当成普通标量或报语法错误。

因此分发顺序调整为：

1. 去掉前导空白与 `#` 注释行后，若首个词为 `curl`（后跟空白或行尾）→ 走 `@curl.import_curl(text)`。
2. 否则按原路径走 `@openapi.parse_document(text)` → `OpenAPI / Swagger` 或 `Postman Collection v2.1`。
3. 都不是 → 在 `Unsupported` 错误信息中同步补充 `curl command`。

---

## 二、`curl/` 包设计

建议新增 `curl/` 包（`curl/moon.pkg` 仅依赖 `PaiGack/post/collection` 与 `moonbitlang/core`），结构如下：

```
curl/
  moon.pkg
  error.mbt         CurlError（空输入、语法错误、缺少参数值、缺少 URL 等）
  lexer.mbt         Shell 词法切分（引号、转义、续行、多条命令）
  parser.mbt        参数解析与 @collection.Collection 构建
  curl_test.mbt     黑盒单测（覆盖引号、常见 flag、Chrome Copy as cURL、错误边界）
```

### 1. Shell 词法切分（`lexer.mbt`）

真实场景（如浏览器 DevTools「Copy as cURL」）常见多行续行与多种引号，词法器需支持：

- **行续行**：`\` 紧跟 `\n` 或 `\r\n` 折叠为空白。
- **单引号 `'...'`**：原样保留内部字符，不处理任何转义。
- **双引号 `"..."`**：处理 `\"`、`\\`、`\$`、`` \` ``、`\n` 等转义。
- **ANSI-C 引号 `$'...'`**：支持 `\n`、`\r`、`\t`、`\'`、`\"`、`\\`、`\xHH`（Chrome/Firefox 复制 curl 高频出现）。
- **无引号 token**：支持反斜杠转义；行首或空白后的 `#` 作为注释忽略到行尾。
- **多条命令切分**：支持单个 `.sh` / `.curl` 文件内包含多条 `curl ...` 命令（按未引号的换行或 `;` / `&&` 分隔），每条生成一个 `@collection.Item`，汇总为一个 `@collection.Collection`。

### 2. 参数与模型映射（`parser.mbt`）

| curl 参数 | 映射目标 | 转换口径 |
|---|---|---|
| 位置参数 / `--url <url>` | `Url::make(...)` | 拆分 query 到 `Url.query`（`Param::make`）；缺少 scheme 时默认补 `http://` |
| `-X` / `--request <method>` | `Request.http_method` | 显式指定优先（转大写）；未指定时：有 `-I`/`--head` → `HEAD`，有 `-d`/`--data*`/`-F` → `POST`，否则 `GET` |
| `-H` / `--header <line>` | `Request.headers` | 按首个 `:` 拆分 `key`/`value` 并裁剪值前导空白；忽略空头 |
| `-b` / `--cookie <data>` | `Header::make("Cookie", ...)` | 合并或追加为 `Cookie` 请求头 |
| `-u` / `--user <user:pass>` | `Auth::make("basic", ...)` | 写入 `username`/`password`（`http_client` 的 `apply_auth` 已原生支持 `basic`/`bearer`/`apikey`） |
| `Authorization: Bearer <tok>` | `Auth::make("bearer", ...)` | 可选提升为 `bearer` 认证（或保留请求头，二者发送效果一致） |
| `-d` / `--data` / `--data-raw` / `--data-ascii` / `--data-binary` | `Body::make("raw", ...)` | 同一条命令内多次 `-d` 按 curl 规范用 `&` 拼接；`Content-Type` 含 `json` 时设 `raw_language="json"`；为 `application/x-www-form-urlencoded` 且未用 `-G` 时可转为 `Body::make("urlencoded", ...)` |
| `--data-urlencode <item>` | `Body::make("urlencoded", ...)` | 解析 `name=content` 写入 `urlencoded` 数组 |
| `-F` / `--form` / `--form-string` | `Body::make("formdata", ...)` | 解析 `name=value`（或 `name=@path`）写入 `formdata` 数组 |
| `-G` / `--get` | `Url.query` + `GET` | 将 `-d`/`--data*`/`--data-urlencode` 参数并入 `Url.query`，方法强制为 `GET`，不生成 body |
| 常见无害控制 flag | 忽略 | 无参 flag（`-s`/`--silent`、`-v`/`--verbose`、`-k`/`--insecure`、`-L`/`--location`、`-i`/`--include`、`--compressed`、`--http1.1`、`--http2` 等）直接跳过；带参 flag（`-o`/`--output`、`--connect-timeout`、`--max-time`、`-A`/`--user-agent`、`-e`/`--referer`、`--resolve` 等）消费其参数，其中 `-A` 可映射 `User-Agent`、`-e` 可映射 `Referer`，其余跳过避免参数被误当成 URL |

请求名称沿用 `openapi/to_collection.mbt` 风格：`<METHOD> <path>`（无路径时用 `<METHOD> <host>`）。

---

## 三、全入口接入方案

### 1. 文件导入（自动打通 + 候选列表扩展）

`import_text` 接入 `@curl.import_curl` 后，以下三条既有链路自动支持 `.curl` / `.sh` 文件：

- `mpost <file>`（[cmd/mpost/main.mbt](file:///workspace/cmd/mpost/main.mbt) 只读打开）
- `mpost run <file>`（[cmd/mpost/cli.mbt](file:///workspace/cmd/mpost/cli.mbt) 批量执行）
- TUI 按 `o` / `i` 导入文件落盘到 `.mpost/`（[cmd/mpost/backend.mbt](file:///workspace/cmd/mpost/backend.mbt) `import_into_workspace`）

同时更新 [list_import_candidates](file:///workspace/cmd/mpost/backend.mbt#L168-L190)，在 `.json` / `.yaml` / `.yml` 之外增加 `.curl` / `.sh` / `.txt` 后缀过滤，使工作区下的 curl 脚本文件能直接出现在 TUI 导入候选列表中。

### 2. CLI 标准输入（`mpost -` / `mpost run -`）

方便用户直接配合管道或剪贴板工具使用（如 `pbpaste | mpost run -`）：

- 在 `cmd/mpost/main.mbt` 与 `cmd/mpost/cli.mbt` 中约定路径参数为 `"-"` 时从标准输入读取全文，再走 `import_text`。
- 同样以只读方式运行，不写 `.mpost/` 工作区。

### 3. TUI 直接粘贴 `curl` 命令导入为原生请求

用户在日常调试中最常见的是从浏览器复制一段 `curl ...` 命令，而非先存成文件。

- **输入识别**：在 `ImportState`（[tui/app.mbt](file:///workspace/tui/app.mbt#L1045-L1072)）确认时，若输入文本（或裁剪空白后）以 `curl ` 开头（或包含换行/引号的 curl 命令），不将其当作文件路径读取，而是作为 curl 文本处理。
- **落盘方式**：因为没有磁盘源文件可供后续 `sync_imports` 对账，**不写 `imports/<hash>.json` 快照与 `workspace.json` 的 `sources[]`**，而是解析后直接逐条调用 `@workspace.save_request` 写入 `.mpost/requests/<id>.json`（与按 `a` 新建的原生请求一致），随后刷新工作区树并定位到新导入的请求。
- **多行粘贴**：检查 `tui/keys.mbt` 对终端粘贴（或连续 `\n` / `\` 字符）的处理，确保多行 `curl` 粘贴进输入框时不会被回车误触提前提交，或提供清晰的「导入文件 / 粘贴 curl」提示文案。

---

## 四、实施顺序与验证计划

1. **阶段一：核心 `curl/` 包 + `import_text` 分发**
   - 实现 `curl/error.mbt`、`curl/lexer.mbt`、`curl/parser.mbt` 与 `curl/curl_test.mbt`。
   - 接入 `cmd/mpost/import.mbt` 与 `list_import_candidates`。
2. **阶段二：CLI stdin 与 TUI 粘贴支持**
   - `cmd/mpost/main.mbt` / `cli.mbt` 支持 `"-"` 从 stdin 读取。
   - `tui/app.mbt` / `cmd/mpost/backend.mbt` 支持粘贴 `curl` 命令直接落盘为原生请求，并补充 `tui/` 单测。
3. **验证**
   - `moon check --deny-warn`
   - `moon test --target all`
   - `moon info && moon fmt` 检查 `.mbti` 变更是否符合预期
   - 端到端验证：`mpost run` 执行 `.curl` fixture 文件

---

## 五、落地结果（issue #64）

已按上面一～三节实现，另外补了「显示对应的 curl 命令」（todo.md 1.8）：

### 新增包 `curl/`

- `curl/error.mbt`：`CurlError`（`Empty` / `Syntax` / `MissingArgument` / `MissingUrl`）+ `error_text`
- `curl/lexer.mbt`：shell 词法（单引号 / 双引号 / `$'...'` ANSI-C 引号 / `\` 续行 / `#` 注释 /
  未引号 `;` `&&` `|` 与换行切命令）+ `split_commands` + `looks_like_curl`
- `curl/parser.mbt`：flag → `@collection.Request`，`import_curl(text) -> Collection`
  - `-X` / `--url` / `-H` / `-b`（多条与 `-H 'Cookie: …'` 合并成一条）/ `-A` / `-e` / `-u` /
    `-d` `--data*` `--json` / `--data-urlencode` / `-F` `--form` `--form-string` / `-G` / `-I`
  - 无害 flag（`-s -v -k -L --compressed -i …`）忽略；带参 flag（`-o --max-time --resolve …`）吃参数
  - URL 缺 scheme 补 `http://`（`{{var}}` 开头的不补）；query 拆进 `url.query`，`raw` 不带 query
    （与 openapi 导入同一口径，`Url::to_string()` 拼回完整地址）
  - 请求名 `<METHOD> /path`（无路径用 host）
- `curl/emit.mbt`：`curl_of(request) -> String`
  - `GET` 不写 `-X`；内置头（Host / Accept / Accept-Encoding / Content-Length / Connection / User-Agent）不输出
  - auth：`basic` → `-u`；`bearer` → `-H 'Authorization: Bearer …'`；`apikey` header → `-H`，query → 并进 URL
  - body：`raw` → `-d`（json 补 `-H 'Content-Type: application/json'`）、`urlencoded` → `--data-urlencode`、
    `formdata` → `-F 'k=v'` / `-F 'k=@path'`、`file` → `--data-binary '@path'`、
    `graphql` → `-d '{"query":…,"variables":…}'` + `-H 'Content-Type: application/json'`
  - 全部单引号包裹，内部 `'` → `'\''`；**用未插值的 `Request` 生成，`{{var}}` 原样保留**
- `curl/curl_test.mbt`：26 条单测（引号 / 续行 / Chrome Copy as cURL / `-G` / `-F` / `-b` /
  `{{var}}` 保留 / `curl_of → import_curl` 往返）

### 入口

- `cmd/mpost/import.mbt`：`import_text` 最前先 `@curl.looks_like_curl` → `@curl.import_curl`；
  `Unsupported` 文案补 `curl command`。`mpost <file>` / `mpost run <file>` / TUI `o` 导入自动打通
- `cmd/mpost/backend.mbt`：`list_import_candidates` 后缀扩到 `.curl` / `.sh` / `.txt`；
  新增 `Effect::ImportCurl(text)`：粘贴的 curl 命令逐条 `@workspace.save_request` 落成原生请求，
  **不写** `imports/` 快照与 `sources[]`
- `cmd/mpost/main.mbt` / `cli.mbt`：`-` 从 stdin 读（`pbpaste | mpost run -`；`mpost -` 进 TUI）
- `tui/`：
  - `run_app` 开 bracketed paste（对称关），`InputEvent::Paste(text)` 交给 `AppState::handle_paste`
  - 导入选择器粘贴多行 curl：提示行变 `curl:`，`Enter` 挂 `Effect::ImportCurl`；浏览态直接粘贴 curl
    会开选择器并预填
  - 浏览态 `c` 切 `[+ curl]` 标签：`DetailSource.curl_text`（由 `raw_request_of` 的未插值请求
    `@curl.curl_of` 算出）逐行只读显示；编辑态不显示该标签
  - `y` 复制：挂 `Effect::CopyText(text)`，`run_app` 就地 `tty.set_clipboard`（OSC 52）消费
  - 标签多到一行放不下时间距 2 列 → 1 列（`tab_gap`，渲染与点击命中同一口径）
- 文档：`docs/keymap.md` 补 `c` / `y` / 粘贴导入；`docs/todo.md` 勾掉 1.7 / 1.8

### 端到端

```text
mpost run demo.curl --json      # 文件里的多条 curl 命令依次发出去
pbpaste | mpost run - --json    # 从标准输入读
```
