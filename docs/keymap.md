# 键位与鼠标操作

`mpost` 全屏 TUI 的完整键盘与鼠标操作说明。启动方式见 [README](../README.mbt.md)，整体方案见 [design.md](design.md)。

## 键盘

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 请求列表 / 详情滚动（详情焦点下移光标，`←→` 折叠 JSON 节点） |
| `←→ h l` | 折叠 / 展开、在面板间切换焦点 |
| `Tab / Shift+Tab` | 切焦点 |
| `Enter` | 发送当前请求（编辑器里是下一字段 / body 换行） |
| `e` | 编辑请求（name / method / protocol / uri / headers / body，`Ctrl+S` 保存、`Esc` 取消） |
| `a`（`n` 同义） | 新建请求（进编辑器，`Ctrl+S` 落到 `.mpost/requests/<id>.json`，保存后光标落到新请求上） |
| `d` | 删除当前请求（幂等二次确认：`y` 确认，其它键取消） |
| `i` | 导入文件（collection / OpenAPI）：敲路径，或 `↑↓` 挑候选后 `Enter` |
| `v` | 编辑环境变量（`KEY=VALUE` 多行文本，`Ctrl+S` 写回 `workspace.json`） |
| `s` | 切换响应视图（body / headers / raw） |
| `/` | 过滤请求（`Enter` 保留过滤、`Esc` 清空） |
| `?` | 帮助浮层 |
| `q` / `Ctrl+C` / `Esc` | 退出（浮层 / 编辑器 / 过滤态下 `Esc` 只关那一层） |

## 请求面板的排版

右侧 `request` 面板一行一条请求，下面是按节摊开的表：

```
[POST] http://127.0.0.1:8080/auth/login
- headers (2)
Content-Type   application/json
Authorization  Bearer {{token}}

- body
{ "user": "a" }

- response   [view: body] (s to switch)
200 OK  12ms  5 B
```

- 第一行：`[请求方式] 协议://uri`（方式不是自由文本，是下拉里挑的）
- `- headers (n)`：两列表，key 列按最长的键补齐宽度（上限 24 列），值里留着
  `{{var}}` 的标红
- `- body`：正文；空 body 压成一行 `- body (empty)`
- `- response`：状态码 + 耗时 + 大小，下面接响应体（`s` 切 body / headers / raw）

## 新建请求的默认值

- 请求方式默认 `GET`（下拉可选 `GET POST PUT PATCH DELETE HEAD OPTIONS`）
- 协议默认 `https`（下拉可选 `https / http / (as-is)`）；`(as-is)` 表示不改写
  url 原文里的协议，`{{baseUrl}}/login` 这种保持原样
- 编辑已有请求时，原 url 里的 `http://` / `https://` 会被拆进协议下拉，
  编辑器里只显示协议之后的部分

## 鼠标

采用 SGR 鼠标跟踪：

| 操作 | 动作 |
|---|---|
| 左键点请求树行 | 落光标；文件夹行顺带折叠 / 展开 |
| 左键点详情面板行 | 焦点切到详情并落详情光标（`>` 标记） |
| 右键点文件夹 / 详情 JSON 节点 | 折叠 / 展开（`+` / `-` 标记） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 切焦点 / 反向切焦点 |
| 滚轮（列表 / 详情区） | 列表走行 / 详情移光标 |
| 单击（帮助浮层开着时） | 关浮层，不穿透到下面的面板 |

点边框、标题行、状态行不算点中；编辑器 / 过滤输入态 / 导入选择器 / env 编辑器 /
删除确认这些模态态下鼠标不穿透。

## 模态态

| 场景 | 键 |
|---|---|
| 请求编辑器（`e` / `a`） | `Tab` `↑↓` 换字段、`Enter` 下一字段（body 里换行）、`←→` / `Space` 在 method / protocol 的下拉候选里轮转、`Ctrl+S` 保存、`Esc` 取消 |
| 导入选择器（`i`） | 直接敲路径（优先于候选）、`↑↓` 挑候选、`Enter` 导入、`Esc` 取消 |
| env 编辑器（`v`） | 多行文本、`Enter` 换行、`Ctrl+S` 保存、`Esc` 取消 |
| 删除确认（`d`） | `y` 确认，其它键取消（`q` 也只取消、不退出） |
