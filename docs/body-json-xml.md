# 请求体 JSON / XML 格式支持方案

对应 [todo.md](todo.md) 第 7 条（并回应 1.8「req body 支持选择类型，比如 json/xml 或者其他」）。

> 状态：已实现（编辑态树节点编辑 + 浏览态显式 json/xml 标签与徽标）；
> 键盘上 `t` 打开类型菜单、鼠标点击类型徽标也能切到 type 格。
>
> 本版修订：JSON / XML 在编辑态按**树节点编辑**，不再按普通多行文本处理。

## 0. 结论先行

**把 `json` / `xml` 做成和 `raw` 并列的一等请求体类型，并提供对应的树形节点编辑器。**

- 编辑器 body 类型下拉从 `none / raw / urlencoded / formdata / file` 扩展为
  `none / raw / json / xml / urlencoded / formdata / file`。
- 选择 `json` 后进入 **JSON 树节点编辑**：对象成员 / 数组元素 / 标量节点，
  支持改键名、改值、改类型、增删节点、折叠展开；缩进、引号、逗号、转义由
  序列化器生成，用户不再手写 JSON 文本。
- 选择 `xml` 后进入 **XML 树节点编辑**：元素 / 属性 / 文本节点，
  支持改标签名、增删改属性、改文本、增删子元素、折叠展开；标签与属性转义由
  序列化器生成。
- **落盘不改模型**：仍然写 Postman v2.1 兼容的
  `mode: "raw"` + `options.raw.language: "json" | "xml"`。
  Postman Collection、OpenAPI 导入、curl 导入/导出、工作区原生请求
  `requests/<id>.json` 全部无需迁移。
- `raw` 继续保持普通多行文本编辑；`raw` 里历史 `raw_language` 值
  （`html` / `text` / `yaml` 等）原样保留、不丢。
- 非法文本、超大正文或超深结构是**例外降级路径**：不丢原文，回退文本编辑并
  明确提示；合法的 json / xml 正文一律走节点编辑。

## 一、现状与问题

| 层 | 现状 | 缺口 |
|---|---|---|
| `collection.Body` | 已是 Postman 模型：`mode: "raw"` + `raw_language`（解析 `options.raw.language`，写回同一位置） | 不需要改 |
| OpenAPI / curl 导入 | `openapi/to_collection.mbt` 已把含 `json` / `xml` 的媒体类型写成 `raw_language: "json" / "xml"`；`curl/parser.mbt` 也按 `Content-Type` 或内容推断语言 | 产物进入 TUI 后无法按对应格式做结构编辑 |
| `http_client` 发送 | `body_bytes` 对 `raw` 的 `raw_language` 已映射成 `application/json` / `application/xml`；没有语言时按内容探测 | 新建正文只能靠内容恰好能被探测来补 `Content-Type`；含 `{{var}}` 的模板、空 body、非法内容探测不到，无法显式指定 |
| TUI 模型 `BodyConfig` | 已有 `raw_language` 字段；`content_type` / `is_empty` / `summary_text` / `interpolate` 都按 `raw` 分支处理 | `BodyMode` 没有 json / xml，`raw_language` 在界面上不可见也不可改 |
| TUI 浏览 | `detail_view.mbt` 已用 `emit_json_node` / `emit_xml_document` 画只读 JSON/XML 树，徽标 `[json]` / `[xml]` 靠 `raw_language` 或内容推断 | 只是 raw 的预览能力，不是可编辑模型；口径仍偏「自动推断」 |
| TUI 编辑 | body 模式只有 `none / raw / urlencoded / formdata / file`；所有正文都是同一个 `TextBuffer` 多行文本 | JSON / XML 只能当 raw 手写文本，无法按节点增删改、改类型、自动转义；缩进/逗号容易写错 |
| curl 导出 | `curl/emit.mbt` 的 `content_type_of` 兜底探测只认 JSON | 无 `raw_language` 的合法 XML raw body 不会补 `Content-Type: application/xml`，与 TUI / `http_client` 口径不一致 |

核心问题：**JSON / XML 当前只是 `raw` 的文本，缺少可编辑的节点模型与交互。**
数据层和发送层大体就绪，编辑层需要一套独立的树模型与树视图。

## 二、设计决策

### D1：存储保持 Postman 的 `raw + raw_language`

不新增 `mode: "json"` / `mode: "xml"`。理由：

