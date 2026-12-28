# 超大响应内容显示与交互设计方案

## 1. 背景与根因分析

以请求 `https://www.bilibili.com/video/BV1rZ1ozfEcS/...` 为例，服务端返回 `Content-Encoding: gzip`，解压后响应体约为 **801 KB**（共 562 行，其中第 1 行 816 字节，第 5 行单行长达 **676,398 字节**）。当前实现存在以下四个核心问题：

1. **TUI 预览硬截断在 64 KB**
   - `tui/detail_view.mbt` 中 `max_body_preview_bytes = 65536`，`body_preview_text` 只截取前 64 KB。
   - 对于压缩排版的 HTML，前 64 KB 仅包含约 5 个换行符，加上截断提示行一共只有 6 行，无法继续向下浏览后续 700KB+ 内容。
2. **渲染层单行横向硬截断**
   - `tui/render.mbt` 的 `draw_response_pane` 通过 `write_spans` 绘制文本，遇到面板右边界（如 57 列）即停止，既无软折行（soft wrap），也无水平滚动（`hscroll`）。
   - 超长单行在屏幕上只能看到前 ~57 列，其余内容完全不可见。
3. **非 JSON 行无法水平移动**
   - `tui/keys.mbt` 在 `Focus::Response` 下将 `←`/`→`（`h`/`l`）固定绑定到 `Action::Collapse` / `Action::Expand`（`toggle_fold_at_cursor()`），对 HTML/纯文本行无任何效果。
4. **每帧/每次按键全量重算**
   - `AppState::pane_content_length` 与 `draw_response_pane` 每次都重新调用 `response_lines_for`（重新 UTF-8 解码、`try_json_parse`、`split("\n")`）。若直接放大预览字节上限，会导致每次移动光标严重卡顿。

---

## 2. 总体设计

采用 **「行缓存 + 视觉软折行 / 水平滚动 + 分段按需加载 + 交互提示」** 四层方案：

### 2.1 响应行缓存（Response Line Cache）
- **目标**：将光标移动与重绘的复杂度从 $O(N)$ 降到 $O(1)$。
- **机制**：
  - 在 `AppState` 中维护缓存结构（记录 `response` 引用/版本、`response_view`、`preview_limit`、`wrap_enabled`、`wrap_width`、`folds` 变更版本号以及生成的 `Array[DetailLine]`）。
  - 仅在收到新响应、切换选中请求、切换 `response_view`（`r`）、折叠/展开 JSON、切换折行或调整预览字节上限/面板宽度时失效重算。
  - `pane_content_length(PaneId::Response)` 与 `draw_response_pane` 复用同一份缓存行。

### 2.2 长行显示：软折行（Soft Wrap）与水平滚动（Horizontal Scroll）
- **软折行（默认开启，可按 `w` 切换）**：
  - 在 `Response` 面板绘制或构建缓存行时，按可用内容宽度（`pane.inner_width() - 2`，为选中行前缀 `"> "` 留出 2 列）对超长行进行按 grapheme/显示宽度的视觉折行。
  - 折行后的每一视觉行保留原行的 `fold_path`（仅首行或整组共用，保证 JSON 折叠依然可用），使 `↑`/`↓`/`j`/`k`/`PgUp`/`PgDn` 能够逐段浏览超长 HTML 行。
- **水平滚动（`response_hscroll`）**：
  - 当关闭软折行（`w` 切为不折行）或行宽仍超出可视区域时，在 `Focus::Response` 下：
    - 若当前光标行存在 `fold_path`（JSON 可折叠节点），`←`/`→`（`h`/`l`）继续执行折叠/展开；
    - 若当前光标行无 `fold_path`（HTML/纯文本），`←`/`→`（`h`/`l`）改为左右调整 `response_hscroll`（每次步进 8 列，Home/`0` 归零），`write_spans_with_offset` 跳过前 `hscroll` 列后绘制。

### 2.3 超大响应体分段按需加载（Chunked Preview）
- **初始上限保持轻量**：默认初始预览上限为 `max_body_preview_bytes`（64 KB），保证收到 800 KB 响应时首帧秒开。
- **按需扩充窗口**：
  - 在 `AppState` 中维护 `response_preview_bytes : Int32`（默认 `65536`，切换请求或收到新响应时重置）。
  - 当 `outcome.size() > response_preview_bytes` 时，尾部截断提示显示当前进度与操作提示，例如：
    `…已显示 64 KB / 782 KB，按 m 加载更多 (+64 KB)`。
  - 在 `Focus::Response` 下按 `m`（LoadMore）时，将 `response_preview_bytes` 增加 `65536`（上限到 `outcome.body.length()`），触发缓存失效并重算，用户可连续加载直到看完 700KB+ 全部内容。
- **UTF-8 边界对齐**：
  - 对 `outcome.body[:n]` 切片时，若截断位置落在 UTF-8 多字节字符中间（后续字节为 `0x80..0xBF`），向前回退最多 3 字节对齐到完整字符边界，避免末尾出现乱码 `U+FFFD`。
- **超大文本 JSON 解析保护**：
  - 当预览文本超过一定阈值（如 `262144` 字节 / 256 KB）或首字符明显不是 `{`/`[` 时，直接跳过昂贵的 `try_json_parse`，按纯文本渲染，防止大文件卡顿。

### 2.4 焦点与状态提示
- 在 `on_send_done` 时若响应较大或已截断，可在状态行给出简短提示（如 `200 OK · 782 KB · 3 focus response`），提示用户按 `3` 或点击响应区移动光标。
- 在 `Response` 面板帮助栏（`?`）补充 `w wrap`、`m more` 的键位说明。

---

## 3. 分步实施计划

1. **Step 1**：保存本设计文档至 `docs/large-response-design.md`。
2. **Step 2**：在 `tui/app.mbt` 中实现响应行缓存（`ResponseLinesCache`）与 `response_preview_bytes` / `response_wrap` / `response_hscroll` 状态管理。
3. **Step 3**：在 `tui/detail_view.mbt`、`tui/text_line.mbt`、`tui/render.mbt` 中实现 UTF-8 边界对齐预览、软折行（`wrap_detail_lines`）、水平偏移绘制（`write_spans_offset`）以及分段加载提示。
4. **Step 4**：在 `tui/keys.mbt` 中接入 `w`（切换折行）、`m`（加载更多）、以及非折叠行下 `←`/`→`/`h`/`l` 水平滚动。
5. **Step 5**：补充单元测试（覆盖 100KB+ 单行折行、水平滚动、分段加载、UTF-8 边界对齐），运行 `moon info && moon fmt && moon test` 验证全部测试通过。
