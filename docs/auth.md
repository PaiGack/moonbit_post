# 认证（Auth）支持情况

> 对照 Postman / Insomnia 一类客户端的「Auth Type」菜单，说明 `mpost` 目前实际支持到哪一步，
> 并补充每种认证模式的特点、使用方法和典型场景。
>
> 结论：**端到端支持（TUI 编辑 + 发送 + curl 导出）的只有 4 种**——No Auth、Basic Auth、
> Bearer Token、API Key（header / query）。其余菜单项在 collection 模型里能原样保留，
> 但不会参与编辑与发送；其中 OpenAPI 的 `oauth2` / `openIdConnect` 导入时会折算成 Bearer。

## 一、总览与支持矩阵

| 菜单项 | 模型 `auth.type` | TUI 编辑 | 发送 | curl 导入 / 导出 | OpenAPI 导入 | 结论 |
|---|---|---|---|---|---|---|
| No Auth | `noauth` / `""` / 无 `auth` | ✅ | ✅ 不加认证头 | 不输出认证参数 | `security: []` 或认不出的方案 | ✅ 支持 |
| API Key | `apikey` | ✅ `key` / `value` / `in`（header、query） | ✅ header 或追加 query 参数 | ✅ 双向 | ✅ `apiKey`（header / query） | ✅ 支持 |
| Basic Auth | `basic` | ✅ `username` / `password` | ✅ `Authorization: Basic <base64>` | ✅ 双向（`-u`） | ✅ `basic` / `http+basic` | ✅ 支持 |
| Bearer Token | `bearer` | ✅ `token` | ✅ `Authorization: Bearer <token>` | ✅ 双向（导出发 `-H`；导入保留为普通头） | ✅ `bearer` / `http+bearer` / `oauth2` / `openIdConnect` | ✅ 支持 |
| JWT Bearer | 如 `jwt` | ❌ 显示为 none | ❌ 报不支持 | ❌ 仅保留 | — | ⚠️ 仅原样保留 |
| OAuth 1.0 | 如 `oauth1` | ❌ 显示为 none | ❌ 报不支持 | ❌ 仅保留 | — | ⚠️ 仅原样保留 |
| OAuth 2.0 | `oauth2` | ❌ 显示为 none | ❌ 报不支持 | ❌ 仅保留 | ⚠️ 折算为 Bearer（`{{token}}` 占位） | ⚠️ 仅原样保留 |
| AWS Signature | `awsv4` | ❌ 显示为 none | ❌ 报不支持 | ❌ `--aws-sigv4` 被忽略 | — | ⚠️ 仅原样保留 |
| NTLM Auth | 如 `ntlm` | ❌ 显示为 none | ❌ 报不支持 | ❌ 仅保留 | — | ⚠️ 仅原样保留 |
| Inherit from Parent | — | ❌ | ❌ | — | — | ❌ 不支持父级认证继承 |
| Promote to Folder | — | — | — | — | — | 菜单操作，不是认证方式 |

> 「仅原样保留」＝ 解析 Postman Collection 时字段不会丢，保存时也不丢；但编辑器不认识、
> 发送会被拒绝。若原请求的认证恰好也体现在普通请求头里（例如手写
> `Authorization: ...`），则请求头照常发送。

## 二、已支持的认证模式：特点、用法与场景

### 通用操作路径（TUI）

1. 选中请求按 `i` 进入编辑（新建请求按 `a`）；
2. `Ctrl+T` 直达 `auth` 标签（或在标签行用 `←→` 切到 `auth`）；
3. 聚焦 Auth Type，`Space` / `Enter` 打开下拉，`↑↓` 选择后回车（也可用 `←→` 轮转候选）；
4. 按提示填写参数；API Key 的 `in` 在 `header` / `query` 之间切换；
5. `Esc` / `Ctrl+S` 保存退出，或 `Ctrl+Enter` 保存并立即发送。

所有认证字段都支持 `{{var}}` 插值（环境变量 > collection 变量 > 内置动态变量），
未定义变量会显式报错，不会静默替换成空串。密钥建议写成 `{{apiKey}}` / `{{token}}`
这类变量，由环境或 collection 变量提供，避免把真实凭证落盘进集合文件。