1. Postman Collection v2.1 的 body 只有 `raw` / `urlencoded` / `formdata` / `file` /
   `graphql` 等模式，JSON / XML 属于 `raw` 的 `options.raw.language`；
   新造 mode 会让导出给 Postman、重新导入、已有 `.mpost/requests/*.json`
   都出现兼容分支。
2. OpenAPI / curl 导入和 `http_client` 已经围绕 `raw_language` 工作。
3. 「JSON / XML 类型 + 树节点编辑」是 TUI 编辑器层的规范化视图：
   读入时 `raw + json/xml` 提升为 `BodyMode::Json` / `BodyMode::Xml` 并解析成树；
   写出 / 保存 / 发送时由树序列化回文本，再折回 `raw + raw_language`。

### D2：`BodyMode` 增加 `Json` / `Xml` 两个变体

`tui/model.mbt`：

```moonbit
pub(all) enum BodyMode {
  None
  Raw
  Json
  Xml
  UrlEncoded
  FormData
  File
}
```

- `label`: `json` / `xml`；`from_label`: 识别 `json` / `xml`。
- 下拉顺序：`none / raw / json / xml / urlencoded / formdata / file / graphql`
  （`body_mode_options()` 与 `cycle_next` / `cycle_prev` 同一份）。
- 编辑焦点：`Json` / `Xml` 使用新的 `EditField::BodyTree`（树编辑），
  不再使用 `EditField::Body`（纯文本）；`Raw` 仍用 `EditField::Body`。
- 读入升级规则（`BodyConfig::from_collection`）：

| `body.mode` | `raw_language`（trim + lower 比较） | `BodyConfig.mode` | `raw_language` 字段 |
|---|---|---|---|
| `raw` | `json` | `Json` | `None`（由 mode 表达） |
| `raw` | `xml` | `Xml` | `None`（由 mode 表达） |
| `raw` | `html` / `text` / `yaml` / 其他 / 缺失 | `Raw` | 原值保留 |
| 其他模式 | 任意 | 现状不变 | — |

- 写出规则（`BodyConfig::to_collection_body`）：
  - `Json` → `Body::make("raw", raw=序列化文本, raw_language="json")`
  - `Xml` → `Body::make("raw", raw=序列化文本, raw_language="xml")`
  - **显式 json / xml 即使正文为空也持久化类型**（`raw` 可为空，
    `raw_language` 仍写 `json` / `xml`），避免重新打开后退化成 `raw`。
  - `Raw` 行为不变。
- 大小写兼容：`raw_language` 统一 trim + lower 判定；写回固定小写。
- 旧数据兜底 `request_body_config`（`mode == None` 但旧 `body: String?` 非空）
  仍按 `Raw` 处理。

### D3：独立的可编辑树模型（TUI 内部，不改 collection）

新增纯函数模块（建议 `tui/body_tree.mbt`，不碰终端、不碰 IO，便于单测）：

```
BodyTreeDoc
  ├─ JsonDoc : JsonNode
  │    enum JsonNode {
  │      Object(Array[(String, JsonNode)])   // 保持顺序，允许重复键
  │      Array(Array[JsonNode])
  │      String(String)
  │      Number(String)                       // 保留输入拼写，提交时校验
  │      Bool(Bool)
  │      Null
  │      Placeholder(String)                  // 非引号包裹的 {{var}}
  │    }
  └─ XmlDoc  : { prolog : String?, dtd : String?, root : XmlNode }
       enum XmlNode {
         Element(name, attrs: Array[(String, String)], children: Array[XmlNode])
         Text(String)
         Comment(String)
         CData(String)
         PI(String)
       }
```

为什么不用 `@json.Json` 直接当编辑模型：

- `@json.Json` 的 object 是无序/键值 Map 语义，且数字会丢失原始拼写；
  编辑需要**有序成员列表**和可编辑的标量文本。
- Postman 请求正文常见 `{"id": {{id}}}` 这类**未加引号的变量占位符**，
  严格 JSON 解析会失败。JSON 解析器需要容忍值位置上的 `{{var}}`，
  把它建成 `Placeholder` 节点；字符串 `"{{var}}"` 仍保持 `String`，序列化时
  保持引号。
- XML 需要保留 `<?xml ...?>` 声明、DTD、注释 / CDATA / PI，才能做到
  编辑后不丢文档内容；只读预览用的 `emit_xml_document` 不够。

**JSON 解析 / 序列化口径**：

- 先按标准 JSON 解析；失败时用占位符容忍解析（只在字符串字面量之外的
  值位置识别 `{{...}}` 为 `Placeholder`）。
