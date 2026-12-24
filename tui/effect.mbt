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
  headers : Array[(String, String)]
  body : String?
}

///|
/// 要后端做的事。
#derive(Eq, Debug)
pub(all) enum Effect {
  /// 列可导入的候选文件（`i` 打开选择器时）
  ListFiles
  /// 保存一条请求（`id` 为空 = 新建）
  SaveRequest(RequestDraft)
  /// 删一条原生请求
  DeleteRequest(String)
  /// 导入一份文件（collection / openapi）进工作区
  ImportFile(String)
  /// 写工作区变量（env 编辑器）
  SaveVariables(Array[(String, String)])
}

///|
/// 后端回执：能换掉数据源就把新 collection 带回来；`message` 是给状态行的一句话，
/// 失败放 `error`（状态行标红）。
pub(all) struct EffectOutcome {
  collection : @collection.Collection?
  files : Array[String]
  message : String
  error : String?
}

///|
pub fn EffectOutcome::done(
  collection~ : @collection.Collection? = None,
  message~ : String = "",
) -> EffectOutcome {
  { collection, files: [], message, error: None, }
}

///|
pub fn EffectOutcome::failed(message : String) -> EffectOutcome {
  { collection: None, files: [], message: "", error: Some(message), }
}

///|
pub fn EffectOutcome::listing(files : Array[String]) -> EffectOutcome {
  { collection: None, files, message: "", error: None, }
}

///|
/// 工作区后端：由 `cmd/main` 注入（它知道工作区根目录与 `.mpost/` 怎么落盘）。
pub type Backend = async (Effect) -> EffectOutcome