### 1. No Auth（无认证）

- **特点**：不自动附加任何认证头或 query 参数。模型上允许 `auth` 缺省、`type: "noauth"`
  或空字符串；不阻止你在 headers 里手写 `Authorization` 等普通请求头。
- **典型场景**：本地或内网服务（例如 `http://127.0.0.1:8080/health`）、公开只读 API、
  认证由网关 / 自定义请求头 / 已手工写入的 Cookie 完成的请求、调试不需要认证的接口。
- **在 mpost 中怎么用**：
  - TUI：auth 类型选 `none`（默认值），不填写任何参数；保存后发送不带认证。
  - 集合 JSON：不写 `auth` 字段，或写 `{ "type": "noauth" }`。
  - 注意：显式请求头优先于 auth 配置；选择 No Auth 不会删除你已经写在 headers 里的
    `Authorization` / `Cookie` 等头。

### 2. API Key

- **特点**：使用服务方约定的静态密钥，放在指定请求头（如 `X-API-Key`）或 URL query
  （如 `?api_key=...`）。没有统一标准，key 的名字与位置完全由服务端约定；通常长期有效、
  无过期与刷新机制，泄露后需要手工轮换。
- **典型场景**：只校验静态 key 的 REST API、地图 / 天气 / 翻译等开放平台、内部服务
  之间的简单鉴权、把 key 放 query 的公开接口。
- **参数**：`key`（头名或参数名）、`value`（密钥值）、`in`（`header` / `query`，缺省
  `header`）。
- **在 mpost 中怎么用**：
  - TUI：上下文中选 `apikey`，填写 `key`、`value`；需要放 query 时把 `in` 切到 `query`。
  - 集合 JSON（导出也是这个形态；Postman v2.1 的数组写法同样能解析）：

    ```json
    "auth": {
      "type": "apikey",
      "apikey": { "key": "X-API-Key", "value": "{{apiKey}}", "in": "header" }
    }
    ```

    query 位置把 `in` 改成 `"query"`，请求最终会在 URL 末尾追加 `key=value`。
  - 发送行为：`in == "header"` 且 `key` 非空时追加请求头 `key: value`；
    `in == "query"` 且 `key` 非空时追加 query 参数（已有完全相同的 key/value 则不重复加）。
    若请求头里已显式存在同名头，显式请求头优先。
  - curl：导出为 `-H 'X-API-Key: ...'`（header）或并进 URL（query）；从 curl 导入时
    `-H` 保留为普通请求头，不会自动提升成 `apikey` 认证配置。
  - OpenAPI：`apiKey` 在 header 导入为 `apikey` + `key = name` + `value = {{apiKey}}`；
    在 query 导入为 `apikey` + `in=query`，同时在 URL query 里放占位参数
    `name={{apiKey}}`。
  - 安全提示：放在 query 的 key 更容易进入访问日志 / 浏览器历史；能用 header 时优先
    header，并始终使用 HTTPS。

### 3. Basic Auth

- **特点**：RFC 7617，把 `username:password` 做 Base64 后放进
  `Authorization: Basic <base64>`。Base64 只是编码不是加密，每次请求都会携带同一份
  凭证；没有令牌过期或刷新概念。
- **典型场景**：传统 HTTP 服务、管理后台 / 集群 HTTP 接口（例如 StarRocks 的 HTTP
  Basic）、内网 API、服务间简单认证、调试需要用户名密码的接口。
- **参数**：`username`、`password`（支持 `{{var}}` 插值；密码可为空）。
- **在 mpost 中怎么用**：
  - TUI：auth 类型选 `basic`，填写 `username` / `password`。
  - 集合 JSON：

    ```json
    "auth": {
      "type": "basic",
      "basic": { "username": "{{username}}", "password": "{{password}}" }
    }
    ```

  - 发送行为：生成 `Authorization: Basic base64(UTF-8(username:password))`；若请求头里
    已显式写了 `Authorization`，显式请求头优先。
  - curl：导出为 `-u 'user:pass'`；导入 `-u` / `--user`（值里没有 `:` 时密码为空）
    会解析为 `basic` 认证。
  - 安全提示：必须配合 HTTPS 使用，否则凭证等同于明文；密码不要直接写进集合文件，
    放到环境变量更稳妥。