- 序列化：2 空格缩进、对象成员 `"key": value`、数组逐项、逗号由结构生成；
  `String` / key 用 JSON 转义（引号、反斜杠、控制字符）；`Number` 按原文本输出；
  `Placeholder` 原样输出 `{{var}}`（不加引号、不转义）。
- 修改（增删节点、改键/值/类型）后整棵树重新序列化，保证输出语法正确；
  **仅打开查看不重排原文本**（见 D8「不改写原则」）。

**XML 解析 / 序列化口径**：

- 基于已有 `moonbit-community/XMLParser` 解析（`tui` 已依赖 `@xml`），
  转成可编辑 `XmlNode`；声明 / DTD / 注释 / CDATA / PI 保留。
- 序列化：2 空格缩进；无子节点且无文本的元素输出自闭合 `<tag/>`（或按原文
  统一约定，测试钉死）；文本与属性值自动转义 `& < > "`；属性按存储顺序输出；
  注释 / CDATA / PI 原样恢复。
- 属性编辑的是**逻辑值**（不需要用户自己写 `&quot;`），序列化时统一转义；
  再次解析回来值不变。
- 限制与提示：XML 编辑后重新序列化会**规范化缩进 / 空白 / 属性顺序**；
  需要逐字节保留原文或含无法表示的高级结构（如 HTML、非良构 XML）时走 D8
  的文本回退 / raw 模式。

**节点路径与选中**：

- 用「子下标序列」定位节点（如 `$/0/2`），不依赖键名，重复键也不会撞；
  折叠状态、选中行、鼠标目标都用同一套路径。
- 新增节点后选中新节点并聚焦对应可编辑格；删除节点后选中父节点或前一个兄弟。

**容量保护**：

- 沿用预览层的保守上限（文本超过 256KB 或节点数 / 深度超上限时不做树解析），
  直接进入文本回退并提示「body too large for tree editor」，避免 TUI 卡死。

### D4：JSON / XML 树编辑交互

#### 1. 树的呈现

**JSON 行**（每行一个节点，缩进 2 空格）：

```
> - "user": [object]
    "name": [string] "alice"
    "tags": [array]
    > - 0: [string] "a"
    > + add item
  + add member
```

- 折叠标记 `-` / `+` 位于行首；容器（非空 object / array）可折叠，
  折叠后显示 `"tags": [array] { ... }`。
- 选中行前有 `> `；选中节点的当前编辑格用高亮 / 光标表示。
- 容器行显示 `[object]` / `[array]` 类型徽标；标量行显示
  `[string]` / `[number]` / `[boolean]` / `[null]` / `[var]` 类型徽标
  （类型格可编辑，见下）。
- 对象成员行 = 键格 + 类型格 + 值格；数组元素 / 根节点 = 类型格 + 值格；
  `null` 无值格，`boolean` 值格为 true/false 切换，`var` 值格编辑 `{{name}}`。
- 容器展开后末尾有可点击 / 可选中的动作行：`+ add member` / `+ add item`。

**XML 行**：

```
- <user>
    @id = "1"
    <name>alice</name>
    <tags>
      > - 0: [string] "a"   (text 行)
      + add child
      + add attribute
    </tags>
  + add child
  + add attribute
```

- 元素行显示 `<tag>`（可改名）+ 折叠标记；展开后依次显示属性行、子节点行、
  动作行 `+ add child` / `+ add attribute`。
- 属性行：`@name = "value"`，`@name` 与值各自可编辑；属性删除用 `Ctrl+D`。
- 文本节点：`#text: ...`（或纯文本行），可进入值编辑；元素只有单段文本时
  行内显示 `<tag>text</tag>`，仍可选中编辑。
- 注释 / CDATA / PI：只读展示原样（保留），不参与常规文本编辑；
  对应行不可编辑 / 删除。

#### 2. 导航与焦点（树导航态）

树编辑器内部有两层状态：`Navigation`（选行 / 选格）与 `InlineEdit`
（正在编辑某个文本格），外加类型菜单。树导航态下按键：

