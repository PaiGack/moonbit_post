# 导入：OpenAPI / Swagger 与 YAML

除了 Postman Collection v2.1，`mpost` 现在也能读 **OpenAPI / Swagger** 文档——
JSON 和 YAML 都行，三个版本（swagger 2.0 / openapi 3.0 / 3.1）分别处理。
产物仍是内部那一个 `collection.Collection`，下游 `tui` / `runner` / `http_client`
一行都没改：**导入来源只是入口，模型才是公共的那一层。**

```
文本 ──► parse_document ──► Json ──► kind_of ──┬─ swagger/openapi ─► openapi/ ─┐
                 (JSON 或 YAML)               └─ 有 info+item ────► collection/─┤─► Collection
                                                    都不是 ────────► 报错退 2  ┘
```

## 一、底层数据抽象：只做一层，就是 `Json`

问题：「YAML 和 JSON 是不是要再抽象一层数据模型出来？」

**结论：不需要再造一个 `Value`，`Json` 就是那一层。** 理由：

1. YAML 只是「另一种写法的 JSON」——解析完就是同一棵树，再包一层自有类型只会多出
   双向转换，收益为零。
2. Postman Collection 的入口也是 `Json`（`collection.parse_collection(json)`），
   三种来源汇到同一个类型，下游只认 `Json` 就够。
3. 真要抽象的是**「文本 → Json」这一步**，而不是再发明一种中间表示。

所以抽象落在 `openapi/doc.mbt` 的三件事上，每件只在一处做：

| 函数 | 做什么 |
|---|---|
| `parse_document(text) -> Json` | 先按 JSON 解，不行再当 YAML 解；两边都失败才报 `InvalidDocument` |
| `kind_of(json) -> DocKind?` | 看 `swagger` / `openapi` 字段认版本；认识的返回三种之一，不认识的抛 `UnsupportedDocument`，不是接口文档（比如 Postman collection）返回 `None` |
| `version_text(json) -> String` | 原文版本号，报错和 UI 用 |

**为什么 `kind_of` / `parse_document` 在 `openapi` 而不是 `collection`**：
依赖方向是单向的（`openapi` → `collection`），让 `collection` 反过来认 OpenAPI 会成环。
`openapi` 包是「另一种文档格式的适配器」，`collection` 是「公共模型」——

```
collection/  公共模型（集合 / 请求 / URL / 变量 / 断言子集）
   ▲
   ├── openapi/   OpenAPI / Swagger（含 YAML 载入）→ Collection
   └── ……其它导入来源，各一个包，都只依赖 collection
cmd/mpost/    只有这里知道「文本进来要先认格式」（import.mbt）
```

`cmd/mpost/import.mbt` 的 `import_text(text)` 就是分发点：

- `openapi` / `swagger` 字段 → `@openapi.import_document`
- 有 `info` + `item` → `@collection.parse_collection_json`（Postman v2.1）
- 都不是 → `not a supported document (…)`，**一句话列出支持哪几种**

TUI 入口和 `mpost run` 子命令都走 `import_text`，所以 `mpost run petstore.yaml`
直接就能批量跑。

导入之后，**导入源进工作区缓存**：在 TUI 里按 `o` 导入（唯一的导入落盘入口）
会在 `.mpost/` 下留三样东西——`imports/<sha256>.json`（原文快照 + 规范化后的
collection）、按 collection 重建的 `requests/<id>.json`、`workspace.json` 里
`sources[]` 的缓存引用（源路径、原文 hash、导入时间、请求 id 列表与目录树 `tree`；
多级文件夹和空文件夹在侧栏按 `tree` 还原）。
之后启动时按 hash 对账：原文没变直接信快照（不重解析）、变了重导、源文件没了
走快照继续。`mpost <file>` 只读打开，不碰工作区。布局与对账细节见
[design.md](design.md) §4.7。

## 二、为什么引 `moonbit-community/yaml`、以及怎么用

