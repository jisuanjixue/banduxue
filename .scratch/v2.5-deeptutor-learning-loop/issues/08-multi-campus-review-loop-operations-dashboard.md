# 08: 店长与品牌负责人多校区复测闭环与讲题卡降级运营指标看板

**What to build:** 在既有「经营督办」看板中为店长与品牌负责人扩展 V2.5 辅学闭环执行质量可视化指标：按统计周期实时呈现巩固复测按时完成率、当前逾期积压量、21 天「巩固已通关」率以及「防剧透启发式讲题卡」的 15 秒超时降级率与缓存命中率；店长视角严格限定在个人获授权校区，品牌负责人视角支持全品牌汇总与各直营校区横向对比，辅导老师严禁访问经营看板。

**Blocked by:** 02: 巩固练习卷反向勾错批量结算、单题手动复测与 L1 不可变审计流水, 04: 防剧透启发式讲题卡按需异步生成、内容哈希缓存与 15 秒超时降级, 05: 发日报/发卷打包人工确认门禁、家长端折叠答案视图与 Variant A 4-Tab 护栏

**Status:** resolved

- [x] 经营看板聚合查询接口准确返回所选统计周期内的复测按时完成率、逾期积压量、21 天巩固通关率、讲题卡 15 秒降级率与缓存命中率（采用 `tabular-nums` 等宽数字展示规范）
- [x] 品牌负责人视角可在既有「经营督办」工作台切换全品牌汇总与单校区查看，并获取多校区横向教学交付对比数据
- [x] 店长视角仅返回本人经 `Access::Scope` 授权管辖校区的数据，传入未授权校区参数返回 403；辅导老师与家长访问该看板接口一律返回 403
- [x] 看板新增区域严格嵌入既有 Variant A 4-Tab「经营督办」页面内部，不新增底部 Tab，且指标口径与跨校区隔离均经 Rails HTTP JSON 集成测试验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via `52351cb` / `8fd8a53` (Ticket 08) and `1bd4100` (dual-axis `/code-review` fixes deduplicating campus aggregation queries and surfacing explicit 15-second timeout fallback rates in Mini Program KPIs). Verified by full Rails suite (`117 runs, 4028 assertions, 0 failures, 0 errors, 0 skips`) and Mini Program `tsc --noEmit` + `test:utils` (`18/18` passing).