| 键 | 动作 |
|---|---|
| `↑` / `↓` | 在当前可见行（含折叠规则、动作行）间移动选中行；越界夹取 |
| `←` / `→` | 在当前行内切换编辑格（JSON：key → kind → value；XML：tag / attr name → attr value / text）；单格行不动 |
| `Space` | 容器行：折叠 / 展开；动作行：执行新增；kind 格：打开类型菜单；boolean 值格：true ↔ false |
| `Enter` | 文本格：进入 `InlineEdit`；kind 格：打开类型菜单；boolean 值格：切换；动作行：执行新增；容器行的不可编辑值格：折叠 / 展开 |
| `a` | 快捷新增：等价于当前容器的动作行（对象加成员 / 数组加元素 / XML 元素加子元素；属性行加属性？统一在动作行做，`a` 在元素上默认加子元素） |
| `Ctrl+D` | 删除当前节点 / 属性（根节点与动作行不可删，状态行说明）；同 headers / form 行删除习惯 |
| `Enter` / `Space` 于动作行 | 新增并选中新节点、聚焦首个可编辑格 |
| `Tab` / `Shift+Tab` | 保持编辑器原有语义：离开树焦点，去下一个 / 上一个顶层字段 |
| `Esc` | 保存并退出请求编辑（与现有一致；处于 `InlineEdit` 时先退出内联编辑，见下） |

`InlineEdit`（单元格内编辑）按键：

- 文本输入、`Backspace` / `Delete`、`Home` / `End`、`←→` 移动光标、
  `Ctrl+A` / `Ctrl+E` / `Ctrl+U` / `Ctrl+K` / `Ctrl+W` 沿用现有 `TextBuffer`。
- `Enter`：提交并回到 `Navigation`，留在当前格。
- `Esc`：取消本次单元格修改（恢复进入编辑前的值）并回到 `Navigation`；
  再次 `Esc` 才保存退出整个请求编辑器（层级化，不丢已有编辑）。
- `Tab` / `Shift+Tab`：先校验并提交；合法则离开树去下 / 上一个顶层字段，
  非法则留在当前格并底部红字提示（与设置浮层「非法值不保存」一致）。
- `Ctrl+Enter`：先校验提交（非法则阻止发送并提示），合法则保存并发送。
- 鼠标点击其他格 / 动作行：先校验提交；合法则执行点击目标，非法则保持当前编辑并提示。

**类型菜单**（JSON kind 格 / `Space` 或 `Enter` 打开）：

- 候选项：`string / number / boolean / null / object / array / var`；
  `↑↓` 选择，`Enter` 确认，`Esc` 关闭；也支持 `Space` 在候选中循环。
- 类型转换规则：
  - 标量 ↔ 标量：能保留文本就保留（如 `string "123"` → `number "123"`），
    不能保留（`number` → `boolean`）则给该类型默认值
    （`number` = `0`，`string` = `""`，`boolean` = `true`，`null` 无值，
    `var` = `{{var}}`）。
  - 标量 → `object` / `array`：新建空容器（旧值丢弃；无全局撤销，状态行提示）。
  - 容器 → 标量：新建该类型默认值，旧子树丢弃。
  - `boolean` 的值格在导航态用 `Space` / `Enter` 切换 true / false；
    `null` 无值格。

**校验规则（提交时）**：

| 格 | 规则 | 不合法表现 |
|---|---|---|
| JSON 对象 key / string 值 | 任意文本，序列化时自动加引号并转义 | 总是合法 |
| JSON number | JSON number 语法（可选 `-`、整数、小数、指数） | 留在 `InlineEdit`，红字 `invalid number` |
| JSON var | `{{` 开头 `}}` 结尾且中间非空（保留原文） | 红字 `invalid variable`，不提交 |
| JSON object key 重复 | 允许（JSON 语法允许；路径按下标定位） | 不阻塞 |
| XML 标签名 / 属性名 | 非空，不含空白、`< > / = " '` 等非法字符 | 红字 `invalid tag/attr name`，不提交 |
| XML 属性名重复 | 同一元素内不允许 | 红字 `duplicate attribute` |
| XML 属性值 / 文本 | 任意文本，序列化时自动转义 | 总是合法（空文本节点可删除） |

#### 3. 增删改

- **JSON 新增成员**：对象末尾追加 `"new_key": ""`（`new_key` 冲突时自动
  `new_key_2`…），选中新行并聚焦 key 格。
- **JSON 新增元素**：数组末尾追加 `""`，选中并聚焦 value 格。
- **JSON 删除**：删除当前节点；根节点不可删（或只允许通过类型菜单改变根类型）。
- **XML 新增子元素**：追加 `<new_element/>`，选中并聚焦 tag 格。
- **XML 新增属性**：追加属性 `name=""`，选中并聚焦属性名格。
- **XML 删除**：可删属性行或非根元素；删除元素连同其子树。
- 所有结构改动 immediately 改内存树并重新序列化到正文（见 D8），
  不提供重排 / 拖拽 / 跨节点复制粘贴（本期非目标）。

