# 伴读学二期（V2）：托管续费台账、多校区经营治理与 AI 薄弱知识点巩固（产品与架构规格书）

Status: ready-for-agent

> **前置决策依据**：本规格书完整汇总 [`map.md`](./map.md) 全部 7 枚已解决决策子单（[`01`](./issues/01-wechat-payment-and-esign-compliance-research.md)–[`07`](./issues/07-knowledge-graph-and-study-plan-prototype.md)）、[`GLOSSARY.md`](../../GLOSSARY.md) 最新领域术语表、[`docs/adr/`](../../docs/adr/)（`0001` V2 复审确认 + `0006`–`0008`）以及归档交互原型分支 `prototype/v2-knowledge-graph`（`9f08be2`）。

---

## Problem Statement

伴读学 V1（MVP）已完整跑通单店每日接校签到、30 秒 AI 每日学情日报、个人错题本与 A4 巩固练习卷、习惯积分/成长报告及老带新试托裂变闭环。随着自家晚托品牌向 **2–5 家直营校区**扩张与常态化商业运营，出现三类亟待解决的二期核心痛点：

1. **续费、退费与托管协议缺少可审计台账，面临预付式消费合规风险**：V1 仅直接覆盖学员的 `care_expires_on` 字段，缺乏托管套餐定价、优惠减免、实收资金、红字冲销、退费支出及到期日变动留痕；同时 2025 年 5 月施行的《预付式消费司法解释》显著加重经营者在合同文本、履约记录与退费明细上的举证责任。
2. **多校区扩张下权限边界过宽、经营指标缺少统一口径**：V1 所有「店长」共享查看全品牌全部校区数据，且微信管理模板通知面向全店长广播；一旦扩展至多校区并引入真实营收流水，将产生跨店营收/生源手机号泄露、通知串扰以及老板缺少跨校区横向经营对比与财务对账导出的问题。
3. **错题知识点标签碎片化，难以沉淀为可视化的每周靶向巩固闭环**：V1 视觉模型输出开放自由文本标签且混杂年级前缀与作业习惯描述，导致同一知识点无法跨周聚合统计，家长难以直观看到“近 4 周攻克了哪些薄弱点”，辅导老师也无法在 10 秒内基于单生或同晚托组共性复错点快速生成本周靶向巩固练习卷。

---

## Solution

在不推翻 V1 既有一体化极简架构的前提下（**继续坚守 `ADR-0001` 单一微信原生小程序 + Rails 8 `config.api_only = true` 纯 API 架构，不新建 PC Web 后台，不接入微信支付在线直收，不引入向量数据库**），围绕三条业务主线完成 V2 增量演进：

1. **主线一：托管套餐计费、双轨不可变台账与 CA 电子协议归档（`ADR-0006`、`ADR-0007`）**
   - 建立纯自然日周期「托管套餐」（月卡 / 季卡 / 学期卡 / 寒暑假及自定义区间短托，明确不做按次扣减次卡），收款延续纯线下核销入账（零小程序类目雷区、零 0.6% 通道费、零多主体“二清”风险）。
   - 将资金与有效期拆为两条只追加（Append-Only）不可变流水：「托管账务流水」（仅记真实资金收款、整笔红字冲销与限额退费支出，永久锁定收款发生校区并固化套餐价格快照）与「托管有效期变更日志」（记录每次续费、老带新 0 元顺延、特殊长假手工调期、冲销/退费回退与跨校区交接）；日常零星请假不自动顺延。
   - 「托管协议」采用第三方 CA 平台 SaaS 免开发直发签署（首选腾讯电子签标准版，约 3–8 元/份）+ 伴读学私有签名存储回填归档（兼容存量纸质协议多页拍照补录，一签多续、先入账后补档标红、禁止物理删除）；临期 5 天预警仅推店长一对一跟进，家长端的历史收据与协议原件严格仅对「首位主家长」可见。
