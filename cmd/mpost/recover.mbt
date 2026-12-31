///|
/// `mpost recover`：损坏工作区的恢复入口。
///
/// - `--from-backup`：用 `.mpost/backups/` 最新一份有效备份覆盖恢复（跳过损坏备份）
/// - `--salvage`：从 `requests/*.json` 抢救重建（层级降级为顶层请求树）
/// - `--reset`：备份当前文件后重置 `workspace.json`（请求文件保留为隐藏孤儿）
/// - `--cleanup-history`：只清理 `history/`（孤儿与全局预算），不改动 `workspace.json`
///
/// 都只作用于已存在的 `.mpost/` 工作区；成功退 0，参数/IO 错误退 2。

///|
fn recover_usage() -> Unit {
  eprintln(
    "usage: mpost recover --from-backup | --salvage | --reset | --cleanup-history",
  )
}

///|
async fn run_recover(args : ArrayView[String]) -> Int32 {
  let mode = match args {
    [flag] if flag == "--from-backup" => "--from-backup"
    [flag] if flag == "--salvage" => "--salvage"
    [flag] if flag == "--reset" => "--reset"
    [flag] if flag == "--cleanup-history" => "--cleanup-history"
    _ => {
      recover_usage()
      return exit_config_error
    }
  }
  let root = match existing_workspace_root() {
    Ok(root) => root
    Err(message) => {
      eprintln(message)
      return exit_config_error
    }
  }
  let message : String = try {
    if mode == "--from-backup" {
      ignore(@workspace.restore_backup_workspace(root))
      "restored workspace from latest valid backup"
    } else if mode == "--salvage" {
      let ws = @workspace.salvage_workspace(root)
      @workspace.save_workspace(root, ws)
      "rebuilt workspace from requests/ (folder hierarchy is flattened)"
    } else if mode == "--cleanup-history" {
      let removed = @workspace.cleanup_orphan_history(root)
      "cleaned \{removed} history file(s)"
    } else {
      ignore(@workspace.reset_workspace(root))
      "reset workspace to empty (request files are kept for recovery)"
    }
  } catch {
    err => {
      eprintln(@workspace.error_text(err))
      return exit_config_error
    }
  }
  println(message)
  exit_ok
}