#### 4. 鼠标与滚动

- 渲染树时同时产出 `EditorTreeRowTarget`（行目标 → 节点路径 / 属性下标 /
  动作行 / 折叠标记），做法与现有 `EditorHeaderRowTarget` 一致，
  供鼠标命中与 `editor_caret_line` 共用，避免渲染与点击各算一遍。
- 单击折叠标记 / 容器行折叠处：折叠 / 展开（不进入编辑）。
- 单击格子：选中行 + 该格；JSON 节点单击 type 格直接打开类型菜单
  （与 auth 类型切换一致）；单击 value 格直接进入值编辑（boolean 值格切换
  true / false）；双击 key / tag / attr / text 格进入 `InlineEdit`，
  动作行单击执行新增。单击已有编辑中的其他格按 D4.2 的校验规则先提交。
- 动作行单击 = 新增。
- 滚轮只滚请求区不抢焦点；选中行移动时通过 `editor_caret_line` 返回
  当前选中行的屏幕行号，复用请求区视口自动滚动保证选中行可见。
- XML 只读节点（注释 / CDATA / PI）可选中查看但不可编辑 / 删除；
  当前行若为只读节点，类型相关快捷键为空操作并在状态行提示。

### D5：`Content-Type` 与发送语义

- `BodyConfig::content_type()`：
  - `Json` → `application/json`
  - `Xml` → `application/xml`
  - `Raw` → 保持现状（显式 `raw_language` 优先，否则按内容探测）
- 显式 json / xml 模式**即使正文为空、含 `{{var}}` 或暂时非法**，
  也固定下发对应 `Content-Type`；这是选择格式的主要收益之一。
- 树编辑每次提交都会同步序列化正文，因此发送 / 保存拿到的永远是最新树文本；
  自定义 `Content-Type` 头仍覆盖内置 body 头；禁用内置头行为不变
  （`HeaderSource::Body`）。
- `Content-Length` 按序列化后正文 UTF-8 字节数计算，与 Raw 相同。
- 发送链路无需新分支：`SendRequest → draft → to_collection_body()` 产出
  `raw + raw_language`，`http_client.body_bytes` 已能生成正确头与字节。
- 发送前不自动改写正文：合法树已经规范；非法键盘草稿不能提交 / 不能发送。

### D6：浏览态与 curl / OpenAPI / 工作区

- 浏览态 body 标签：
  - `[+ body (json)]` / `[+ body (xml)]`（空正文也显示显式类型）；
  - `[+ body (raw)]` / `[+ body (empty)]` 保持现状。
- 浏览态展开 body：
  - `Json` / `Xml`：徽标 `[json]` / `[xml]`，使用与编辑器**同一棵树模型**
    渲染只读树（折叠 / 着色 / 节点路径一致），未加引号的 `{{var}}`
    以 `var` 节点样式显示（红色/告警色，与未定义变量风格一致）；
  - 空正文显示 `(empty)`；解析失败回退纯文本；
  - `Raw` 的自动推断预览行为不变。
- OpenAPI 导入已有 `raw_language: json/xml`，进入 TUI 自动显示为
  `json` / `xml` 模式与树；写回仍是同样的 `raw + options.raw.language`。
- curl 导入已有语言映射；curl 导出 `content_type_of` 在无 `raw_language`
  时除 JSON 外补良构 XML 推断，与 TUI / `http_client` 对齐。
- 工作区 `requests/<id>.json` 无 schema 变化、无需迁移。

### D7：空正文、非法内容与文本回退（生命周期）

树的编辑对象是结构，必须定义状态转换：

1. **打开 / 切到 json 或 xml**：拿当前 `body` 文本 + 格式解析。
   - 合法：进入树编辑，原文本**不立即改写**（只有首次结构改动才序列化）。
   - 空文本：进入树编辑空态，显示一行 `(empty) press a / Enter to add`；
     首次新增时创建根节点（JSON 为 `{}` + 新成员；XML 为根元素）。
     在首次新增前正文保持空串，保存仍只保留 `raw_language`。
   - 解析失败（非占位符原因）：**原文不丢**，显示错误行
     `! invalid JSON: <原因> — editing as text (Ctrl+R reparses)`
     并回退到普通多行文本编辑（`EditField::Body`）让用户修复；
     `Ctrl+R` 或切换格式 / 重进编辑器时重新尝试解析，成功即回到树编辑。
     保存时允许保存（保留错误内容，不阻止），但状态行有 warnings。
   - 超容量 / 超深：同上回退文本并提示 `body too large for tree editor`。
