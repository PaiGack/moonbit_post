# 导入与导出

> 支持 Postman Collection v2.1、OpenAPI / Swagger（2.0 / 3.0 / 3.1，JSON 与 YAML）与
> curl 命令三类导入；任意请求可单向导出为 curl 文本。所有入口最终汇入同一个
> `collection.Collection` 模型，下游 TUI / Runner / http_client 不区分来源。

```text
文本 ─┬─ looks_like_curl ─► curl/import_curl ─┐
      └─ openapi.parse_document ─► Json       │
                     (JSON 或 YAML)           ├─► collection.Collection
                ├─ kind_of → OpenAPI/Swagger ► openapi/import_json
                └─ 否则按 info + item ────────► collection.parse_collection
```

## 1. 入口与分发

`cmd/mpost/import.mbt::import_text` 是唯一分发点：

1. 前导空白/`#` 注释后首个词为 `curl` → `@curl.import_curl`；
2. 其余按 `openapi.parse_document` 先 JSON 后 YAML 解析成 `Json`，再由 `kind_of`
   识别 `swagger` / `openapi` 版本（不认识的版本报 `UnsupportedDocument`）；
3. 不是 OpenAPI 时尝试 Postman Collection v2.1（根对象含 `info` + `item`）；
4. 都不是则报 `Unsupported`，错误信息列出支持的格式。

入口：

- `mpost <file>`：只读打开文档进入 TUI，不创建/修改工作区；
- `mpost -`：从标准输入读取文本（文档或 curl 命令）；
- `mpost run <file|->`：批量执行文档中的请求；
- TUI `o`：文件/目录选择器导入落盘，或直接粘贴 curl 命令（不写导入源快照，直接生成
  原生请求）；
- 导入文件读取前检查体积上限 **32MB**。

## 2. 底层抽象：文本 → Json

不另造 `Value` 类型，`Json` 就是统一中间层。`openapi/doc.mbt` 提供：

| 函数 | 作用 |
|---|---|
| `parse_document(text) -> Json` | 先按 JSON 解析，失败再按 YAML；都失败报 `InvalidDocument` |
| `kind_of(json) -> DocKind?` | 按 `swagger` / `openapi` 字段识别 swagger 2.0、openapi 3.0、3.1；不是接口文档返回 `None` |
| `version_text(json) -> String` | 原文版本号（报错/UI 展示） |

### YAML 处理

使用 `moonbit-community/yaml`，但**只用事件流**（`Parser` + `MarkedEventReceiver`）
自行拼 `Json`，不调用 `Yaml::to_json()`（非字符串键会整份报错、`BadValue` 会 panic）。

- 标量仅 `Plain` 风格按 core schema 猜 null/bool/数字/浮点；引号与块标量一律字符串；
- 映射键非字符串也能转成字符串键（OpenAPI 的 `responses: { 200: ... }` 常见）；
- 锚点/别名可用，不存在的别名给 `null` 不 panic；多文档只取第一份；
- 嵌套深度 ≤128，展开节点数 ≤200 000，防别名指数膨胀。

## 3. OpenAPI / Swagger → Collection

三个版本差异在 `openapi/to_collection.mbt` 抹平，`schema.mbt`（示例生成）与 `ref.mbt`
（`$ref`）共用：

| | Swagger 2.0 | OpenAPI 3.0 | OpenAPI 3.1 |
|---|---|---|---|
| 判据 | `swagger: "2.0"` | `openapi: "3.0.x"` | `openapi: "3.1.x"` |
| 服务地址 | `schemes[0]` + `host` + `basePath` | `servers[0].url`（替换 `{var}` 默认值） | 同 3.0 |
| 请求体 | `parameters[in=body].schema` | `requestBody.content[media].schema` | 同 3.0，`examples` 可为数组 |
| 表单 | `parameters[in=formData]` + `consumes` | `content[application/x-www-form-urlencoded\|multipart/form-data]` | 同 3.0 |
| 参数类型 | 直接挂在参数对象上 | 在 `schema` 里 | 可用 `content` 代替 `schema` |
| 类型数组 | ✗ | ✗ | ✓（`type: ["string","null"]` 取非 `null`） |
| 认证定义 | `securityDefinitions` | `components.securitySchemes` | 同 3.0 |
| 响应媒体类型 | `produces` | 第一个 2xx 响应的 `content` | 同 3.0 |

转换口径：

- **地址**：服务器地址进入 collection 变量 `baseUrl`，`url.raw` 写成
  `{{baseUrl}}/pets/{{petId}}`，切换环境只改一个变量。
