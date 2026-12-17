# 01: 错题当场已订正自动入队与 3 / 7 / 21 天巩固复测队列贯通

**What to build:** 让辅导老师在学员完成错题「当场已订正」后，无需靠人脑翻查旧错题本就能自动在 3 天遗忘临界点收到到期复测提醒：错题自动进入「巩固复测队列」，系统每日定时扫描在托学员的到期与逾期复测项（自动跳过已到期与已归档学员），在辅导老师端既有「错题巩固」Tab 单生视图顶部展示「今日到期复测」轻量提示条，并在生成本周 A4「巩固练习卷」时自动将到期与逾期复测题置顶预选；同时支持辅导老师与店长在授权校区范围内按学员、晚托组与学科查询队列明细。

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] 错题记录从「待订正」流转为「当场已订正」后，系统自动将其纳入「巩固复测队列」第 1 档位并将计划复测日期精确设置为 3 天后，同一错题记录任意时刻至多存在一条活跃复测排期
- [x] 每日定时扫描任务按确定性日期聚合到期与逾期复测条目，自动排除「已到期」与「已归档」学员，并在按学员与逾期时长排序后通过公开 HTTP JSON 接口向授权校区的辅导老师与店长返回
- [x] 辅导老师在既有「错题巩固」Tab 单生视图顶部可见今日到期复测数量提示条，点击生成本周 A4「巩固练习卷」时系统自动将到期与逾期复测题置顶预选并正常导出非空 A4 PDF
- [x] 队列查询严格遵守多校区 `Access::Scope` 隔离，店长与辅导老师请求未授权校区数据返回 403，家长访问该管理队列接口返回 403
- [x] 所有行为均在 Rails HTTP JSON 集成测试接缝（真实本地 PostgreSQL + inline Solid Queue + 确定性时钟）验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via commits `104e45c` (Ticket 01) and `40e5a1c` (dual-axis `/code-review` fixes). Full Rails suite (103 runs, 3281 assertions) and Mini Program typecheck + Variant A UI audit (17/17) passed.