2. **树内编辑提交**：树 → `serialize` → 写回 `body` TextBuffer 文本；
   `body_config().raw`、保存、发送、快照全部读同一份同步后的文本。
   `Snapshot` 纳入 `BodyMode`、`raw_language` 与正文；只改树结构也会判定 dirty。
3. **json ↔ xml 切换**：各自按当前正文重新解析目标格式；当前内容通常不能
   互相解析，此时不自动转换结构，按第 1 条进入目标格式的「错误 + 文本回退」，
   原文保留，用户可修成目标语法后 `Ctrl+R`。
4. **json / xml → raw**：把当前树序列化后的文本交给 `Raw` 的 `TextBuffer`
   （当前已同步），解除固定语言（`raw_language` 回 `None`），回到普通文本编辑；
   **raw → json / xml**：按第 1 条解析当前文本。
5. **json / xml → urlencoded / formdata / file**：序列化文本保留在内存
   `body` buffer（现有切模式不丢文本的行为），切回时重新按第 1 条解析。
6. **粘贴 curl**：`apply_curl` 得到 `BodyConfig::Json/Xml` 后按第 1 条建树；
   curl 里 JSON / XML 文本若合法直接可节点编辑。
7. **Esc / Ctrl+Enter 与 `InlineEdit`**：见 D4.2；校验失败不允许离开或发送。

### D8：不改写原则与同步

- **打开不重排**：现有 JSON / XML 文本即使缩进很丑，打开编辑器 / Esc 不修改
  也不写盘；只有第一次节点改动或类型改动才重新序列化（此时格式化为规范的
  2 空格缩进，属于预期行为）。
- **单一写入点**：所有树变更都必须走 `tree → serialize → body text` 这条
  纯函数路径（建议 `commit_tree_delta` 之类统一入口），禁止多处手拼字符串。
- **原文兜底**：解析失败 / 超大时原 `body` 文本原样保留，不做格式化；
  树只读浏览失败也直接回退文本行。
- **dirty 判定**：`EditorState::snapshot()` 加入 `body_mode`、
  `body_raw_language`、`body` 文本（树序列化后的文本）；纯折叠 / 选中变化
  不算 dirty。

## 三、非目标（本期不做）

- 不新增 Postman 之外的 body `mode` 字符串。
- 不做节点拖拽排序、跨节点复制/粘贴、全局多选、Undo/Redo。
  结构删除与类型转换立即生效（状态行可提示，但本期没有确认弹窗）。
- 不做 JSON Schema / XML Schema 级校验，只做语法级可序列化校验。
- 不做自动给已有文本 pretty-print 的快捷键（树编辑改动时自然规范化）；
  不做与外部剪贴板的树节点粘贴。
- 不把 `html` / `text` / `yaml` 等其它 `raw_language` 提到下拉菜单。
- XML 编辑器只覆盖可解析的良构 XML；HTML / 非良构 XML / 超出容量走文本回退，
  XML 编辑后的空白与属性顺序不保证字节级原样（序列化规范化）。
- 不改响应体查看逻辑。

## 四、改动清单

