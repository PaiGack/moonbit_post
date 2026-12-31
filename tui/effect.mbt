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
  /// 新建请求挂到哪个文件夹节点（`None` = 顶层）；编辑已有请求时后端保留原位
  parent_id : String?
  name : String
  http_method : String
  url : String
  query_params : Array[(String, String)]
  headers : Array[(String, String)]
  header_items : Array[HeaderItem]
  /// 编辑器打开时已存在的自定义请求头 key（用于删除禁用头后防复活）
  header_baseline : Array[String]
  /// 被用户显式禁用的内置默认请求头名称（小写，随请求文件落盘）
  disabled_builtins : Array[String]
  body : String?
  body_config : BodyConfig
  auth : AuthConfig
  /// WebSocket 发送输入行的内容（随请求文件落盘，见 `collection/websocket.mbt`）
  ws_message : String
  /// WebSocket 预设消息
  ws_presets : Array[String]
  /// 单请求设置（写入请求文件的 `x-mpost-settings`）
  request_settings : @collection.RequestSettings
}

///|
/// 结构化导入摘要（导入完成后弹窗展示请求数、文件夹数、环境数与脚本/引用警告）。
#derive(Eq, Debug)
pub(all) struct ImportSummary {
  requests : Int32
  folders : Int32
  environments : Int32
  assertions : Int32
  warnings : Array[String]
}

///|
/// 带 Secret 标记的变量条目（用于结构化编辑与持久化 `type: "secret"`）。
#derive(Eq, Debug)
pub(all) struct EnvVarItem {
  key : String
  value : String
  secret : Bool
}

///|
/// 要后端做的事。
#derive(Eq, Debug)
pub(all) enum Effect {
  /// 列可导入的候选文件与子目录（`o` 打开选择器时）；参数为相对工作区根的目录，`""` 表示根
  ListFiles(String)
  /// 列可用于 `file` / `formdata` 请求体的当前目录文件与子目录；参数为相对当前工作目录的目录，`""` 表示当前目录
  ListBodyFiles(String)
  /// 保存一条请求（`id` 为空 = 新建）
  SaveRequest(RequestDraft)
  /// 删一条原生请求
  DeleteRequest(String)
  /// 新建空文件夹：`parent_id` 为空表示顶层
  CreateFolder(String?, String)
  /// 重命名文件夹（id 为 `dir-...`）
  RenameFolder(String, String)
  /// 移动节点（文件夹或请求）到另一个文件夹节点（`None` = 顶层）
  MoveNode(String, String?)
  /// 删除文件夹节点（连同子树）
  DeleteFolder(String)
  /// 导入一份文件（collection / openapi / curl 文本文件）进工作区
  ImportFile(String)
  /// 把一段粘贴进来的 curl 命令直接落成原生请求（不写 imports/ 快照）
  ImportCurl(String)
  /// 写工作区变量（env 编辑器）：pairs + 打开编辑器时的启用 key 基线
  SaveVariables(Array[(String, String)], Array[String])
  /// 写工作区变量（结构化条目，含 `secret` 标记）
  SaveVariableEntries(Array[EnvVarItem], Array[String])
  /// 列环境文件与管理器快照（`v` 打开时）
  ListEnvs
  /// 切激活环境（`None` = 清空 `active_env`）
  ActivateEnv(String?)
  /// 保存某个环境文件：name, pairs, baseline
  SaveEnv(String, Array[(String, String)], Array[String])
  /// 保存某个环境文件（结构化条目，含 `secret` 标记）
  SaveEnvEntries(String, Array[EnvVarItem], Array[String])
  /// 删一个环境文件（删 active 环境时同时清 `active_env`）
  DeleteEnv(String)
  /// 写 `workspace.json` 的 `settings` 段（workspace 设置浮层）
  SaveSettings(SettingsDraft)
  /// 写剪贴板（`y` 复制 curl 命令）：`run_app` 就地消费，不落到后端
  CopyText(String)
  /// 读取某请求的历史文件（request_id 为裸 `req-...`）
  LoadHistory(String)
  /// 读取工作区全部请求的历史并合并倒序（顶栏 `[History]`）
  LoadAllHistory
  /// 追加一条历史记录（request_id 为裸 `req-...`）
  RecordHistory(String, @history.HistoryEntry)
}

///|
/// 环境类 effect 的种类（回执带上它，失败时也能清 `env_busy`）。
#derive(Eq, Debug)
pub(all) enum EnvOp {
  ListOp
  ActivateOp
  SaveOp
  DeleteOp(String)
}

///|
/// 环境类 effect 的回执：`info` 成功时是最新列表，失败为 `None` 沿用旧缓存。
#derive(Eq, Debug)
pub(all) struct EnvOutcome {
  op : EnvOp
  info : EnvInfo?
}