- **路径参数**：`{petId}` → `{{petId}}`，默认值按 `example` → `default` → `enum[0]` →
  类型占位，同时写入 collection 变量。
- **分组/命名**：`tags[0]` → 文件夹，按出现顺序，无 tag 归 `default`；请求名按
  `summary` → `operationId` → `METHOD /path`。同时给 Item 写入稳定 `id`（`operationId`
  优先，否则 `METHOD <path>`），供工作区导入的 `source_key` 在重导时保留请求 id。
- **参数**：query / header 按 `in` 落 `url.query` / `headers`，`in: cookie` 按占位值合并成
  一条 `Cookie` 请求头（任一必填则启用，否则 `disabled=true`）；非必填项标
  `disabled=true`；`Authorization`、`Content-Type`、`Accept` 等系统头不重复添加。
- **请求体**：`content` 只挑一个媒体类型（`application/json` → `*+json` → 表单 →
  第一个，媒体类型参数如 `; charset=utf-8` 不参与匹配但保留进 `Content-Type`）；
  `requestBody` / 媒体类型 / `parameters[in=body]` 的 `$ref` 均解析。
  - JSON 媒体落 `raw + raw_language: json`，内容按媒体示例（`example` → `examples` 第一个
    有效项，`externalValue` 跳过不抓取）→ schema 生成示例；示例写成 JSON 字符串
    （YAML 常见）且内容是对象/数组时解包为结构化 JSON。schema 取值优先级
    `example` → `examples` → `default` → `enum[0]` → `const` → 类型占位，`allOf` 合并、
    `oneOf`/`anyOf` 取第一支、数组给一个元素、`readOnly` 字段跳过、环检测与深度上限 8。
  - `urlencoded` / `formdata` 落对应 Body 数组：`schema.properties` 打底，媒体示例对象提示
    的同名字段覆盖并补充额外字段，`required` 之外的字段 `disabled`；multipart 的
    `format: binary`（Swagger 的 `type: file`）落文件字段（路径留空待选）。
  - XML 媒体有字符串示例时原样写入；只有 schema 时按示例结构生成简单 XML（根名取
    `xml.name`，文本做 XML 转义）；`text/*` 等原样文本，其余媒体用示例的字符串形式。
  - Swagger 2.0：`consumes` 依次取 operation → 文档根 → 默认 `application/json`，
    `in: body` 参数上的 `x-example` / `example` 优先于 schema；`formData` 字段支持
    `example` / `default` / `enum` 占位。
- **认证**：`bearer` / `oauth2` / `openIdConnect` → bearer；`basic` / `http+basic` →
  basic；`apiKey` header → apikey，query → apikey + URL 占位参数，cookie → `Cookie`
  请求头 `name={{apiKey}}`（不误当 header）；全局 `security` 打底，
  operation 级覆盖，`security: []` 表示不带认证；认不出的方案当没有认证。密钥写成
  未定义变量（`{{token}}` / `{{apiKey}}` / `{{username}}` / `{{password}}`）。
- **`$ref`**：支持 `#/components/...`、`#/definitions/...`、path item 级 `$ref`；指针
  `~0` / `~1` 反转义、`%XX` 解码、环检测、深度 ≤32；外部文件引用不跟进。
- **响应定义**：只把状态码与说明写进请求 `description` 备注，不生成断言。

## 4. curl 导入与导出

### 导入（`curl/parser.mbt` + `lexer.mbt`）

词法支持单引号、双引号转义、`$'...'` ANSI-C 引号、`\` 续行、`#` 注释、无引号转义，
以及按未引号换行/`;`/`&&` 切分多条命令（每条生成一个请求）。

| curl 参数 | 映射 |
|---|---|
| 位置参数 / `--url` | URL；缺 scheme 补 `http://`（`{{var}}` 开头不补）；query 拆进 `url.query`，`raw` 不带 query |
| `-X` / `--request` | 方法（统一大写）；未指定时 `-I/--head` → HEAD，有 body → POST，否则 GET |
| `-H` / `--header` | 请求头（按首个 `:` 拆分） |
| `-b` / `--cookie` | `name=value` 合并/追加为 `Cookie` 请求头；`<文件>` 读 Netscape cookies.txt 按目标 URL 匹配展开为 `Cookie` 头（缺文件报错） |
| `-c` / `--cookie-jar` | 导入无单请求等价物，消费参数后明确忽略（持久化用 `mpost run --cookie-jar`） |
| `-u` / `--user` | basic auth（值无 `:` 时密码为空） |
| `-d` / `--data*` / `--json` | raw body；同一命令多次 `-d` 用 `&` 拼接；按 `Content-Type`/内容推断 `raw_language` |
| `--data-urlencode` | urlencoded body |
| `-F` / `--form` / `--form-string` | formdata（支持 `name=@path`） |
| `-G` / `--get` | `-d`/`--data*` 合并进 query，方法固定 GET，不生成 body |
| `-A` / `-e` | `User-Agent` / `Referer` 请求头 |
| 无害 flag（`-s -v -k -L --compressed -i --http1.1 --http2` 等） | 忽略 |
| 带参忽略 flag（`-o --max-time --connect-timeout --resolve --aws-sigv4` 等） | 消费参数后忽略 |