2. **主线二：品牌负责人 / 按校区店长双层治理、收付实现制经营看板与财务对账导出（`ADR-0008`、`ADR-0001` V2 复审）**
   - 新增顶层「品牌负责人 (Brand Owner)」角色（单视角向下兼容全品牌任意单店操作），将「店长 (Manager)」收敛为按校区显式授权，并在 `Access::Scope` 数据查询、私有媒体签名与 `Notifications::WechatNotifier` 微信推送三条路径上实现严格校区隔离；辅导老师彻底不可见任何金额与同事横向排名。
   - 统一全品牌 5 项核心经营与交付指标口径（收付实现制月度实收净额、按校区 `seat_capacity` 计算的满员率、月度续费率、老带新转化率、辅导老师三项客观交付质量指标），店长发起红字冲销/退费实时向品牌负责人推送异常账务审计预警（无重工单审批流）。
   - 严守 Variant A 4-Tab 上限完成品牌负责人/店长工作台升级，支持服务端生成带 UTF-8 BOM 的私有签名 `.csv` 对账明细（保留学员真实姓名、家长手机号中间 4 位脱敏）及可选 A4 汇总 PDF，通过 `wx.shareFileMessage` / `wx.openDocument` 一键转发至微信文件助手在电脑 Excel 完成月度对账。
3. **主线三：2022 课标受控知识点词表、混合归并引擎与防焦虑薄弱知识点图谱（`06` + `07` 融合原型）**
   - 构建版本化 4 层受控知识点词表（`config/knowledge_taxonomy/v1.yml`，约 132 个 6–10 字核心叶节点 + 3 个学科兜底节点），并将 6–8 项「作业习惯错因」解耦为独立枚举。
   - 采用「当年级受控词表前置注入识图 Prompt（38–58 叶，~600 tokens，`json_object`）+ 确定性清洗与别名表（0ms）+ Solid Queue 异步 `Qwen2.5-7B` 轻量兜底」混合归并架构，完全向后兼容 V1 `mistake_records.knowledge_tags` 并新增规范关联表 `mistake_knowledge_nodes` 实现毫秒级 SQL 聚合。
   - 落地经 `prototype/v2-knowledge-graph` 验证的 **B + A + C 融合交互**：家长端在 `成长积分` Tab 呈现防焦虑 4 周攻克阶梯图（先亮已攻克成果、再平铺本周 Top 3 带练目标与原错题跳转），在 `错题档案` Tab 顶部提供 Top 3 薄弱点内联快筛；辅导老师端在 `错题巩固` Tab 提供「按单生薄弱点 / 按晚托组共性」双切页与「出卷并同步进本周成长报告计划」双动作（严守 `ADR-0004` 人工确认门禁）。

---

## User Stories

### 主线一：托管套餐、双轨不可变台账与托管协议归档

1. 作为一名品牌负责人或店长，我希望在「校区组织」中为所辖校区维护标准化的「托管套餐」模板（顺延型自然月/季卡/固定天数，以及固定起止区间的学期卡/寒暑假短托，单笔超 3 个月展示合规提示但不硬拦截），以便续费核销时一键套用并保持定价一致。
2. 作为一名店长，我希望在学员线下缴费后，于「学员续期」抽屉选择托管套餐、录入优惠减免（有减免必填说明）与线下收款渠道，实时预览含首尾/无缝顺延计算后的新 `care_expires_on`（支持固定区间套餐微调）并一键入账，同时自动写入不可篡改的「托管账务流水」与「托管有效期变更日志」。
3. 作为一名店长，我希望在录错金额或选错学员时，能够对未冲销收款单发起整笔「红字冲销」（必填原因，自动追加等额负流水并回退对应托管有效期）；在学员 7 日冷静期全退或中途协商退费时，能发起限额「退费支出」（硬校验累计退费额不超原实收额、核定实退金额与最终截止到期日），并实时抄送品牌负责人留痕。
4. 作为一名店长，我希望当学员因连续长假、住院停托等例外情况需手工顺延到期日时，能发起必填原因的「手工顺延/调期」并写入「托管有效期变更日志」（日常零星请假不自动顺延）；同时老带新试托转化赠送的 0 元顺延天数仅写入「托管有效期变更日志」而不污染营收台账。
5. 作为一名店长，我希望在学员档案中归档「托管协议」——支持通过微信聊天直接选择腾讯电子签 PDF（`wx.chooseMessageFile`）并填写外部合同编号与生效起止日，也支持拍照/相册补录存量线下纸质协议（`wx.chooseMedia`，1–9 页）；一份有效协议覆盖期内多次月卡续费，未上传协议不阻断续费入账但自动标红「待补档协议」提醒，且已归档协议禁止物理删除（仅可标记作废/替换）。
6. 作为一名店长，我希望每日定时收到所辖校区未来 5 天内即将到期学员的续费预警清单，以便结合近期成长报告一对一与家长沟通续费（系统不向家长自动群发催费模板消息）。
7. 作为一名学员的「首位主家长」，我希望在「家人与邀请」Tab 内随时查阅孩子的历史收退费电子收据与已签署的「托管协议」PDF/扫描件原件，且同家庭受邀的其他成员（如爷爷奶奶）看不到真实缴费金额与签约身份证隐私信息。

