# 自定义 HTTP 方法支持方案

对应 [todo.md](todo.md) / Issue [#92](https://cnb.cool/nrzhangsan/moonbit_post/-/issues/92)：
像 `curl -X` 一样，除 7 个标准方法外还能填任意方法名（`PROPFIND` / `COPY` / `MOVE` / `REPORT` / 私有方法）。

结论先行：**数据层与传输层已经是「任意字符串」，唯一硬卡点在 TUI 编辑器**——`method`
被做成纯下拉枚举，字符输入被直接丢掉。所以这次改动 80% 落在 `tui/`，另需在
`http_client` 补方法名合法性校验（防请求行注入）。

---

## 1. 现状链路（代码事实）

### 1.1 已经通的部分

| 环节 | 位置 | 行为 |
|---|---|---|
| 数据模型 | `collection/types.mbt:163` | `http_method : String`，无枚举约束 |
| 读 collection | `collection/parse.mbt:116` | `string_or(m, "method", "GET").to_upper()`，原样收任意串 |
| 写 collection | `collection/emit.mbt:155` | 原样写回字符串 |
| curl 导入 | `curl/parser.mbt:406` | `-X` / `--request` → `Some(value.to_upper())`，任意方法直接收 |
| curl 推断 | `curl/parser.mbt:485` | 无 `-X` 时：`-G`→GET、`-I`→HEAD、有 body→POST、否则 GET |
| curl 导出 | `curl/emit.mbt:108,152-155` | 非 GET 一律 `curl -X <VERB>` |
| 拼请求行 | `http_client/request.mbt:238` | `self.verb` 直接写进请求行，不查表 |
| 方法大写 | `http_client/request.mbt:117` | `HttpRequest::new` 里 `verb.to_upper()` |
| 请求名/徽标 | `curl/parser.mbt:289`、`tui/detail_view.mbt:850,992`、`tui/render.mbt:1166` | 都按字符串取大写渲染 |

即：从 `-X PROPFIND` 导入到真正发出 `PROPFIND /path HTTP/1.1`，链路是通的。

### 1.2 有语义依赖的四处（需要跟着定规则）

1. **`Content-Length: 0`**：`http_client/request.mbt:211-213` 与 `tui/model.mbt:1187,1201,1217`
   只在 `POST` / `PUT` / `PATCH` 且无 body 时补 `Content-Length: 0`；
   有 body 时按实际长度补，与 method 无关。 ⇒ 自定义方法**带 body 时正常**，
   不带 body 时不会补 `Content-Length: 0`。
2. **重定向**：`http_client/client.mbt:182-191`，只有 `307/308/GET/HEAD` 保留 verb，
   其余（含自定义方法）在 301/302/303 一律降级成 `GET` 并丢 body。
3. **响应 body 判定**：`http_client/response.mbt:263-269`，只有 `HEAD` 当空 body。
4. **TUI 内置头预览**：`tui/model.mbt:1187` 同上第 1 条。

### 1.3 硬卡点：TUI 编辑器把 method 锁成 7 项下拉

| 断点 | 位置 | 现象 |
|---|---|---|
| 候选枚举 | `tui/editor.mbt:124` `http_method_options()` | 固定 7 项 `GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS` |
| 字符输入被挡 | `tui/editor.mbt:55` `EditField::is_select()` 含 `Method`；`tui/keys.mbt:958` | `Char(ch)` 分支对 `is_select()` 字段直接丢弃 ⇒ 打不进去字 |
| 无输入缓冲 | `tui/editor.mbt:1043` `buffer(Method)` | 返回一个临时空 `TextBuffer`，即使放行输入也写不进去 |
| `←→` 只轮转 | `tui/keys.mbt:902,916` → `editor.mbt:776,806` `cycle_next/prev` | 用 `cycle_option`（`editor.mbt:143`），**当前值不在候选里就回退成 `GET`** ⇒ 自定义方法被一次方向键抹掉 |
| 下拉菜单同样兜底 | `editor.mbt:834-844` `open_method_menu`、`875-884` `select_method_index` | 高亮下标找不到就取 0，开菜单再回车会静默变成 `GET` |
| 菜单吃键 | `tui/keys.mbt:783-799` | 菜单打开时除 `Esc/Tab/↑↓jk/Enter/Space` 全吞掉 |
| 粘贴丢弃 | `tui/app.mbt:1620-1646` | `Method` 落进 `other =>` 分支，写进临时 buffer 后丢失 |
| 下拉高度固定 | `tui/render.mbt:1328-1338` | 高度 = `options.length() + 2`，加项要同步 |
| 状态栏提示 | `tui/render.mbt:962` | `Method` 被特意排除在通用 is_select 提示之外 |

---

## 2. 目标与非目标

**目标**

- 编辑态里可以直接键入任意方法名（`PROPFIND`、`COPY`、`MOVE`、私有方法），
  同时保留原有 7 项下拉的快速选择。
- 方法名受校验：非空、token 字符集、长度上限、统一大写；非法值不落盘、不发出。
- 自定义方法在 curl 导入导出、collection 读写、列表/详情/状态栏显示、发送链路全通。
- 不引入请求行注入：`\r` / `\n` / 空格 / 控制字符一律拒绝，且在 `http_client` 兜底。

**非目标**

- 不给 `PROPFIND` 之类补 WebDAV 专用语义（如 `Depth` 头、多状态响应体解析）。
- 不引入方法名自动补全联想。
- 不改 OpenAPI 导入的 8 个 method 键（`openapi/to_collection.mbt:107`），
  那是规范约定的固定集合。

---

## 3. 实现方案

### 3.1 `http_client`：方法名归一化与校验（新增）

`http_client/request.mbt`：

```
/// 方法名合法字符：RFC 7230 tchar
/// !#$%&'*+-.^_`|~ DIGIT ALPHA
pub fn normalize_http_method(raw : String) -> String   // trim + to_upper
pub fn is_valid_http_method(m : String) -> Bool        // 1..=32 字符，全为 tchar
```

- `HttpRequest::new` 保持 `to_upper()`（不破坏现有调用），
  另在 `send` 之前（或 `to_bytes` 入口）校验，失败抛新增错误：
  `HttpError::InvalidMethod(String)`，`Show` 文案 `invalid method: <值>`
  （`http_client/error.mbt` 里跟 `InvalidUrl` 一个风格）。
- 上限 **32**：够 `PROPFIND` / `MKCOL` / `VERSION-CONTROL` 这类，也堵超大垃圾串。

**`Content-Length: 0` 规则**：`has_method_body()`（`request.mbt:211`）扩成
「已知带体语义的方法」`POST/PUT/PATCH`；自定义方法**不自动补 0**——
`PROPFIND` 不带 body 时按原样发（无 `Content-Length`，对端按 `Connection: close` 定界）；
带 body 时由现有 `Some(body)` 分支按长度补，语义正确。`tui/model.mbt:1187/1201/1217`
三处内置头预览同步这一判断（抽一个共用函数，别再复制三份）。

**重定向**：`client.mbt:182` 的 `preserve` 增加
`|| !is_valid_http_method(current.verb)` 不行——自定义方法也是合法 tchar。改为：
`preserve` 里加上「非 7 个标准方法」的判定，即自定义方法与 `307/308` 一样保留 verb，
301/302/303 对自定义方法**不降级**（对接 `curl -X` 语义：用户显式指定就要保留）。
标准 `POST/PUT/DELETE` 的 301/302/303 行为不变，避免破坏既有用例。

### 3.2 `tui`：`Method` 从「纯下拉」改成「可输入的下拉」

**状态**：把 `EditorState.verb : String` 换成 `method : TextBuffer`
（`tui/editor.mbt:385`）。新增访问器：

```
pub fn EditorState::verb(self : EditorState) -> String {
  normalize_http_method(self.method.text())
}
```

调用点（`editor.mbt`、`editor_view.mbt`、`app.mbt` 共约 30 处）全部
`editor.verb` → `editor.verb()`；`from_prepared` / `blank` / `apply_curl`
写入改成 `editor.method.set_text(...)`。

**字段属性**：

- `EditField::is_select()` 去掉 `Method`（`editor.mbt:55`）。
- `buffer(Method)` 返回 `self.method`（`editor.mbt:1043`），字符输入随之自然生效
  （`keys.mbt:958` 的 `!is_select()` 门就放行了）。
- `keys.mbt:694-736` 的 `a` / `e` / `u` / `k` / `w` 快捷键从 `!is_select()` 门里受益，
  Method 上可正常行首/行尾/删词（与 Url 一致），符合预期。

**键位**（写进 `docs/keymap.md`）

| 键 | Method 字段上的行为 |
|---|---|
| 字符 | 直接输入；非法字符（空格、`\r\n`、控制符、非 tchar）丢弃并给状态栏红字提示 |
| `←` / `→` | 输入框内移光标（**不再轮转候选**，与 Url 一致） |
| `Space` / `Enter` / `↓` | 展开下拉（7 项常规方法 + 若有当前自定义值则追加一行标 `*` 显示） |
| 下拉里 `↑↓` / `Enter` / `Esc` | 选择 / 应用 / 关闭（现有 `keys.mbt:783-799` 不变） |
| 下拉打开时键入字符 | 关闭下拉并把字符插进输入框（当前是 `_ => ()` 全吞，需补一条） |
| `Esc` | 保存并退出编辑；方法非法或为空则拦住退出，给红字（见下） |

**校验时机**：在 `commit_editor`（`tui/keys.mbt:857,1268` 等入口）里，落盘前校验：

- 空串 → 回退 `GET`（与 `collection/parse.mbt:116` 默认一致），不报错。
- 非法字符 / 超长 → 复用设置浮层那套 `to_draft() -> Err(message)` 风格：
  `state.set_status("invalid method: 只能 token 字符且 ≤32 位", error=true)`，编辑态保留。

**下拉相关**：

- `cycle_option`（`editor.mbt:143`）不再被 Method 用；若保留 `cycle_next/prev`
  的 Method 分支，改成「在 7 项里找当前值的下标，找不到就保持原值」，避免被抹成 `GET`。
- `open_method_menu` / `select_method_index` 的「找不到取 0」也要改成
  `idx = -1` 语义：菜单里高亮无、回车不动作；或直接删掉这条兜底。**这是当前最危险
  的静默改值路径**，必须一起修。
- `method_dropdown_rect` 高度继续按 `options.length() + 2` 算，无需改。

### 3.3 渲染

- `tui/editor_view.mbt:199` `method_pill_width` 已按实际宽度算，`[PROPFIND]` 撑开即正确，
  URL 预算跟着缩，无需改。
- `tui/render.mbt:332` 列表行 `pad_to_width(item.http_method, 4)`：
  方法名超 4 列时 `pad_to_width` 原样返回，**该行会错位**。改成固定 8 列徽标 +
  超长截断（`PROPFIND`→`PROPFIN…` 或直接截到 7 加 `…`）。
- 详情行、状态栏徽标（`detail_view.mbt:850/992`、`render.mbt:1166`）已经是字符串直出，不动。

### 3.4 curl 互通

- 导入：`curl/parser.mbt:406` 已通；补一条测试 `-X PROPFIND`。
- 导出：`curl/emit.mbt:152` 已通（非 GET 都写 `-X`），补测试。
- 校验失败（如 `-X "BAD VERB"` 带空格）→ 沿用 curl parser 的报错路径返回解析失败。

### 3.5 测试

`tui/editor_test.mbt`：

- Method 上键入 `PROPFIND` → `editor.verb() == "PROPFIND"`，`to_draft().http_method` 一致。
- 非法字符（空格、`\n`）被丢弃；超 32 位被拦。
- 已有自定义方法时按 `←→` / 开菜单 / 回车，**不会**被改成 `GET`（回归 `cycle_option` 兜底）。
- 粘贴文本进 Method 能进缓冲（回归 `app.mbt:1620` 分支）。
- 空方法保存回退 `GET`。

`collection/`、`curl/`、`http_client/`：

- `parse` / `emit` 往返 `PROPFIND`。
- `curl -X PROPFIND` 导入导出往返。
- `HttpRequest::to_bytes` 首行是 `PROPFIND / HTTP/1.1`；
  `HttpRequest::new("PROPFIND", ...)` 无 body 时不带 `Content-Length`，有 body 时带正确长度。
- 非法方法（含 `\r\n`）→ `InvalidMethod` 错误，不产出字节流。

### 3.6 文档同步

- 本文件入库；`docs/README.md` 索引补一行（顺带把漏收的几篇补上）。
- `docs/keymap.md`：`method` 由「下拉选择框」改为「可输入下拉」，键位表照 3.2 更新。
- `docs/security.md`：新增方法名上限 32、tchar 字符集、报错文案 `invalid method: ...`。
- `docs/curl-import.md`：明确任意 `-X` 方法与导出口径。
- `README.mbt.md`：能力表里的 method 描述。

---

## 4. 改动文件清单

| 文件 | 改动 |
|---|---|
| `http_client/request.mbt` | `normalize_http_method` / `is_valid_http_method`；`has_method_body` 口径 |
| `http_client/error.mbt` | 新增 `InvalidMethod(String)` + `Show` 文案 |
| `http_client/client.mbt` | `send` 前校验；重定向对自定义方法保留 verb |
| `tui/editor.mbt` | `verb : String` → `method : TextBuffer` + `verb()`；`is_select` 去 `Method`；`buffer(Method)`；`cycle_option` / `open_method_menu` / `select_method_index` 兜底修正 |
| `tui/keys.mbt` | 下拉打开时键入字符关闭菜单并插入；`commit_editor` 校验 |
| `tui/app.mbt` | 粘贴分支 Method 落到 `method` 缓冲 |
| `tui/render.mbt` | 列表方法徽标定宽 8 + 截断 |
| `tui/model.mbt` | `Content-Length: 0` 判断抽共用函数 |
| `docs/*` | 见 3.6 |

---

## 5. 风险与兼容

- **请求行注入**：`request.mbt:238` 是裸拼字符串，allowed 字符集必须在
  `http_client` 层兜底，不能只靠 TUI 输入过滤（curl 导入、collection 文件都能带入任意串）。
- **静默改值**：`cycle_option` / `select_method_index` 两处「找不到取 0」是现存 bug，
  自定义方法一落地就会踩，必须同步修。
- **列表错位**：4 列徽标假设，不改会随自定义方法出现错行。
- **重定向语义变更**：只放宽「非标准方法」，标准方法保持原状，避免破坏现有用例。
- **`verb` 字段重命名**：约 30 处调用点，机械替换，`moon info` 看 `.mbti` 变化确认无外部影响。

---

## 6. 落地记录（收口那轮）

按 §3 把剩余 4 处边界补完，实际落地与上面方案的差异记在这里：

| 项 | 落地结果 |
|---|---|
| 方法名校验 | 新增 `collection/method.mbt`（`max_http_method_len` / `is_http_method_tchar` / `normalize_http_method` / `is_valid_http_method`），`http_client` 与 `tui` 各 re-export 一份，口径只此一处 |
| `http_client` | `normalize_http_method` / `is_valid_http_method` 成为公开函数；`HttpRequest::new` 走 normalize；`validate_request_head` 非法时抛新增 `HttpError::InvalidMethod(String)`，`Show` 文案 `invalid method: <值>` |
| `tui` 字段 | `EditorState.verb : String` → `verb_buf : TextBuffer`，新增 `verb()`（空串兜底 `GET`、大写）/ `verb_error()`；`is_select()` 去掉 `Method`，`buffer(Method)` 返回真实缓冲 |
| `←→` | 不再轮转：`Method` 已是文本字段，`←→` 走 `active_buffer().move_left/right`（光标可编辑）；`cycle_next/prev` 的 Method 分支改为 `cycle_method`：当前值不在 7 项候选里就**不动** |
| 方法菜单 | `open_method_menu` 找不到下标给 `-1`（无高亮），`select_method_index` 越界不动值；菜单打开时键入字符 **关闭菜单并把字符插进缓冲**，Backspace 关菜单并删一个字符；`j/k` 不再当菜单导航（方法名里的合法字母） |
| 粘贴 | `handle_paste` 增加 `EditField::Method` 分支 → `insert_verb_text`（只留 tchar、转大写、截 32 位） |
| 保存校验 | `commit_editor` 前置 `verb_error()`：非法 / 超长 **留在编辑态** + 状态行红字（`invalid method: <值>（只能 tchar 字符且 ≤32 位）`）并把焦点挪回 `method`；空串仍回退 `GET` 不报错 |
| 列表徽标 | `method_badge_width(view)`：标准方法 4 列，出现自定义方法时整列放宽到最长那条（上限 8 列，超长截断），同列对齐 |
| 渲染 | 聚焦 `Method` 时按缓冲 + 光标画（与 `url` / `name` 一致），`url_caret_at_col` 用实际方法宽度算预算 |
| 文档 | `docs/keymap.md` 的 method 说明与 `←→` / `Space` 行同步；`docs/security.md` 新增方法名上限行与注入行 |

语义口径**未改**（仍是保守版本）：`Content-Length: 0` 只给 POST/PUT/PATCH；301/302/303 重定向自定义方法降级 GET。

测试：`tui/editor_test.mbt`（键入自定义方法 / 非法字符丢弃 / `←→`+菜单不改值 / 粘贴进缓冲 / 保存前拦截 / `append_verb_char` 边界）、`tui/render_test.mbt`（列表徽标对齐）、`http_client/request_test.mbt` + `client_test.mbt`（`PROPFIND` 请求行、无 body 不补 `Content-Length: 0`、`InvalidMethod`、32 位上限）、`curl/curl_test.mbt`、`collection/parse_test.mbt`。
