///|
/// `@async.with_timeout_opt` 超时后会取消 f，但如果取消和底层操作完成撞在同一轮
/// 调度里，它按「取消安全」原则会优先返回 f 已完成的值，而不是 `None`。在 f 返回
/// 结果前调用本函数，把已经触发的取消信号重新抛出去，让外层稳定走超时分支。
async fn rethrow_if_cancelled() -> Unit noraise {
  if @async.is_being_cancelled() {
    @async.pause()
  }
}