### 主线二：多校区双层治理、经营看板与财务对账导出

8. 作为一名品牌负责人，我希望在「校区组织」中新建/停用校区、设置各校区核定学位数（`seat_capacity`）、任命并分配每位「店长」的管辖校区（1 个或多个），并在工作台顶部通过「全品牌汇总 / 指定单校区」一键切换，以单一视角完成全局统筹与任意单店代管。
9. 作为一名店长，我希望系统在数据查询、私有媒体签名与微信模板消息推送上严格按我的授权校区隔离——我仅能查看并操作所辖校区的学员、账务流水、潜客线索与单店推送提醒，彻底看不到未授权校区的任何数据。
10. 作为一名品牌负责人或同时管辖两校区的店长，我希望在学员跨校区转校时，指定目标校区下的日校班级与晚托组完成平滑交接：学员历史学情档案、错题本、书写样本、成长报告、习惯积分与剩余 `care_expires_on` 无缝带入新校区，同时原校区永久保留历史上归属本校区的「托管账务流水」与已发生托管日统计事实，并在有效期变更日志追加 0 元跨校区交接记录。
11. 作为一名品牌负责人，我希望在「经营督办 → 经营营收」查看全品牌汇总与各校区横向对比（月度收付实现制实收净额、满员率、月度续费率、老带新转化率及辅导老师日报按时发送率、家长已读率、错题通关率），并在店长发起红字冲销或退费支出时实时收到异常账务审计通知。
12. 作为一名品牌负责人或店长，我希望一键导出所辖范围的月度财务对账 `.csv`（UTF-8 BOM，含学员真实姓名、家长手机号中间 4 位脱敏、完整套餐与渠道快照）及可选 A4 月度经营汇总 PDF，并通过 `wx.shareFileMessage` / `wx.openDocument` 直接发至微信文件助手在电脑 Excel 完成月度对账（辅导老师无任何财务查看与导出权限）。

### 主线三：受控知识点词表、薄弱知识点图谱与每周靶向巩固

13. 作为一名辅导老师，我希望在拍照提取错题或手动补录/编辑错题时，系统基于学员当年级受控知识点词表（`config/knowledge_taxonomy/v1.yml`）自动归一化为 6–10 字标准知识点与独立「作业习惯错因」枚举，同时保留可读 `knowledge_tags` 不破坏 V1 筛选与出卷能力，并对 V1 历史存量错题提供幂等批量回填能力。
14. 作为一名辅导老师，我希望在「错题巩固」Tab 通过 **`按单生薄弱点 | 按晚托组共性`** 双切页，在 10 秒内定位某位学员 Top 3 未通关知识点或同晚托组多位同学共同复错的高频知识点，一键生成本周靶向 A4 巩固练习卷，并可选择「出卷并同步进本周成长报告计划」写入该学员周报草稿（经我人工确认发送周报后家长方可见）。
15. 作为一名家长，我希望在「成长积分」Tab 紧贴周度成长报告看到防焦虑的 **4 周知识点攻克阶梯图**（森绿累计攻克 vs 暖琥珀本周带练焦点，零排名、零警戒红），先看到「近期已攻克亮点」，再看到「本周晚托带练的 Top 3 小目标」与习惯温情提醒，并可一键跳往对应错题原件。
16. 作为一名家长或祖辈，我希望在「错题档案」Tab 顶部直接看到精简的「本周 Top 3 薄弱知识点内联快筛」（含 4 周小圆点轨迹与习惯小贴士），点任意知识点原位过滤下方错题记录，零跳转负担即可翻看孩子错题与订正进展。

