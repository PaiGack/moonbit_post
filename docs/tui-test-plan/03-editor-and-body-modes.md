# 场景 03：就地请求编辑模式（`i` / `a`）与全 Body / Auth 模式

本场景覆盖编辑态进入/保存/退出、请求行与自定义方法、curl 粘贴识别、结构化 k/v、全部 8 种 `BodyMode`（含 JSON/XML 语法树节点编辑）、全部 4 种 `AuthType` 及 WebSocket 编辑。

## 1. 编辑态生命周期与基础字段

| 用例编号 | 测试场景 | 操作步骤 | 预期结果 |
|---|---|---|---|
| **S03-01** | 进入编辑与无改动退出 | 选中请求按 `i`，不做修改直接按 `Esc` | 右栏就地变为编辑表单，左栏树保持可见；`Esc` 退出后恢复响应区且不重写请求文件 |
| **S03-02** | `a` 新建请求与命名回退 | 按 `a` 新建请求，输入 URL `http://127.0.0.1:8080/users/profile`，不填 `Name` 按 `Esc`；再按 `i` 修改 `Name` 为 `get profile` 按 `Ctrl+S` | 新建默认预填 `https://`；空名保存时自动派生 URL 末段 `profile`；修改 `Name` 后标题行更新且光标停在新/当前请求上 |
| **S03-03** | `Ctrl+Enter` 保存并立刻发送 | 编辑态修改 URL/Body 后按 `Ctrl+Enter` | 退出编辑态、保存修改，并立刻触发一次请求发送 |
| **S03-04** | `Tab` 焦点顺序与行内编辑快捷键 | 在编辑态按 `Tab`、`Shift+Tab`；在 `Url` 框测试 `Ctrl+P`、`Ctrl+A`、`Ctrl+E`、`Ctrl+U`、`Ctrl+K`、`Ctrl+W` | 焦点按 `Tab → Name → Method → Url → ...` 顺序流转；`Ctrl+P` 在 `https://` 与 `http://` 间切换；行内编辑快捷键准确生效 |
| **S03-05** | `Method` 下拉与自定义 HTTP 方法 | 在 `Method` 格按 `Space`/`Enter`/`↓` 展开下拉选择，或直接输入自定义方法（如 `PURGE` / `SEARCH`） | 既支持从标准候选轮转/选择，也支持自定义方法并正确用于发送与保存 |
| **S03-06** | `Url` 框粘贴 `curl` 命令 | 在 `Url` 框粘贴 `curl -X POST https://example.com/api -H "X-Test: 1" -d '{"a":1}'` | 自动解析并填充到 `Method`、`Url`、`Headers`、`Body`（不支持 bracketed paste 时 `Esc` 兜底识别） |

## 2. Headers / Params 与 Auth 类型

| 用例编号 | 测试场景 | 操作步骤 | 预期结果 |
|---|---|---|---|
| **S03-07** | 编辑态标签直达快捷键 | 在编辑态依次按 `Ctrl+B`、`Ctrl+H`、`Ctrl+T`、`Ctrl+Q` | 分别直达 `body`、`headers`、`auth`、`params` 标签（在文本字段中输入普通 `b`/`H`/`A`/`p` 不误切） |
| **S03-08** | `headers` 与 `params` 结构化 k/v 编辑 | 切到 `headers`：按 `Enter` 新增行、`Tab`/`Alt+←→` 切 key/value、切启用勾选、`Ctrl+D` 删除行；`params` 同理 | key 与 value 独立缓冲且对齐展示；空表显示 `add header` 入口；文本中按 `d` 为普通字符不误删 |
| **S03-09** | 4 种 `AuthType` 切换与字段编辑 | 切到 `auth`，依次切换 `none` → `bearer`（填 `token`）→ `basic`（填 `username`/`password`）→ `apikey`（填 `key`/`value` 并切 `in: header/query`） | 保存后发送：Bearer/Basic 自动生成对应 `Authorization` 头；ApiKey 按 `in` 生成对应 header 或 query 参数 |

## 3. 全部 8 种 `BodyMode` 与 JSON/XML 节点树编辑

| 用例编号 | 测试场景 | 操作步骤 | 预期结果 |
|---|---|---|---|
| **S03-10** | `none` 与 `raw` | 切到 `body`，选 `none`；再切 `raw` 输入多行文本（`Enter` 换行、`Space` 插空格） | `none` 无正文；`raw` 保留多行换行与空格并随请求发出 |
| **S03-11** | `json` 语法树节点编辑 | `BodyMode` 选 `json`，使用树导航：`↑↓` 换行、`←→` 在 `key`/`type`/`value` 间切换、`t` 切类型（`string/number/boolean/null/object/array/var`）、`a` 新增子节点、`Enter` 内联编辑/切换 bool、`Space` 折展、`Ctrl+D` 删除（根不可删） | 非法值（如 number 格填非数字）留在格内红字提示；合法修改保存后序列化为标准 JSON；文本回退时 `Ctrl+R` 可重新解析回树 |
| **S03-12** | `xml` 语法树节点编辑 | `BodyMode` 选 `xml`，在 `tag`/`attr name`/`attr value`/`text` 格间导航与编辑，新增/删除节点与属性 | 正确序列化为 XML 请求体并保存 |
| **S03-13** | `urlencoded` 与 `formdata` | `BodyMode` 选 `urlencoded` 增删 k/v；选 `formdata` 新增字段并切换 `Text` / `File` 类型，文件行按 `Enter` 调起文件选择器 | `urlencoded` 正确编码发送；`formdata` 正确组装 multipart 文本与文件字段 |
| **S03-14** | `file` 与 `graphql` | `BodyMode` 选 `file` 挑文件；选 `graphql` 分别编辑 `GraphQLQuery` 与 `GraphQLVariables` | `file` 正确读取文件作为请求体；`graphql` 正确组装 `{ "query": ..., "variables": ... }` |

## 4. WebSocket 编辑标签

| 用例编号 | 测试场景 | 操作步骤 | 预期结果 |
|---|---|---|---|
| **S03-15** | `ws` 发送文本与预设管理 | 选中 `ws://` 请求进编辑态，在 `ws` 标签多行输入消息（`Enter` 换行），移到 `[+ save as preset]` 按 `Enter` 存为预设；选中预设按 `Enter` 载入，按 `Ctrl+D` 删除预设 | 保存退出后，发送消息与预设列表持久化写入请求文件 `x-mpost-ws` 字段 |
