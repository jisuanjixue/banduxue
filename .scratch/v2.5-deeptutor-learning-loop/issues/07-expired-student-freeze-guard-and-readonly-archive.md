# 07: 学员服务到期（expired）冻结守卫与历史只读归档验证

**What to build:** 补齐学员服务到期生命周期在 V2.5 辅学闭环上的双向守卫：当学员状态变为「已到期」时，系统自动记录画像冻结时间并停止该学员的每日到期复测调度推送、每周 L3 画像异步刷新与新讲题卡生成，并阻断辅导老师对其发起新复测结算或手动生成新讲题卡（彻底杜绝已到期学员的无效 AI 消耗）；同时保障已绑定家长继续只读查阅历史上已确认发布的每日学情日报与已放行讲题卡，以及所辖校区店长与品牌负责人继续只读审计历史三层学情记忆。

**Blocked by:** 03: 纯 PostgreSQL 三层学情记忆（L1/L2/L3）、双区隔离学员辅学画像与提示词注入, 04: 防剧透启发式讲题卡按需异步生成、内容哈希缓存与 15 秒超时降级, 05: 发日报/发卷打包人工确认门禁、家长端折叠答案视图与 Variant A 4-Tab 护栏

**Status:** resolved

- [x] 学员生命周期流转为「已到期」后，每日复测队列扫描任务与每周 L3 画像异步刷新任务均自动跳过该学员，并标记画像冻结状态，确保定时任务期间 `FakeAiAdapter` 零调用
- [x] 辅导老师尝试对已到期学员提交巩固练习卷反向勾错结算、单题手动复测标记或手动触发新讲题卡生成时，服务端返回明确状态拒绝码且零 `FakeAiAdapter` 调用
- [x] 已到期学员的已绑定家长访问「错题档案」与历史已发布的每日学情日报/巩固练习卷时，仍可正常只读查阅历史上已放行的「防剧透启发式讲题卡」（参考答案保持默认折叠）
- [x] 所辖校区店长与品牌负责人仍可只读审计已到期学员的历史 L1/L2/L3 三层学情记忆与双区画像档案，学员续费恢复「在托」后自动解除冻结恢复正常闭环
- [x] 双向阻断与只读放行行为均经注入 `FakeAiAdapter` 的禁网 Rails HTTP JSON 集成测试验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via `a6afbb0` / `45f4ca1` (Ticket 07) and `1bd4100` (dual-axis `/code-review` fixes adding execution-time `in_care_on?` guards across all queued AI jobs). Verified by full Rails suite (`117 runs, 4028 assertions, 0 failures, 0 errors, 0 skips`) and Mini Program `tsc --noEmit` + `test:utils` (`18/18` passing).