---

## Implementation Decisions

### 1. 整体架构形态与端形态映射（遵循 `ADR-0001` V2 复审确认与 `ADR-0002`–`0008`）

- **端形态锁定**：继续坚守**单一微信原生小程序（WXML / WXSS / TypeScript）+ Ruby on Rails 8（`config.api_only = true`）+ PostgreSQL + Solid Queue + Active Storage 私有对象存储 + Prawn PDF**。明确不新建 PC Web 后台、不接入微信支付直收、不引入 Embedding/向量数据库（5–10+ 校区且配专职坐班财务时再于 V3 重审 PC Web）。
- **角色优先级与导航映射（严守 Variant A 4-Tab 上限）**：
  - 角色优先级：`品牌负责人 (brand_owner) > 店长 (manager) > 辅导老师 (tutor) > 家长 (parent) > 访客 (guest)`。V1 升级 V2 时，原有初始店长手机号自动平滑获得 `brand_owner` 角色。
  - **品牌负责人 / 店长共用 4-Tab 工作台（按权限自动显隐）**：
    - Tab 1 `经营督办`：顶部校区切换器（品牌负责人可选「全品牌汇总 / 单校区」，店长仅可选所辖校区）；内部两段式切页——`今日督办`（出勤/日报督办 + 临期 5 天预警 + 待补档协议红点）与 `经营营收`（月度收付实现制净营收、满员率、续费率、老带新转化率、多校区横向对比〔仅品牌负责人〕、老师交付质量客观表、一键导出月度对账表）。
    - Tab 2 `学员续期`：套餐核销入账抽屉 + 学员详情三分区（托管账务流水含冲销/退费、托管有效期变更日志、托管协议归档含 `wx.chooseMessageFile` 选 PDF 与 `wx.chooseMedia` 拍纸质件）+ 跨校区转校入口（仅品牌负责人/双校区店长）。
    - Tab 3 `试托线索`：延续 V1 试托体验卡核销、转化与潜客线索（按授权校区自动隔离）。
    - Tab 4 `校区组织`：延续校区/日校班级/晚托组/辅导老师配置，新增「校区核定学位数」「托管套餐模板配置」与「店长校区授权管理（仅品牌负责人）」。
  - **辅导老师端 4-Tab**（不变：`接校日报` / `班级作业` / `错题巩固` / `切换视角`）：在 Tab 3 `错题巩固` 内新增 `按单生薄弱点 | 按晚托组共性` 双切页及 `生成巩固卷` / `出卷并同步进本周成长报告计划` 双动作。
  - **家长端 4-Tab**（不变：`今日学情` / `错题档案` / `成长积分` / `家人与邀请`）：
    - Tab 2 `错题档案`：顶部内联「本周 Top 3 薄弱知识点快筛 + 4 周圆点轨迹 + 习惯小贴士 + 本月已攻克提示条」（点击原位过滤下方错题）；
    - Tab 3 `成长积分`：周度成长报告紧下方集成「防焦虑 4 周攻克阶梯图 + 近期已攻克亮点 + 本周晚托带练 Top 3 小目标（含跳原错题入口）」；
    - Tab 4 `家人与邀请`：新增仅对「首位主家长」可见的「托管账务收据」与「托管协议原件查阅」子分区。

### 2. V2 新增与深化的核心深模块（Deep Modules）

