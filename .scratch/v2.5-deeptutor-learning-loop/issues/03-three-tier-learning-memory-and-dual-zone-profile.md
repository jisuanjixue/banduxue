# 03: 纯 PostgreSQL 三层学情记忆（L1/L2/L3）、双区隔离学员辅学画像与提示词注入

**What to build:** 在不引入外部向量库或图数据库的前提下，为校区内部辅导老师、店长与品牌负责人建立透明可审计的「三层学情记忆」与双区物理隔离的「学员辅学画像」：复测结算与错题入库自动增量更新按“学员 × 标准知识点”聚合的 L2 掌握度快照（绑定 L1 证据编号）；每周随周报草稿异步刷新 L3「AI 自动综合区」（15 秒硬超时跳过且绝不覆写旧版，支持老师点击核验 L2/L1 证据链并提交纠偏反馈回流 L1）；独立的「老师人工固定备注区」仅允许人工编辑并留存修订日志，任何 AI 刷新任务绝对无权覆盖；同时提供统一脱敏提示词装配器，使每日学情日报、成长报告与讲题卡在生成时优先遵照「老师人工固定备注区」。

**Blocked by:** 02: 巩固练习卷反向勾错批量结算、单题手动复测与 L1 不可变审计流水

**Status:** resolved

- [x] 错题入库与复测结算后自动增量刷新 L2 知识点掌握快照（按学员与标准知识点唯一聚合累计错题数、复测通过/失败数、掌握度分值与 L1 证据标识集合），审计查询接口可完整还原 L3 → L2 → L1 证据链
- [x] 「学员辅学画像」对「老师人工固定备注区」与「AI 自动综合区」实行物理分列与写入通道隔离：无论 AI 周刷新成功、15 秒超时跳过还是模拟异常载荷，均绝对无法修改或清空「老师人工固定备注区」
- [x] 辅导老师、店长与品牌负责人可通过「接校日报」学员卡片侧边抽屉读写授权校区学员的「老师人工固定备注区」（受乐观锁防并发覆盖，每次保存追加不可变修订审计记录），并可对 AI 自动观察提交纠偏反馈即时标记且纳入下次重算
- [x] 统一提示词装配器将脱敏后的双区画像上下文注入每日学情日报、成长报告及讲题卡生成提示词（确保人工固定备注优先级高于 AI 自动区），且 `FakeAiAdapter` 捕获的出站载荷中零学员真实姓名、零家长手机号、零日校班级名称
- [x] 家长（含首位主家长）及未授权校区店长访问「学员辅学画像」或三层记忆审计接口一律返回 403，且家长端所有接口响应绝不泄露 L3 原始内部标签
- [x] 全流程经注入 `FakeAiAdapter` 与 inline Solid Queue 的禁网 Rails HTTP JSON 集成测试验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via commits `b12714f` (Ticket 03) and `40e5a1c` (dual-axis `/code-review` fixes closing `full_name == nickname` PII edge case, completing L1 attendance/homework/daily-report audit & filtering, mounting profile drawer in Manager panel, removing unrequested manual refresh scope creep, and resolving Standards/UI violations). Full Rails suite (103 runs, 3281 assertions) and Mini Program typecheck + Variant A UI audit (17/17) passed.