请求命名沿用 `<METHOD> /path`（无路径用 host）。错误类型 `CurlError`
（`Empty` / `Syntax` / `MissingArgument` / `MissingUrl`）。

### 导出（`curl/emit.mbt`）

`curl_of(request)` 从**未插值**请求生成命令，`{{var}}` 原样保留便于复制修改：

- `GET` 不写 `-X`，其它方法写 `-X`；内置头（Host / Accept / Accept-Encoding /
  Content-Length / Connection / User-Agent）不输出；
- auth：basic → `-u`，bearer → `-H 'Authorization: Bearer …'`，apikey header → `-H`，
  query 已并入 URL；
- body：raw → `-d`（json 补 `Content-Type: application/json`，良构 xml 补
  `application/xml`）；urlencoded → 多个 `--data-urlencode`；formdata → `-F 'k=v'` /
  `-F 'k=@path'`；file → `--data-binary '@path'`；graphql → `-d '{"query":…}'` 并补
  `Content-Type: application/json`；
- 所有参数值单引号包裹并转义内部单引号；
- 默认导出脱敏版本（见 `docs/security.md`）：普通 `{{var}}` 保留，Secret 变量转
  `${VAR}`，认证/敏感头字面量转 `<REDACTED>`；cURL 预览浮层切到显式明文或命令面板
  可复制含密钥版本。

## 5. Postman Collection v2.1

- 解析到 `collection.Collection`（嵌套文件夹、request/url/header/body/auth/variable、
  `event[listen=test].script.exec` 的断言子集，语法见 [assertions.md](assertions.md)）；
- 每层结构带 `extra` 保存未知字段，写回时不丢数据；`Collection` 保留原始 `raw` 文档；
- `request` 支持 `none/raw/json/xml/urlencoded/formdata/file/graphql` 等 Body 形态与
  `none/bearer/basic/apikey` 认证；不支持的 auth/body 仍原样保留字段，发送时显式报错
  而不是静默忽略；
- 文件夹级认证未建模，不继承；字段随 `Item.extra` 保留。

## 6. 工作区导入落盘

在 TUI 中按 `o` 导入文件（唯一的导入落盘入口）会写入三样东西：

```text
.mpost/imports/<sha256>.json   原文快照 + 规范化后的 collection
.mpost/requests/<id>.json      按 collection 落盘的原生请求（记录 source / source_key）
.mpost/workspace.json          tree[] 节点树 + sources[]：source / hash / imported_at /
                               bindings[] / removed[]
```

- `source` 为源路径（工作区内规范化为相对路径，工作区外保留绝对路径）、`hash` 为原文
  sha256；导入源按 `source_key`（文档自带 id 优先，OpenAPI 用 `operationId` 或
  `METHOD <path>`，否则路径名 + 同层序号）绑定到工作区树节点，文件夹与空文件夹都是显式
  `dir-` 节点；
- 启动时按 hash 对账：未变直接信快照（不重解析 YAML/OpenAPI）、变了重导并换快照、源
  文件缺失只报 warning 并走快照；工作区外源（外部源）跳过自动对账；同源同 hash 且快照
  存在时幂等；
- 重导按 `source_key` 就地合并：保留请求 id、用户移动后的树位置与请求级扩展字段，刷新
  源字段；新增项挂到绑定文件夹/顶层；源里消失项解除绑定并转成本地请求（不删除文件）；
  用户删除项由 tombstone 跳过，不再整组删除重建；多个导入源的同名文件夹保持独立节点；
- TUI 粘贴 curl 命令直接落成原生请求，不写 `imports/` 快照与 `sources[]`；
- 导入完成后展示 `Import Completed` 摘要（请求数/文件夹数/环境数/断言数/警告明细）。

## 7. 主要文件

```text
openapi/doc.mbt / yaml.mbt / ref.mbt / schema.mbt / json_util.mbt / to_collection.mbt
curl/lexer.mbt / parser.mbt / emit.mbt / error.mbt
collection/parse.mbt / emit.mbt / build.mbt / types.mbt
cmd/mpost/import.mbt / backend.mbt
workspace/import.mbt
```