1. **托管账务与有效期深模块（`Billing::CareLedgerService` + `Billing::CarePackageCalculator`）**
   - 唯一合法写入 `care_billing_ledgers`、`care_expiry_logs` 与同步更新 `students.care_expires_on` 的统一写入口（同时改造 V1 `TrialPassService#convert!` 与 `Manager::StudentsController#renew` 经此深模块记入 `care_expiry_logs`，消灭所有无痕修改到期日的旁路）。
   - **日期计算口径**：在托顺延型套餐按 `care_expires_on.advance(months: N)` 或 `+ N.days`；新开/已到期支持指定 `starts_on`（默认今日），自然月含首尾计为 `starts_on.advance(months: N) - 1.day`；固定区间套餐默认取模板 `ends_on` 并支持入账预览微调。
   - **双轨不可变不变式**：严禁 `UPDATE` / `DELETE` 已生效账务与有效期流水；录错单仅允许对未冲销收款单整笔红字冲销（`ledger_reversal`，关联 `source_ledger_id` 并回退对应天数，若后续有新续费叠加则由系统给出净回退建议值供店长确认）；退费支出（`refund`）在数据库事务行锁下硬校验 `累计退费额 <= 原收款实收额`；红字冲销与退费提交成功后异步触发异常账务预警通知给品牌负责人。
   - **跨校区转校（`Students::TransferService`）**：校验操作人具备品牌负责人权限或同时管辖源/目标校区；校验目标 `school_class` 与 `care_group` 同属目标校区；原校区历史 `care_billing_ledgers` 永不修改 `campus_id`，学员 `care_expires_on` 保持不变并写入 0 元 `campus_transfer` 有效期日志。

2. **托管协议归档深模块（`Billing::CareAgreementService`）**
   - 管理 `CareAgreement` 生命周期（`active` / `replaced` / `voided`），统一承接 `ca_saas_pdf`（腾讯电子签等第三方 SaaS 平台名 + 外部合同号 + 已签 PDF）与 `paper_scan`（1–9 页拍照附件或扫描 PDF）。
   - 附件全部复用 `MediaAsset` 私有对象存储与 15 分钟签名直链（`ADR-0003`）；禁止物理删除任何已归档协议；提供学员维度「是否具备有效覆盖协议」计算接口供店长待办红点消费；家长侧读取严格校验 `binding.primary_parent?`。

3. **多校区治理与三线隔离深模块（深化 `Access::Scope` + `Notifications::WechatNotifier`）**
   - `Access::Scope` 新增 `brand_owner?` 与 `ManagerCampusAssignment` 授权查询：`brand_owner?` 拥有全品牌校区权限，`manager?` 仅拥有 `active_manager_campus_ids`；所有查询、私有媒体访问、协议查阅、账务读写与报表导出统一经 `Access::Scope` 鉴权。
   - `Notifications::WechatNotifier` 将单店事件（试托预约、临期 5 天续费预警、日报未发督办）由全品牌 `:managers` 收敛为 `campus_managers(campus_id)` 精准扇出；新增 `to: :brand_owners` 通道专供异常账务审计通知（红字冲销/退费）与全品牌汇总摘要。

4. **多校区经营统计与对账导出深模块（`Analytics::OperationsQuery` + `Analytics::ReconciliationExporter`）**
   - **唯一真相口径**：
     - 月度实收净额（收付实现制）= `SUM(receipt) - SUM(reversal) - SUM(refund)`（按 `recorded_at` 与 `campus_id` 归属）；
     - 满员率 = `在托学员数 / campus.seat_capacity`（未设上限返回 `nil`）；
     - 月度续费率 = 当月到期且未归档学员中，在 `[到期前 30 天, 到期后 15 天]` 窗口完成至少一笔有效收款的占比；
     - 老带新转化率 = `converted / redeemed` 试托体验卡数（拆解自然到访 vs 老带新，奖励汇总顺延天数与习惯积分）；
     - 辅导老师交付质量 = 日报按时发送率（约定截止时刻如 21:30 前人工确认发送占比）、家长已读率、错题巩固通关率（不设系统写死绩效权重分）。
   - **对账导出**：纯 Ruby 生成带 `\xEF\xBB\xBF` UTF-8 BOM 的标准 `.csv`（15 列完整字段：流水号、入账时间、发生校区、学员姓名、年级、流水类型、关联原单号、套餐名称快照、参考牌价、优惠金额、优惠说明、实收净额、线下收款渠道、操作人、备注；家长手机号若输出列统一中间 4 位脱敏）及可选 Prawn A4 汇总 PDF，存入私有 `Active Storage` 并写入 `ExportAuditLog`。