| 文件 | 改动 |
|---|---|
| 新增 `tui/body_tree.mbt` | 可编辑 JSON/XML 树模型；JSON 标准解析 + 占位符容忍解析；XML → 树适配（prolog/dtd/注释/CDATA/PI）；两套序列化器与转义；节点路径、查找 / 替换 / 插入 / 删除；类型转换与文本校验；容量 / 深度保护；全部纯函数、无 IO |
| 新增 `tui/body_tree_view.mbt`（或放 `editor_view.mbt`） | 编辑态树行渲染（折叠标记、缩进、类型徽标、选中行/格、内联光标、动作行）；产出 `EditorTreeRowTarget` 行目标数组与选中行号，供 `editor_caret_line` 与鼠标命中共用；只读树复用给浏览态 |
| `tui/model.mbt` | `BodyMode` 增加 `Json` / `Xml` 与 `label` / `from_label`；`body_mode_options`；`from_collection` / `to_collection_body` 映射；`content_type` / `is_empty` / `summary_text` / `interpolate` / `resolve_effective_headers` 覆盖新变体；统一 `raw_language` trim+lower |
| `tui/editor.mbt` | 新增 `EditField::BodyTree`；`EditorState` 增加树编辑状态（`BodyTreeEditor?`：mode、树、选中路径、活动格、`InlineEdit`、类型菜单、折叠集、parse error / fallback 标志）；`select_body_index` / 模式切换 / `apply_curl` / 打开请求时初始化或释放树；树操作 API（移动行/格、折叠、增删、类型切换、校验输出、提交内联编辑、序列化同步 body、快照纳入模式/语言）；`body_config()` 与 `snapshot()` 与文本回退衔接；`next_field` / `prev_field` / 焦点上下移动接树 |
| `tui/keys.mbt` | 编辑态按键路由：`Json` / `Xml` 且处于树状态时走树导航 / `InlineEdit` / 类型菜单分支；保留全局 `Esc` 层级（内联编辑 → 取消并回导航；导航 → 保存退出）、`Tab` 提交后离开树、`Ctrl+Enter` 校验后发送；文本回退态走原 `TextBuffer` 按键；新增 `Ctrl+R` 重新解析 |
| `tui/editor_view.mbt` | body 模式行 `[json]` / `[xml]`；`Json` / `Xml` 树视图行生成、空态行、错误提示行、动作行；`editor_caret_line` 返回选中节点行；鼠标命中辅助（行/格/折叠标记/动作行） |
| `tui/app.mbt` | 编辑态 body 鼠标：点击树行 / 折叠标记 / 格 / 动作行、双击进入内联编辑、点击时按校验规则先提交；打开编辑器 body 树初始化；选中格切换与滚动可见性；body 模式下拉选择 json/xml 时建树 |
| `tui/render.mbt` | 编辑态状态行提示按树导航 / 内联编辑 / 类型菜单 / 文本回退分别给键位；`body` 区域高度 / 滚动与树行数配合 |
| `tui/detail_view.mbt` | `body_tab_label` 增加 `(json)` / `(xml)`；`request_lines_for` 增加 Json/Xml 分支；浏览态 Json/Xml 使用共享树模型渲染（占位符/折叠/着色），错误回退纯文本；`raw_body_language_label` 仅服务 Raw |
| `tui/xml_tree.mbt` | 保留只读渲染或改为复用 `body_tree.mbt` 的解析结果；至少与新 XML 模型口径一致（不再两套 trim/解析规则） |
| `curl/emit.mbt` | 无 `raw_language` 时 `content_type_of` 补良构 XML 推断，保持三处探测口径一致 |
| `tui/editor_test.mbt`、`render_test.mbt`、`mouse_click_wbtest.mbt`、`curl_tab_test.mbt`、`xml_tree_test.mbt` 等 | 更新 fixture JSON 请求 `BodyMode::Raw → Json`；下拉按索引选模式改为按 `BodyMode` 查找索引；新增树编辑 / 鼠标 / 渲染用例 |
| `docs/keymap.md`、`README.mbt.md`、`docs/todo.md` | 落地后同步 JSON/XML 树编辑键位、body 类型说明与 todo 勾选 |
| `tui/pkg.generated.mbti` | `moon info` 生成：`BodyMode` 新增公开变体及新增 `pub` 类型的预期接口变化 |

## 五、验证计划与验收标准

新增/覆盖单测（`body_tree.mbt` 纯函数优先，覆盖最细）：

1. **JSON 树模型**
   - 合法 JSON 往返：对象 / 数组 / 字符串转义 / 数字拼写 / bool / null；
     空对象 / 空数组；顺序保持。
   - 占位符：`{"id": {{id}}, "s": "{{s}}"}` 解析后分别是 `Placeholder` 与
     `String`，序列化还原（未加引号 / 保留引号）；字符串内 `{{` 不被误判。
   - 增删改：对象加成员（默认键去重）、数组加元素、改键、改值、删除节点、
     删除后选中回退；根节点删除禁止。
   - 类型转换矩阵：各标量互转与容器互转默认值；`number` 非法文本拒绝提交；
     `var` 非法变量拒绝提交。
   - 超大 / 超深 / 非法 JSON 解析返回错误与回退标志，不 panic。
2. **XML 树模型**
   - `<?xml version="1.0"?>` 声明、DTD、注释、CDATA、PI 保留；元素 / 属性 /
     文本往返；属性与文本转义（`& < > "`）再次解析值不变。
   - 改标签名、改属性名 / 值、加删属性、加删子元素、改文本；根元素不可删；
     非法标签名 / 重复属性拒绝提交。
   - XML 格式化规范化结果有快照 / 断言；非法 XML 与超容量回退文本。