### 4. Bearer Token

- **特点**：RFC 6750 的 bearer 凭证，发送 `Authorization: Bearer <token>`。常见 token
  是 OAuth2 / OIDC 颁发的 access token 或 JWT，通常有有效期与 scope；mpost 只负责携带
  token，不负责获取、刷新或校验它。
- **典型场景**：OAuth2 / OIDC 保护的 REST API、API 网关令牌、云服务 / 向量数据库
  （如 Milvus）的 token、先调用登录接口拿到 token 后再批量跑请求。
- **参数**：`token`（支持 `{{var}}` 插值）。
- **在 mpost 中怎么用**：
  - TUI：auth 类型选 `bearer`，填写 `token`（常用 `{{token}}`）。
  - 集合 JSON：

    ```json
    "auth": {
      "type": "bearer",
      "bearer": { "token": "{{token}}" }
    }
    ```

  - 发送行为：生成 `Authorization: Bearer <token>`；显式 `Authorization` 请求头优先。
  - curl：导出为 `-H 'Authorization: Bearer <token>'`；从 curl 导入时保留为普通
    `Authorization` 请求头（发送效果一致，但不会变成 `bearer` 认证配置）。
  - OpenAPI：`bearer`、`http + bearer`、`oauth2`、`openIdConnect` 都导入为 `bearer`，
    占位 `{{token}}`。
  - 安全提示：token 一般短时有效，放环境变量；跨源重定向时客户端会剥掉
    `Authorization`，不会把 token 带给第三方源。

## 三、未支持的认证模式：特点、场景与当前处理

以下模式在 Postman / Insomnia 的菜单里有，但 `mpost` 目前**不能编辑、不会自动生成认证
材料**。它们写在 collection 里时按「仅原样保留」处理：解析和保存不丢字段，TUI 的 auth
标签页显示为 `none`，发送时抛
`UnsupportedBody("auth:<type>")`（界面显示 `unsupported body mode: auth:<type>`）。

### 1. JWT Bearer

- **特点**：把 JWT（Header.Payload.Signature 三段 Base64URL）作为 Bearer token 发送。
  有些服务接受预先生成的静态 JWT，另一些要求用私钥按 `iss` / `aud` / `exp` 等 claim
  实时签发（如服务账号、GitHub App），并可能需要自动刷新。
- **典型场景**：服务账号调用云 API、无状态微服务鉴权、Webhook 之类需要签名令牌的接口。
- **mpost 当前处理**：不生成、不解析、不签名 JWT；Postman 集合里的 JWT 类 auth 字段
  原样保留但发送会报错。
- **替代做法**：用外部工具或登录/签发接口拿到 JWT 后，选用 **Bearer** 模式，或直接加
  普通请求头 `Authorization: Bearer <jwt>`；固定 token 可用 `{{var}}` 管理。需要按私钥
  实时签名的场景目前只能外部生成后再发。

### 2. OAuth 1.0

- **特点**：对每个请求做签名（consumer key/secret、token/secret、nonce、timestamp、
  signature method 如 HMAC-SHA1），签名覆盖 method、URL、参数等；与 OAuth 2.0 完全
  不同，不是简单添加一个静态头。
- **典型场景**：遗留系统 / 老版本第三方开放平台仍使用 OAuth 1.0 的接口。
- **mpost 当前处理**：`oauth1` 在集合里原样保留，不能编辑、不能发送。
- **替代做法**：在外部完成 OAuth 1.0 签名，把生成的 `Authorization: OAuth ...` 头作为
  普通请求头写进请求；mpost 不参与签名计算。

### 3. OAuth 2.0

- **特点**：完整授权框架，包含授权码（含 PKCE）、客户端凭证、刷新令牌等多种流程，
  需要浏览器授权或服务端换 token，实际资源请求通常最终仍是 Bearer token。