5. **受控知识点词表与薄弱图谱深模块（`KnowledgeTaxonomy::Catalog` + `KnowledgeTaxonomy::Normalizer` + `Mistakes::WeaknessGraphQuery`）**
   - **版本化受控词表**：`server/config/knowledge_taxonomy/v1.yml` 维护 4 层受控结构（L1 学科 → L2 学段/适用年级 `grade_min..grade_max` → L3 12 个课标模块 → L4 约 132 个 6–10 字叶节点 + 3 个 `*.other` 兜底节点 + 同义别名表）及独立 6–8 项 `error_habit_tag` 枚举，启动时冻结加载内存。
   - **三段混合归并管线（零向量库，严守 15s 预算）**：
     1. `Mistakes::Extractor` 识图时按 `student.grade` 注入 38–58 个候选叶节点（~600 tokens，`response_format: { type: "json_object" }`），直出 `canonical_codes` + `error_habit_tag` + `knowledge_tags`；
     2. 同步 `KnowledgeTaxonomy::Normalizer`（0ms，零外部调用）校验白名单，对未命中自由文本剥离冗余年级学科前缀并跑「精确名 → 同义别名表 → 关键词规则」；仍未命中则暂挂 `*.other` 并标 `pending_llm`；
     3. 异步 Solid Queue 任务对 `pending_llm` 与 V1 存量错题批量调用 `AiGateway.compose_educational_content`（默认 `Qwen/Qwen2.5-7B-Instruct`，15s 独立预算）经白名单二次校验后写入 `mistake_knowledge_nodes`（保留 V1 `mistake_records.knowledge_tags` 100% 向后兼容）。
   - **薄弱图谱聚合与周报联动**：基于 `mistake_knowledge_nodes` 复合索引毫秒级 SQL 聚合「单生最近 14–28 天 Top 3 未通关薄弱点」「近 4 周攻克阶梯趋势」「同晚托组共性复错矩阵」；老师点击「出卷并同步进本周成长报告计划」时，将选定标准知识点与习惯提示写入 `GrowthReport` 本周草稿的 `weekly_consolidation_plan`（严格按需触发或可选周四晚草稿预填，未经老师人工确认发送周报绝不对家长可见）。

### 3. 核心数据模型增量概览（概念层）

- **多校区治理**：`Campuses` 新增 `seat_capacity`（可选正整数）；`UserRole` 新增 `brand_owner` 角色；新增 `ManagerCampusAssignment`（`user_id`, `campus_id`, `active`）。
- **套餐、账务与协议**：
  - `CarePackage`（`campus_id`, `name`, `billing_mode` [`rolling_months` / `rolling_days` / `fixed_range`], `duration_value`, `fixed_starts_on`, `fixed_ends_on`, `list_price_cents`, `active`）；
  - `CareBillingLedger`（只追加：`ledger_no`, `campus_id`, `student_id`, `entry_type` [`receipt` / `reversal` / `refund`], `source_ledger_id`, `care_package_id`, `package_name_snapshot`, `list_price_cents`, `discount_cents`, `discount_note`, `amount_cents`, `payment_channel`, `operator_user_id`, `reason`, `recorded_at`）；
  - `CareExpiryLog`（只追加：`campus_id`, `student_id`, `source_type` [`package_renewal` / `referral_reward` / `manual_grace` / `ledger_reversal` / `refund_rollback` / `campus_transfer` / `manual_calibration`], `care_billing_ledger_id`, `trial_pass_id`, `expires_on_before`, `expires_on_after`, `delta_days`, `from_campus_id`, `to_campus_id`, `operator_user_id`, `reason`）；
  - `CareAgreement`（`campus_id`, `student_id`, `source_type` [`ca_saas_pdf` / `paper_scan`], `provider_name`, `external_contract_no`, `signed_on`, `effective_from`, `effective_to`, `status` [`active` / `replaced` / `voided`], `uploaded_by_user_id`；通过关联表挂接 1–9 个私有 `MediaAsset`）；
  - `ExportAuditLog`（`user_id`, `campus_id`, `export_type`, `period_month`, `row_count`, `created_at`）。
