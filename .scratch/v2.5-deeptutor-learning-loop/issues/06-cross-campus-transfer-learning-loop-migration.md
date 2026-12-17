# 06: 同品牌跨校区学员转校的复测队列、三层学情记忆与双区画像无缝迁移

**What to build:** 扩展自家直营品牌内部既有跨校区学员转校流程，使学员从原校区转入目标校区后，学习闭环零断点衔接：在单次转校事务内将学员活跃的「巩固复测队列」、L2 知识点掌握快照、双区「学员辅学画像」（完整保留原辅导老师沉淀的「老师人工固定备注区」与修订日志）以及未发布讲题卡的所属校区原子迁移至目标校区，并立即回收原校区对该学员的新复测结算与画像读写权限，确保新接手老师第一天就懂孩子且原校区无越权泄露风险。

**Blocked by:** 02: 巩固练习卷反向勾错批量结算、单题手动复测与 L1 不可变审计流水, 03: 纯 PostgreSQL 三层学情记忆（L1/L2/L3）、双区隔离学员辅学画像与提示词注入, 04: 防剧透启发式讲题卡按需异步生成、内容哈希缓存与 15 秒超时降级

**Status:** resolved

- [x] 品牌负责人或同时管辖两校区的店长执行学员跨校区转校时，单事务原子同步更新学员活跃复测计划项、L2 知识点掌握快照、L3「学员辅学画像」与未发布讲题卡的所属校区归属
- [x] 转校完成后，原校区沉淀的全部 L1 复测与学情证据链、老师人工固定备注及修订审计历史完整保留并在目标校区无缝可读，目标校区辅导老师可立即继续推进后续复测结算与画像维护
- [x] 转校完成后，原校区辅导老师与仅管辖原校区的店长尝试读取或编辑该学员的「学员辅学画像」、三层记忆审计记录或提交复测结算一律返回 403
- [x] 转校流程不破坏原校区历史账务流水与已发生托管日统计，全程经 Rails HTTP JSON 集成测试验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via `84e77dc` / `78f7297` (Ticket 06) and `1bd4100` (dual-axis `/code-review` fixes closing multi-campus manager isolation across `manager/*` controllers and making `PATCH /manager/students/:id` transfers strictly single-transaction atomic). Verified by full Rails suite (`117 runs, 4028 assertions, 0 failures, 0 errors, 0 skips`) and Mini Program `tsc --noEmit` + `test:utils` (`18/18` passing).
