# 04: 防剧透启发式讲题卡按需异步生成、内容哈希缓存与 15 秒超时降级

**What to build:** 将苏格拉底式启发教学剧本沉淀为版本受控的静态提示词策略，仅对命中该学员「本周 Top 3 薄弱知识点」、入选「巩固练习卷」或由辅导老师单题手动触发的错题记录按需异步生成 3 步「防剧透启发式讲题卡」（步骤 1 圈出题眼与已知条件 → 步骤 2 提示解题思路或核心公式 → 步骤 3 给出一道同类小检验，底部参考答案独立存储）；同品牌相同脱敏题干与错因优先命中缓存零重复消耗 AI 额度；单次生成超过 15 秒或格式异常时自动降级为按学科与作业习惯错因预置的标准 3 步引导模板，辅导老师可在错题详情页预览、微调三步引导文本或触发异步重试。

**Blocked by:** 01: 错题当场已订正自动入队与 3 / 7 / 21 天巩固复测队列贯通

**Status:** resolved

- [x] 普通错题（未命中本周 Top 3 薄弱知识点、未入选巩固练习卷且未手动触发）不会自动调用 AI 生成讲题卡；命中白名单条件或由老师单题手动触发时，经 Solid Queue 异步生成结构化四段式讲题卡（三步启发引导 + 独立折叠参考答案）
- [x] 同品牌内相同脱敏题干、错因标签与提示词模板版本二次触发时直接命中内容哈希缓存复用，验证 `FakeAiAdapter` 不产生重复调用；出站提示词载荷经脱敏过滤，零学员真实姓名、零家长手机号、零日校班级名称
- [x] 当 `FakeAiAdapter` 模拟超过 15 秒硬超时或返回畸形结构时，系统自动落库对应学科与作业习惯错因的标准 3 步降级模板并将卡片标记为降级草稿，绝不抛 500 报错或阻塞出卷与日报主流程
- [x] 辅导老师可在既有「错题巩固」Tab 单题详情页预览讲题卡状态（已就绪 / 降级模板）、微调三步提示文本并对降级卡发起异步重试
- [x] 讲题卡在未获后续人工打包放行前处于草稿或降级状态，家长端不可提前读取；全流程经注入 `FakeAiAdapter` 的禁网 Rails HTTP JSON 集成测试验证通过

## Comments

- Resolved on integration branch `feat/v2.5-deeptutor-learning-loop` via commits `af734c2` (Ticket 04) and `f31039e` (dual-axis `/code-review` fixes eliminating cross-student cache poisoning via `cache_eligible`/`manually_edited` guards, protecting tutor-edited `ai_fallback` cards & restricting retry to `ai_fallback`, closing TOCTOU lock race, clearing stale modal state, handling mistake edits, and verifying DailyReport non-blocking timeout). Full Rails suite (112 runs, 3710 assertions) and Mini Program typecheck + Variant A UI audit (17/17) passed.