- **受控知识点图谱**：
  - `MistakeRecord` 新增 `error_habit_tag`（`string`, limit 40）与 `normalization_status`；保留既有 `knowledge_tags`（`jsonb`）；
  - 新增 `MistakeKnowledgeNode`（`campus_id`, `student_id`, `mistake_record_id`, `subject`, `module_code`, `node_code`, `recorded_date`, `match_source` [`vision_prompt` / `alias_rule` / `llm_fallback` / `manual_picker`], `taxonomy_version`），建 `(student_id, recorded_date, node_code)` 与 `(campus_id, student_id, subject, node_code)` 复合索引；
  - `GrowthReport` 的 `stats_snapshot` / 扩展字段支持承载 `knowledge_progress_snapshot` 与 `weekly_consolidation_plan`（草稿经老师确认随周报发布）。

---

## Testing Decisions

沿用 V1 行为导向测试原则（仅从对外 HTTP JSON 接口、深模块公开端口与无头前端状态机切入，禁测私有方法，测试环境 100% 禁网走 `FakeAiAdapter` 与 `FakeWechatAdapter`），V2 须覆盖以下核心行为不变式：

1. **双轨台账与日期计算不变式**：
   - 验证在托无缝自然月顺延（含 `01-31` → `02-28`）、新开/已到期含首尾计算（`09-01` + 1 月 → `09-30`）、固定区间套餐微调、超 3 个月套餐软提示但不阻断；
   - 验证已生效 `CareBillingLedger` 与 `CareExpiryLog` 拒绝原地修改/删除；验证整笔红字冲销同步回退到期日（含回落为 `expired`）且禁止重复冲销；验证分次退费硬拦截超额退费；验证老带新 `+7` 天顺延仅写 `CareExpiryLog`、不计入营收净额。
2. **协议归档与首位主家长隐私隔离不变式**：
   - 验证无有效协议不阻断续费入账但打标「待补档协议」；验证一份有效协议覆盖期内多次续费；验证协议禁止物理删除（仅可标记作废/替换）；
   - 验证「首位主家长」可读取历史账务收据与协议私有签名 URL，而同家庭其他受邀「家长」（如爷爷奶奶）访问账务或协议接口返回 `403`。
3. **多校区三线隔离与跨校流动不变式**：
   - 验证单店「店长」无法读取/操作/导出未授权校区的学员、账务流水、潜客线索与私有媒体，且单店通知仅推送给该校区已授权店长；
   - 验证「辅导老师」访问任何营收/账务/导出接口全部返回 `403`；
   - 验证「品牌负责人」可跨校区对比与代管单店，且店长发起红字冲销/退费时自动向品牌负责人发送异常账务预警；
   - 验证学员 A → B 跨校区转校后：成长/错题/积分档案迁入 B 校区、A 校区失去实时访问权、A 校区历史月度收付实现制营收与已发生托管日统计不漂移、有效期日志新增 0 元交接记录。
4. **受控词表归并与薄弱图谱融合不变式**：
   - 验证 `v1.yml` 词表唯一性、6–10 字标签合规性及三段归并管线（Prompt 直出白名单校验 → 别名表 0ms 归一 → 异步 `FakeAiAdapter` 兜底 → 失败保留 `*.other` 不阻断主流程），且 V1 `knowledge_tags` 筛选向后兼容；
   - 验证单生 Top 3 排序、4 周攻克阶梯聚合、晚托组共性复错矩阵及「出卷并同步进周报计划」草稿门禁（未确认发送周报前家长端不可见）。

