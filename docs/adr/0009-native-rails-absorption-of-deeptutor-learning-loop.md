# 拒绝 Python 侧车，在 Rails 8 原生吸收 DeepTutor 辅学闭环

在参考开源项目 `HKUDS/DeepTutor`（v1.7.0）升级伴读学 V2.5 辅学能力时，我们决定**不部署独立 Python FastAPI / Next.js 侧车服务、不引入外部向量库或图数据库、不设立未成年人独立账号与自由多轮 AI 聊天窗口**，而是在既有单一微信原生小程序（`ADR-0001`）与 Ruby on Rails 8 + PostgreSQL + Solid Queue + `AiGateway`（`ADR-0002`）架构内，原生吸收其三项高协同设计：3 / 7 / 21 天「巩固复测队列」、纯关系型「三层学情记忆（L1/L2/L3）」及经 `ADR-0004` 门禁放行的 3 步「防剧透启发式讲题卡」。

之所以放弃引入 DeepTutor 原生运行时、多引擎 RAG（LlamaIndex / GraphRAG）与家长/学生实时多轮对话，是因为自家 2–5 家直营小学生晚托校区的核心约束是极低运维与月度 AI 成本（单校区几元级）、极简高峰期交付操作（零新增独立刷题打卡 Tab 与独立审批队列）以及严格的未成年人防沉迷与微信工具类目合规红线：在 Rails 8 内以静态提示词策略 + PostgreSQL 关系表 + Solid Queue 定时任务复刻核心教学闭环，既保留了 15 秒超时降级与人工确认门禁（`ADR-0004`），又彻底避免了双语言栈运维复杂度、黑盒记忆不可审计以及未成年人向实时大模型套答案的风险。

## Considered Options

1. **部署 DeepTutor Python FastAPI 侧车并挂载至 `AiGateway` 后方**：可复用其动态 Agent 循环与多引擎 RAG，但会引入 Python/Node 双栈运维、额外向量/图索引基础设施及不可控的多轮推理延迟与 Token 账单，且与 V2 已锁定的 4 层受控课标词表（`v1.yml`）重复。
2. **引入独立学员/设备登录凭证与实时启发式聊天窗**：贴近 DeepTutor 的 Learner/Guardian 交互，但直接违背 `GLOSSARY.md`「学员无独立登录账号」设定，并带来未成年人防沉迷、套答案、绕过 `ADR-0004` 人工审核及小程序工具类目过审风险。
3. **在 Rails 8 + PostgreSQL 内原生吸收核心算法、分层记忆与预生成启发式讲题卡（已采纳）**：零新增外部基础设施，所有 AI 输出 100% 落在 `AiGateway` 15 秒降级与既有人工确认门禁之内。

## Consequences

- DeepTutor 的高重量多模态模块（Manim 数学动画、Audio Overview 音频播客、交互式 HTML 活书与桌面端）明确排除在伴读学路线图之外。
- 后续若需引入更多社区教学剧本（如 `SKILL.md` 形式的苏格拉底引导或作文点评），统一转化为 Rails 8 版本受控的静态提示词策略模板并经 `AiGateway` 调用，保持确定性与可审计性。

## V2.5 深化补充：讲题卡打包放行协议与纯序列化模块

1. **打包放行协议由 `Mistakes::GuideCardBundle` 独占实现**：每日学情日报与巩固练习卷共用的「防剧透启发式讲题卡」两阶段打包放行（事务外微调校验与微信内容安全审核 + 事务内目标错题集合严格校验与行锁放行）统一收口至单一深度模块 `Mistakes::GuideCardBundle`；两渠道对超出本次目标集合的微调项一律严格拒绝并抛出 `invalid_mistake_selection`，严禁静默并集偷偷放行。
2. **序列化模块严禁实时查库**：`DailyReports::Serializers.parent_report` 保持纯内存零 SQL 投影，所有已放行讲题卡计数由上层查询/发布模块经 `Mistakes::GuideCardBundle` 统一查询后显式注入。
3. **错题状态与复测跃迁单一权威**：所有手动订正状态流转（保留错题本手动重开「巩固已通关」错题）与 3/7/21 天「巩固复测队列」跃迁统一收口至 `Mistakes::StateMachine`，撤销 `Mistakes::ReviewQueueService` 中的浅层透传入口。
4. **L1→L2 投影内化于持久化接缝且严禁全学科拉库**：`MistakeRecord`（`after_save` / `after_destroy`）与 `MistakeReviewEvent`（`after_create`）在事务内自动登记并结合 `with_coalesced_snapshot_sync` 批合并刷新 L2 `StudentKnowledgeSnapshot`；严禁在业务写入口散落手工同步调用，且重算 SQL 严格按受影响 `subject` 裁剪，禁止加载无关学科历史错题。
5. **辅学闭环看板单趟条件聚合**：店长与品牌负责人的 7/14/30 天辅学闭环指标与多校区对比由 `Manager::LearningLoopSnapshot` 独占实现，强制以每表 1 条、总计 3 条 PostgreSQL `COUNT(*) FILTER` 单趟查询同时产出全校区对比与可选晚托组切片，严禁按指标拆分多次分组查询或双趟扫库。
