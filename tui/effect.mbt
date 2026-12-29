///|
/// 工作区副作用：`tui` 包不碰 IO，所有读写磁盘的动作都编成一个 `Effect` 交给
/// 注入的 `Backend`（与发送请求的 `Sender` 一个路子）。
///
/// 分工与发送一致：`keys.mbt` / 文本态只把 `pending_effect` 置上（纯状态机，
/// 可单测），`run_app` 消费它、在独立 task 里跑 `Backend`，结果作为事件回到
/// 主循环。后端做完一件事把**新的 collection** 一起带回来，TUI 直接换数据源，
/// 省得自己维护一份和工作区并行的内存模型。

///|
/// 交给后端保存的一条请求：编辑器 / 新建的产物。
#derive(Eq, Debug)
pub(all) struct RequestDraft {
  /// `None` 表示新建（id 由后端生成）
  id : String?
  name : String
  http_method : String
  url : String
  query_params : Array[(String, String)]
  headers : Array[(String, String)]
  header_items : Array[HeaderItem]
  body : String?
  body_config : BodyConfig
  auth : AuthConfig
}

///|
/// 要后端做的事。
#derive(Eq, Debug)
pub(all) enum Effect {
  /// 列可导入的候选文件（`i` 打开选择器时）
  ListFiles
  /// 列可用于 `file` / `formdata` 请求体的当前目录文件
  ListBodyFiles
  /// 保存一条请求（`id` 为空 = 新建）
  SaveRequest(RequestDraft)
  /// 删一条原生请求
  DeleteRequest(String)
  /// 导入一份文件（collection / openapi / curl 文本文件）进工作区
  ImportFile(String)
  /// 把一段粘贴进来的 curl 命令直接落成原生请求（不写 imports/ 快照）
  ImportCurl(String)
  /// 写工作区变量（env 编辑器）
  SaveVariables(Array[(String, String)])
  /// 写 `workspace.json` 的 `settings` 段（设置浮层）
  SaveSettings(SettingsDraft)
  /// 写剪贴板（`y` 复制 curl 命令）：`run_app` 就地消费，不落到后端
  CopyText(String)
}

///|
/// 后端回执：能换掉数据源就把新 collection 带回来；`message` 是给状态行的一句话，
/// 失败放 `error`（状态行标红）。
///
/// `focus_id` 是「换完数据源之后光标该落在哪条请求上」：新建 / 编辑保存时就是
/// 那条请求的 id。没有它的话换树后只能按旧 id 找，新建的请求光标落不到自己身上，
/// 接着按 Enter 发出去的是原来那一条——「新增了用不了」就是这么来的。
pub(all) struct EffectOutcome {
  collection : @collection.Collection?
  files : Array[String]
  message : String
  error : String?
  focus_id : String?
}

///|
pub fn EffectOutcome::done(
  collection~ : @collection.Collection? = None,
  message~ : String = "",
  focus_id~ : String? = None,
) -> EffectOutcome {
  { collection, files: [], message, error: None, focus_id, }
}

///|
pub fn EffectOutcome::failed(message : String) -> EffectOutcome {
  {
    collection: None,
    files: [],
    message: "",
    error: Some(message),
    focus_id: None,
  }
}

///|
pub fn EffectOutcome::listing(files : Array[String]) -> EffectOutcome {
  { collection: None, files, message: "", error: None, focus_id: None, }
}

///|
/// 工作区后端：由 `cmd/mpost` 注入（它知道工作区根目录与 `.mpost/` 怎么落盘）。
pub type Backend = async (Effect) -> EffectOutcome