---

## Out of Scope

伴读学 V2 明确排除以下内容（严守范围与合规底线）：

1. **对外商业化多租户 SaaS**：不向外部第三方晚托机构开放自助注册、多租户计费与品牌白标能力（无「租户」概念）。
2. **K12 学科在线售课 / 直播 / 刷题会员 / 排名焦虑营销**：严守非学科晚托看护与习惯辅学定位。
3. **微信小程序支付在线直收托管费**：延续线下收款核销入账，规避类目审核、0.6% 通道费、预付风控冻结与“二清”红线（`ADR-0007`）。
4. **站内自研 Canvas 电子签字与高年费第三方 CA OpenAPI 半屏集成**：采用第三方 CA SaaS 直发 + 私有 PDF 回填归档（`ADR-0007`）。
5. **按次扣减次卡、日常零星请假自动顺延、待兑现优惠天数券池与权责发生制递延收入摊销**：统一纯自然日周期与收付实现制现金流口径（`ADR-0006`、`ADR-0008`）。
6. **多级退费/冲销审批工单流与跨校区内部自动财务拆账**：采用所辖店长直办 + 实时异常账务通知品牌负责人 + 交接快照人工对账（`ADR-0008`）。
7. **PC Web 端管理后台**：V2 坚守单一微信原生小程序 + CSV 转发微信文件助手（触发门槛：5–10+ 校区且配专职坐班财务时于 V3 重审，`ADR-0001` V2 复审）。
8. **Embedding 向量检索与 `pgvector` 基础设施**：V2 采用受控词表前置注入 + 别名表 + 轻量开源 LLM 异步兜底，零新增向量栈。
9. **规模化基础设施切换（V2+ 观察项，非 V2 阻断项）**：3–5 家校区后硅基流动切回本地 Ollama/vLLM 显卡主机成本拐点评估，以及微信图片安全审核从 v1 升级至 v2 `media_check_async` 异步回调。

---

## Traceability & Decision Records

- **路线图索引**：[`map.md`](./map.md)
- **已解决决策子单（7 / 7）**：
  1. [微信小程序收托管费与电子签约合规调研](./issues/01-wechat-payment-and-esign-compliance-research.md)（报告：[01-wechat-payment-and-esign-compliance.md](./research/01-wechat-payment-and-esign-compliance.md)）
  2. [托管套餐计费模型与续费台账领域建模](./issues/02-care-package-billing-and-ledger-domain.md)
  3. [续费收款方式与电子协议法律效力拍板](./issues/03-renewal-payment-and-esign-decision.md)
  4. [多校区治理角色边界与营收数据隔离模型](./issues/04-multi-campus-governance-and-isolation.md)
  5. [多校区经营与财务对账端形态重审（ADR-0001）](./issues/05-web-console-vs-miniprogram-only-adr.md)
  6. [小学 1–6 年级语数英标准化知识点词表与标签归一方案调研](./issues/06-primary-school-knowledge-taxonomy-research.md)（报告：[06-primary-school-knowledge-taxonomy.md](./research/06-primary-school-knowledge-taxonomy.md)）
  7. [薄弱知识点图谱与每周巩固计划交互原型](./issues/07-knowledge-graph-and-study-plan-prototype.md)（归档原型分支：`prototype/v2-knowledge-graph`，`9f08be2`）
- **同步更新的仓库真理源**：
  - 领域术语表：[`GLOSSARY.md`](../../GLOSSARY.md)
  - 架构决策记录：[`ADR-0001`（含 V2 复审确认）](../../docs/adr/0001-single-native-miniprogram-and-rails8-api.md)、[`ADR-0006`](../../docs/adr/0006-period-only-care-packages-and-dual-append-only-ledgers.md)、[`ADR-0007`](../../docs/adr/0007-offline-renewal-settlement-and-saas-ca-agreement-archival.md)、[`ADR-0008`](../../docs/adr/0008-brand-owner-campus-scoped-managers-and-cash-basis-reporting.md)