原先的约束是「除 `moonbit-community/tty` 与 `moonbitlang/async` 外不引第三方」。
这次为了 YAML 加了一行依赖：**`moonbit-community/yaml@0.0.10`**（MIT）。
理由：真实项目里的 OpenAPI 绝大多数是 `.yaml`，自己手写 YAML 子集解析器
（块映射 / 块序列 / 引号串 / `|` `>` 多行 / 注释 / 流式集合 / 锚点）要 600~800 行
外加一堆边界 case，不值得；而 YAML 只是「读成 Json」的前置步骤，接上之后
`openapi/` 的逻辑一行都不用改。

**依赖边界因此更新为**：`moonbit-community/tty`、`moonbitlang/async`、
**只用于「YAML → Json」的 `moonbit-community/yaml`**，以及**只给 pty 界面单测用的
`moonbit-community/pty`**。仍然不引
`moonfetch` / `moonpostman` / `rabbita_tui` / `mizchi/tui`。版本在 `moon.mod` 里钉死。

### 不走 `@yaml.Yaml::to_json()`，直接吃事件流

`moonbit-community/yaml` 有两个行为会直接把人劝退：

1. **映射键不是字符串就整份文档报错**——错误信息写着
   `yaml.mbt doesn't support non-string key`。而 OpenAPI 里
   `responses: { 200: ... }`（没给 `200` 加引号）非常常见，
   一份文档会因为这个直接读不进来。
2. **`BadValue` 会 panic**（比如 `*alias` 指向不存在的锚点），
   调用方连 catch 的机会都没有。

但它的**事件流是稳定的公开接口**（`@yaml.Parser::Parser` + `MarkedEventReceiver`
的 `on_event(Event, Marker)`），于是 `openapi/yaml.mbt` 自己维护一个容器栈，
把事件拼成 `Json`：

| 事件 | 处理 |
|---|---|
| `MappingStart(id~)` / `MappingEnd` | 压 / 弹一层 `Json::object`，键不是字符串也能当键（统一成字符串） |
| `SequenceStart(id~)` / `SequenceEnd` | 压 / 弹一层 `Json::array` |
| `Scalar(value~, style~, id~)` | 纯量（`Plain`）才按 core schema 猜类型（null / bool / 整数 / 浮点），引号与块标量一律字符串 |
| `Alias(id~)` | 查锚点表；找不到给 `null`，**不 panic** |

顺带的好处：锚点 / 别名（`&anchor` / `*alias`）是**能用的**，不是退化成 null；
多文档（`---`）也能读，`parse_document` 只取第一份。

## 三、三个版本怎么分别处理

| | Swagger 2.0 | OpenAPI 3.0 | OpenAPI 3.1 |
|---|---|---|---|
| 判据 | `swagger: "2.0"` | `openapi: "3.0.x"` | `openapi: "3.1.x"` |
| 服务地址 | `schemes[0]` + `host` + `basePath` | `servers[0].url`（`{var}` 用 `variables.var.default` 替换） | 同 3.0 |
| 请求体 | `parameters[in=body].schema` | `requestBody.content[media].schema` | 同 3.0，`examples` 是**数组**或对象 |
| 表单 | `parameters[in=formData]` + `consumes` | `content[application/x-www-form-urlencoded\|multipart/form-data]` | 同 3.0 |
| 参数类型 | `type` 直接挂在参数对象上 | 在 `schema` 里 | 3.1 允许用 `content` 代替 `schema` |
| 类型可以是数组 | ✗ | ✗ | ✓（`type: ["string","null"]`，取非 `null` 的那个） |
| 认证定义 | `securityDefinitions` | `components.securitySchemes` | 同 3.0 |
| 响应媒体类型 | `produces` | 第一个 2xx 响应的 `content` 里第一个 media | 同 3.0 |

版本差异全部在 `openapi/to_collection.mbt` 的 `param_of` / `body_of_*` /
`base_url_of` / `accept_of` / `scheme_of` 里抹平；`schema.mbt`（示例生成）
与 `ref.mbt`（`$ref`）三代共用。

## 四、转换口径

- **地址**：服务器地址进 collection 变量 `baseUrl`（展开后），
  `url.raw` 写成 `{{baseUrl}}/pets/{{petId}}`——换环境只要改一个变量。