3. **编辑器状态机**
   - 打开 `raw + json/xml` 请求直接进入 `BodyTree` 并选中根；空正文进入空态；
     只打开 + Esc 不修改正文、不 dirty；改动节点后正文同步序列化并 dirty；
     保存 / `to_request_draft` 得到 `raw + json/xml` 与原样保留字段。
   - 导航：`↑↓` 可见行（折叠跳过子节点、动作行可选）、`←→` 切格、
     `Space`/`Enter` 折叠与动作行、`a` 新增、`Ctrl+D` 删除；
     选中行移动时 `editor_caret_line` 正确。
   - 内联编辑：进入 / 输入 / 光标 / 删除 / 提交 / Esc 取消回退；
     非法 number 阻止 `Tab` / 行移动 / 发送并给提示；`Esc` 两次层级正确；
     `Ctrl+Enter` 合法时提交并发送。
   - 类型菜单：打开、上下选、应用、Esc 关闭；转换默认值正确。
   - 模式切换：json ↔ raw、json ↔ xml（错误文本回退）、切到
     urlencoded/formdata 再切回；`apply_curl` 落入 Json/Xml 树；
     非法文本回退后 `Ctrl+R` 修好可回树。
4. **渲染 / 鼠标 / 口径**
   - body 标签 `[+ body (json)]` / `[+ body (xml)]`；树行缩进 / 折叠标记 /
     类型徽标 / 选中行 / 选中格 / 动作行 / 空态 / 错误行 / 文本回退。
   - 鼠标单击折叠、单击格、双击编辑、点动作行新增、点击时校验提交；
     滚动后选中行可见。
   - 浏览态 Json/Xml 徽标、树预览、`{{var}}` 节点样式、折叠一致；
     Raw 自动推断行为不变。
5. **发送 / 导入导出 / 兼容**
   - Json / Xml 固定 `application/json` / `application/xml`，含 `{{var}}` /
     空正文也一样；自定义头覆盖、禁用内置头、`Content-Length` 正确。
   - `http_client` / `mpost run` 端到端头与字节正确；curl 导出头正确；
     OpenAPI / curl fixture 的 json/xml 进来即树编辑；保存 / 重载后模式保持，
     导出 collection 结构仍为 `raw + options.raw.language`。

命令验收：

- `moon check --deny-warn`
- `moon test --target all`
- `moon info && moon fmt`，检查 `.mbti` diff 仅包含预期的 `BodyMode` 新变体、
  `EditField::BodyTree` 与相关公开类型变化。

## 六、风险与注意点

- **两套数据表示同步**：树是编辑态真相、`body` 文本是保存 / 发送 / 快照真相。
  必须单点序列化同步，任何树变更都不能漏；打开时不能无条件重排原文本，
  否则「未修改也 dirty / 改写用户内容」。
- **占位符解析误判**：只处理字符串字面量之外的 `{{...}}`；字符串里的
  `"{{var}}"` 保持字符串节点与引号。容忍解析失败仍回退文本，不能吞内容。
- **XML 规范化副作用**：序列化会统一缩进 / 属性顺序 / 自闭合写法；
  注释、CDATA、PI、声明尽量保留，但不能保证原空白字节级一致，文档与
  状态提示要说明；需要原文时用 raw。
- **按键冲突**：树导航里 `Tab` / `Esc` / `Ctrl+Enter` / 字符输入与现有编辑器
  模态语义有交互；必须严格按层级处理（内联编辑 Esc 先取消，再 Esc 才保存退出），
  并补键位单测，避免误删 / 误退出。
- **容量与递归**：大树 / 深嵌套可能导致递归栈或帧耗时；必须设文本大小、
  节点数、深度上限并回退文本；序列化 / 渲染 / 查找都要遵守同一上限。
- **现有测试与接口**：`BodyMode` 是 `pub(all) enum`，新增变体会让所有穷尽
  `match` 报错（按编译器补齐）；现有测试中 fixture JSON 请求期望
  `BodyMode::Raw`、按索引选模式的断言都会变化；`.mbti` 需确认预期 diff。
- **`raw_language` 两个来源**：json/xml 由 `BodyMode` 派生，
  `body_raw_language` 只保留历史其它语言；避免往返后语言被覆盖或丢失。