- **典型场景**：第三方登录后的 API 调用、企业 SSO、云平台 OAuth2 授权。
- **mpost 当前处理**：
  - 不能发起授权流程、保存 token 或自动刷新；
  - Postman 集合中的 `oauth2` 原样保留，TUI 显示 `none`，发送报
    `unsupported body mode: auth:oauth2`（未改动并保存时原 auth 不丢）；
  - OpenAPI / Swagger 的 `oauth2` / `openIdConnect` 安全方案导入为 **Bearer**
    （token 占位 `{{token}}`）。
- **替代做法**：用外部工具或单独的登录 / 换 token 请求拿到 access token，写进环境变量，
  再用 **Bearer** 模式发送；需要自动刷新时在外部更新变量。

### 4. AWS Signature（AWS SigV4）

- **特点**：对 HTTP 方法、路径、query、选定请求头、payload 哈希做 HMAC 签名，依赖
  region / service / access key / secret key / session token，签名带时间戳、会过期，
  不能预先写成一个固定请求头。
- **典型场景**：AWS API Gateway、S3、OpenSearch 等 AWS 服务，以及兼容 SigV4 的网关。
- **mpost 当前处理**：集合里的 `awsv4` 原样保留但发送报错；curl 导入时
  `--aws-sigv4` 作为带参忽略 flag 被吞掉，不生成认证配置。
- **替代做法**：用 AWS CLI / SDK 或签名工具在外部生成已签名的请求（含 `Authorization`、
  `X-Amz-Date` 等头），以 curl 导入或填成普通请求头，适合短期调试；签名有有效期，
  过期需重新生成。

### 5. NTLM Auth

- **特点**：Windows 域认证，需要多轮 challenge-response 握手并保持连接，涉及域、
  用户名、密码等，不是一次性的静态请求头。
- **典型场景**：企业内网使用集成 Windows 认证的 IIS / Exchange / SharePoint 等系统。
- **mpost 当前处理**：未实现 NTLM 握手；集合里的 NTLM auth 原样保留但发送报错，
  TUI 显示 `none`。
- **替代做法**：目前没有内置替代；可通过支持 NTLM 的代理 / 网关转发，或在外部完成
  认证后手工携带已获得的 Cookie / 认证头（服务端允许时）。

### 6. Inherit from Parent（继承父级）

- **特点**：不是一种认证算法，而是配置复用机制——在文件夹或集合上定义一次认证，
  子请求继承并可在子请求上覆盖。
- **典型场景**：同一模块的一组接口共用同一个 token / Basic 配置，换环境或换凭证时
  只改一处。
- **mpost 当前处理**：模型里只有 `Request` 持有 `auth`，文件夹级 `auth` 未建模、也不会
  下发给子请求；该字段随 `Item.extra` 原样保留，但不会生效。
- **替代做法**：用 collection 变量 / 环境变量共享凭证（各请求 auth 写 `{{token}}` /
  `{{username}}` / `{{password}}`），切换环境时只改变量值；或对每个请求单独配置 auth。

### 7. Promote to Folder

这是 Insomnia 一类客户端的界面操作（把当前请求的认证配置提升为文件夹级配置），
不是认证方式；`mpost` 没有文件夹级认证，因此也没有对应操作。

## 四、各入口的转换与持久化规则

### 1. 解析与保存（collection 模型）

- 模型是通用的 `Auth { type_, params, extra }`：Postman 的对象写法与 v2.1 的数组写法
  （`[{ "key": ..., "value": ... }]`）都能解析成 `params`，整块配置留在 `extra`。
- 编辑器保存时 `merge_auth` 的规则：
  - 原请求是编辑器不认识的类型（如 `oauth2`、`awsv4`），且编辑器本次保存为「无认证」→
    **原样保留旧 auth**；
  - 原请求是同类型已支持 auth 且参数未改动 → 保留旧的 `extra`（含 Postman 数组结构）；
  - 在编辑器里主动切换成受支持的 4 种之一 → 以新配置覆盖旧 auth。
- 文件夹级 `auth`（Postman 的父级认证）没有建模、也不做继承：它随 `Item.extra` 原样
  保留，但不会下发给子请求。

### 2. TUI 显示与编辑