- **路径参数**：`{petId}` → `{{petId}}`，默认值（`example` → `default` →
  `enum[0]` → 类型占位）同时写进 collection 变量。
- **分组**：`tags[0]` → 文件夹，按出现顺序；无 tag 归 `default`。
- **请求名**：`summary` → `operationId` → `METHOD /path`。
- **参数**：`query` / `header` 按 `in` 落 `url.query` / `headers`；
  非 `required` 的标 `disabled=true`（留着可改）。
  `Authorization` / `Content-Type` / `Accept` 这类系统头不从 `header` 参数里重复加。
- **`Accept`**：2.0 看 `produces`；3.x 看第一个 2xx 响应的 `content`。
- **请求体**：`application/*json` → `mode: raw` + `raw_language: json`，
  内容是按 schema 生成的示例（`example` → `examples` → `default` → `enum[0]`
  → 按类型占位：`allOf` 合并、`oneOf`/`anyOf` 取第一支、数组给一个元素、
  环检测 + 深度上限 8）；`urlencoded` / `formdata` 分别落
  `Body::urlencoded` / `Body::formdata`（**两个不同的数组**，放错等于丢字段）；
  `text/*` 这类给原样文本。
- **认证**：`bearer` / `oauth2` / `openIdConnect` → bearer；`basic` → basic；
  `apiKey` 在 header → apikey；`apiKey` 在 **query** → 往 query 里塞一个占位参数
  （`apply_auth` 不支持 query 位置）。全局 `security` 打底，operation 级覆盖，
  `security: []` 表示不带认证。**认不出的方案（mutualTLS 等）当没有认证，不猜。**
  **密钥一律写成 `{{token}}` / `{{apiKey}}` / `{{username}}` 这类未定义变量**，
  在 UI 里是红色的「待填」——不编一个看起来像真的值。
- **`$ref`**：`#/components/schemas/X`、`#/definitions/X`、`#/components/parameters/X`、
  path item 级 `$ref` 都解；指针 `~0` / `~1` 反转义、`%XX` 解码；`$ref` 链带环检测；
  `./other.yaml#/...` 这类**外部引用不跟进**，当缺省（不中断整份导入）。
- **响应定义**：只把「状态码 + 说明」写进请求的 `description` 备注，
  **不生成断言**——OpenAPI 的响应 schema 与断言子集的语义对不上，硬凑会造出误报。

## 五、文件

```
openapi/
  doc.mbt           parse_document / kind_of / version_text / DocumentError
  yaml.mbt          @yaml 事件流 → Json（绕开非字符串键报错与 BadValue panic）
  json_util.mbt     读 Json 的薄访问器（尽力而为，不抛错）
  ref.mbt           JSON 指针 + $ref 解析 + {var} → {{var}}
  schema.mbt        schema → 示例值（example/default/enum/allOf/oneOf/环检测）
  to_collection.mbt 三代版本 → collection.Collection
  fixtures/         swagger2.yaml / openapi30.yaml / openapi31.yaml
collection/build.mbt  给其它包用的构造器（字段对外只读）
cmd/mpost/import.mbt   文本 → Collection 的分发（JSON/YAML × Postman/OpenAPI）
```

## 六、测试

- `openapi/openapi_test.mbt`：三份 fixture 各一组断言
  （地址 / 分组 / 路径参数 / query / header / body / auth / 版本差异），
  外加 `kind_of` 与 `parse_document` 的边界（不认识的版本、坏文本、空文档）。
- `openapi/yaml_wbtest.mbt`：白盒测 `yaml_to_json`——未加引号的数字键、
  标量推断（引号 / 块标量不猜）、注释、多文档、锚点别名、语法错误。
- `tests/runner_cli_test.mbt`：端到端两条——**YAML 的 OpenAPI 文档能 `run` 出报告**，
  认不出的文档 stderr 一句话 + 退出码 2。

```bash
moon check --deny-warn
moon test --target all
moon run cmd/mpost -- run openapi/fixtures/openapi30.yaml
```