///|
/// 历史类 effect 的种类。
#derive(Eq, Debug)
pub(all) enum HistoryOp {
  RecordOp
  LoadOp
  LoadAllOp
}

///|
/// 历史类 effect 的回执：`request_id` 始终是裸 `req-...`。
#derive(Eq, Debug)
pub(all) struct HistoryOutcome {
  op : HistoryOp
  request_id : String
  ok : Bool
  entries : Array[@history.HistoryEntry]
  warning : String?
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
  /// 候选列表对应的当前目录绝对路径（供选择器标题显示；空串表示未知）
  directory : String
  message : String
  error : String?
  focus_id : String?
  /// 环境类 effect 的回执（含失败，`info == None`）；`None` = 非环境 effect
  envs : EnvOutcome?
  /// 导入完成后的结构化摘要（供导入摘要浮层展示）
  import_summary : ImportSummary?
  /// 历史类 effect 的回执（含失败，`ok == false`）；`None` = 非历史 effect
  history : HistoryOutcome?
}

///|
pub fn EffectOutcome::done(
  collection~ : @collection.Collection? = None,
  message~ : String = "",
  focus_id~ : String? = None,
  envs~ : EnvOutcome? = None,
  import_summary~ : ImportSummary? = None,
  history~ : HistoryOutcome? = None,
) -> EffectOutcome {
  {
    collection,
    files: [],
    directory: "",
    message,
    error: None,
    focus_id,
    envs,
    import_summary,
    history,
  }
}

///|
pub fn EffectOutcome::failed(message : String) -> EffectOutcome {
  {
    collection: None,
    files: [],
    directory: "",
    message: "",
    error: Some(message),
    focus_id: None,
    envs: None,
    import_summary: None,
    history: None,
  }
}

///|
/// 环境类 effect 的失败回执：带 `EnvOutcome { op, info: None }`，让 TUI 清 `env_busy`。
pub fn EffectOutcome::env_failed(op : EnvOp, message : String) -> EffectOutcome {
  {
    collection: None,
    files: [],
    directory: "",
    message: "",
    error: Some(message),
    focus_id: None,
    envs: Some({ op, info: None, }),
    import_summary: None,
    history: None,
  }
}

///|
/// 历史类 effect 的失败回执：带 `HistoryOutcome { ok: false }`，
/// 保证异常路径也能清在途标记。
pub fn EffectOutcome::history_failed(
  op : HistoryOp,
  request_id : String,
  message : String,
) -> EffectOutcome {
  {
    collection: None,
    files: [],
    directory: "",
    message: "",
    error: Some(message),
    focus_id: None,
    envs: None,
    import_summary: None,
    history: Some({ op, request_id, ok: false, entries: [], warning: None, }),
  }
}

///|
pub fn EffectOutcome::listing(files : Array[String]) -> EffectOutcome {
  EffectOutcome::listing_in("", files)
}

///|
/// 带当前目录绝对路径的候选列表回执（选择器标题据此显示绝对路径）。
pub fn EffectOutcome::listing_in(
  directory : String,
  files : Array[String],
) -> EffectOutcome {
  {
    collection: None,
    files,
    directory,
    message: "",
    error: None,
    focus_id: None,
    envs: None,
    import_summary: None,
    history: None,
  }
}

///|
/// 顶部命令带展示的当前工作区路径信息：由 `cmd/mpost` 注入（它知道工作区根目录
/// 与 `.mpost/` 的布局，TUI 不自己拼这些路径）。
#derive(Eq, Debug)
pub(all) struct WorkspacePaths {
  /// 当前 `.mpost` 目录路径；一次性文件入口为 `None`
  config : String?
  /// 当前激活环境文件路径（命令带只显示激活名）；未激活 / 无工作区为 `None`
  env : String?
  /// 启动时进程当前工作目录（cwd 相对路径显示用）
  cwd : String?
  /// 用户主目录（`~/...` 显示用）
  home : String?
  /// 命令带路径显示模式（auto / cwd / home / abs）
  mode : PathDisplayMode
  /// `P` 路径浮层是否展开（查看完整路径 / 切换模式）
  show_paths : Bool
}

///|
pub fn WorkspacePaths::empty() -> WorkspacePaths {
  {
    config: None,
    env: None,
    cwd: None,
    home: None,
    mode: Auto,
    show_paths: false,
  }
}

///|
pub fn WorkspacePaths::new(
  config~ : String? = None,
  env~ : String? = None,
  cwd~ : String? = None,
  home~ : String? = None,
  mode~ : PathDisplayMode = Auto,
  show_paths~ : Bool = false,
) -> WorkspacePaths {
  { config, env, cwd, home, mode, show_paths, }
}

///|
/// 工作区后端：由 `cmd/mpost` 注入（它知道工作区根目录与 `.mpost/` 怎么落盘）。
pub type Backend = async (Effect) -> EffectOutcome