- 下拉候选固定为 `none`、`bearer`、`basic`、`apikey`（`tui/editor.mbt` 的
  `auth_type_options`），API Key 的 `in` 候选为 `header`、`query`。
- 不认识的类型在读入 `AuthConfig` 时会退化成 `none`（认证标签页只显示 none），
  但只要不切换类型，保存时仍按上一节的规则原样保留。

### 3. 发送

`http_client` 的 `apply_auth` 只处理 `basic` / `bearer` / `apikey`（以及空 / `noauth`）。
遇到其他类型直接抛 `UnsupportedBody("auth:" + type)`，界面/CLI 显示为：

```text
unsupported body mode: auth:oauth2
```

即请求会失败，不会静默忽略该认证配置。

### 4. curl

- 导入只把 `-u` / `--user` 映射为 Basic Auth；
- `-H 'Authorization: ...'` 等保留为普通请求头；
- `--oauth2-bearer`、`--aws-sigv4` 被当作「带参数的忽略 flag」：参数被消费后丢弃，
  不生成 auth，也不会留在请求里；
- 导出时只输出 `basic` / `bearer` / `apikey`；不认识的 auth 类型不输出任何认证参数
  （其余请求头、body 照常输出）。

### 5. OpenAPI / Swagger

安全方案（Swagger 2.0 的 `securityDefinitions`，3.x 的
`components.securitySchemes`）按第一个能识别的方案映射：

| 文档里的定义 | 映射结果 |
|---|---|
| `type: basic`，或 `type: http` + `scheme: basic` | `basic`（`{{username}}` / `{{password}}`） |
| `type: bearer`，`http + bearer`，`oauth2`，`openIdConnect` | `bearer`（`{{token}}`） |
| `type: apiKey`，`in: query` | `apikey` + URL 占位 query（`{{apiKey}}`） |
| `type: apiKey`，header（或其它 `in`） | `apikey`（`key = name`，`value = {{apiKey}}`） |
| 其它（`mutualTLS`、自定义等） | 当作没有认证，不猜 |

密钥一律写成未定义变量（`{{token}}` / `{{apiKey}}` / `{{username}}` / `{{password}}`），
在 TUI 里显示为待填，不编造看似真实的值。operation 级 `security` 覆盖全局 `security`，
`security: []` 表示不带认证。

## 五、关键代码位置

| 位置 | 作用 |
|---|---|
| `collection/types.mbt` | `Auth` 模型（`type_` / `params` / `extra`） |
| `collection/parse.mbt` `parse_auth` | Postman auth 对象 / 数组写法解析，未知字段进 `extra` |
| `collection/build.mbt` `is_editor_supported_auth_type` / `merge_auth` | 编辑器保存时保留不支持的 auth |
| `collection/emit.mbt` `Auth::to_json` | 写回集合 JSON |
| `tui/model.mbt` `AuthType` / `AuthConfig` | TUI 支持的 4 种类型与字段映射 |
| `tui/editor.mbt` `auth_type_options` / `auth_in_options` | 编辑器下拉候选 |
| `http_client/request.mbt` `apply_auth` | 发送时生成认证头 / query；未知类型报错 |
| `curl/parser.mbt` / `curl/emit.mbt` | curl 双向转换（仅 Basic / Bearer / API Key） |
| `openapi/to_collection.mbt` `scheme_of` | OpenAPI 安全方案 → collection auth |

## 六、测试覆盖

- `collection/persist_test.mbt`：不支持的 auth（`oauth2`）保存后保留；Postman 数组写法
  未改动时保留原结构、改过后写新值。
- `cmd/mpost/backend_wbtest.mbt`：编辑保存后 `oauth2` auth 仍存在。
- `cmd/mpost/fuzz_wbtest.mbt`：随机编辑合并 60 轮不丢不支持的 auth。
- `http_client/request_test.mbt`：Basic / `noauth` 行为。
- `tui/editor_test.mbt`：Bearer / Basic / API Key（header ↔ query）编辑与发送头生成。
- `curl/curl_test.mbt`：`-u` 导入、Basic / Bearer / API Key 导出。
- `openapi/openapi_test.mbt`：`security` 映射、`oauth2 → bearer`、`apiKey` header。
