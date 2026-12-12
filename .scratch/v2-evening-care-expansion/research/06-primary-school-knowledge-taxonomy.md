# 小学 1–6 年级语数英标准化知识点词表与标签归一方案调研

- **对应调研工单**：[`06-primary-school-knowledge-taxonomy-research.md`](../issues/06-primary-school-knowledge-taxonomy-research.md)
- **下游消费工单**：[`07-knowledge-graph-and-study-plan-prototype.md`](../issues/07-knowledge-graph-and-study-plan-prototype.md)
- **架构约束基线**：[`ADR-0002`（OpenAI 兼容可插拔开源教育 AI 网关）](../../../docs/adr/0002-openai-compatible-open-source-ai-gateway.md)、15 秒硬超时门禁（`AiGateway::HARD_TIMEOUT_SECONDS = 15`）
- **调研结论摘要**：推荐构建一套面向晚托巩固、锚定《义务教育课程标准（2022年版）》与统编版/人教版教材的 **4 层受控词表（约 132 个核心叶节点：数学 56 / 语文 46 / 英语 30）**，配合独立的错因习惯枚举，并采用 **「识图提示词当年级词表前置注入 + 确定性别名表 + 轻量开源 LLM（Qwen2.5-7B）异步兜底」混合归并架构**；不建议在 V2 引入 Embedding 向量检索作为必选依赖。

---

## 一、现状盘点与根因定位（基于 V1 代码库）

通过对现有 Rails 8 服务端代码的检查，V1 错题标签碎片化源于以下四个具体实现细节：

1. **开放式视觉提示词无词表约束**：`Mistakes::Extractor#build_vision_prompt`（[`server/app/services/mistakes/extractor.rb`](../../../server/app/services/mistakes/extractor.rb#L247-L253)）仅要求 `Qwen/Qwen2.5-VL-72B-Instruct` 返回自由文本数组 `"knowledge_tags":["年级学科","具体小学知识点"]`，导致同一次错题在不同批次产出「两位数进位乘法」「竖式进位漏加」「多位数乘法进位」等碎片。
2. **知识点与年级/习惯标签混装**：`mistake_records` 表已有结构化字段 `grade`（1..6）和 `subject`（`语文`/`数学`/`英语`）（[`server/db/schema.rb`](../../../server/db/schema.rb#L374-L408)），但 V1 提示词与模拟数据（[`server/app/gateways/ai_gateway/fake_adapter.rb`](../../../server/app/gateways/ai_gateway/fake_adapter.rb#L342-L370)）仍将 `"3年级数学"`、`"审题画图"` 等学科年级前缀与习惯类标签混入 `knowledge_tags`，污染后续知识点聚合。
3. **自由字符串精确匹配统计**：`MistakeRecord.with_knowledge_tag`（[`server/app/models/mistake_record.rb`](../../../server/app/models/mistake_record.rb#L62-L64)）基于 PostgreSQL `jsonb @>` 做完全字面匹配，`Mistakes::Serializers.available_tags`（[`server/app/services/mistakes/serializers.rb`](../../../server/app/services/mistakes/serializers.rb#L77-L86)）按原始字符串频次排序，无法归并近义词；同时 `Mistakes::Book`（[`server/app/services/mistakes/book.rb`](../../../server/app/services/mistakes/book.rb#L43-L133)）允许老师手动输入任意文本标签。
4. **网关与数据库基础设施边界**：
   - `AiGateway`（[`server/app/gateways/ai_gateway.rb`](../../../server/app/gateways/ai_gateway.rb#L10-L68)）与 `OpenaiCompatibleAdapter`（[`server/app/gateways/ai_gateway/openai_compatible_adapter.rb`](../../../server/app/gateways/ai_gateway/openai_compatible_adapter.rb#L13-L28)）仅封装了 3 个端口（语音转写、视觉识图、文本生成），**硬超时上限为 15 秒**，默认调用硅基流动（`https://api.siliconflow.cn/v1`）并保留随时切回本地 Ollama/vLLM 的能力；目前**未封装 `/v1/embeddings` 端口**。
   - PostgreSQL 仅启用了 `pg_catalog.plpgsql`（[`server/db/schema.rb`](../../../server/db/schema.rb#L15)），**未启用 `pgvector` 扩展**。

---

## 二、Part A：小学 1–6 年级语数英受控知识点词表设计

### 1. 权威课标依据与学段统一

依据中华人民共和国教育部《义务教育课程方案和课程标准（2022年版）》及中国大陆主流教材（统编版/部编版语文、人教版数学、人教版 PEP 三年级起点英语）：

- **语文与数学学段完全对齐**：2022 版数学新课标已将原 2011 版的「1–3 / 4–6」两段调整为与语文一致的 **小学三学段**——**第一学段（1–2 年级）、第二学段（3–4 年级）、第三学段（5–6 年级）**。
- **英语采用分级制**：2022 版英语新课标设 **预备级（1–2 年级启蒙，非全国统考必设）**、**一级（3–4 年级，对应 PEP 三年级起点，约 400–500 核心词）**、**二级（5–6 年级，累计约 600–800 核心词）**。
- **晚托合规与业务定位约束**：本词表服务于晚托「作业错题复盘与每周巩固」，**严禁做成 K12 教研题库式细碎考点树（800–2,000 节点）**——原因有三：
  1. **统计稀疏性**：单名晚托学员周均新增错题约 5–15 道（月均 20–60 道）。若单年级拆分出 100+ 细粒度节点，绝大多数节点频次仅为 1，无法形成有区分度的「本周 Top 3 薄弱知识点」与「跨周攻克趋势」。
  2. **家长/祖辈可读性与防焦虑**：面向 [`07-knowledge-graph-and-study-plan-prototype.md`](../issues/07-knowledge-graph-and-study-plan-prototype.md) 的家长端展示，标签须控制在 **6–10 个汉字**，语义直观、无奥数/考纲黑话（如用「两位数乘法竖式进位」而非「三位数乘两位数因数末尾含零笔算」）。
  3. **开源模型上下文效率**：按学员当年级动态裁剪后，注入 Prompt 的候选词表应控制在 **35–55 个叶节点（约 500–750 tokens）**，兼顾 Qwen2.5-VL 识别准确率与 15 秒超时预算。

### 2. 推荐 4 层层级结构与跨年级复用设计

采用 **「L1 学科 → L2 学段/年级区间 → L3 课标模块 → L4 核心知识点叶节点」** 4 层结构：

| 层级 | 字段标识 | 设计说明 |
| :--- | :--- | :--- |
| **L1 学科** | `subject` | 严格对应 `MistakeRecord::SUBJECTS`：`语文`（`cn`）、`数学`（`math`）、`英语`（`en`） |
| **L2 学段/适用年级** | `grade_band` + `grade_min..grade_max` | 学段取 `g12`（1–2年级）/ `g34`（3–4年级）/ `g56`（5–6年级）/ `all`（全学段贯通）；每个叶节点标记 `grade_min..grade_max`，避免把高年级仍在复错的前置基础拆裂成两个孤立节点 |
| **L3 课标模块** | `module_code` | 每科固定 **4 个模块**，锚定 2022 课标领域并适配纸面作业错题可观测性 |
| **L4 核心叶节点** | `code`（全局唯一稳定键）+ `name`（6–10字标准名） | 全局共 **约 132 个核心叶节点**（合理目标区间 **120–150 个**）+ 3 个学科兜底节点（`*.other`） |

> **关键解耦建议（知识点 vs 错因习惯）**：V1 错题标签中混入了大量晚托最看重的「作业习惯错因」（如 `审题漏条件`、`进位未标记`、`抄错数字`、`书写漏笔`）。V2 应将其拆分为独立的 **固定 6–8 项 `error_habit_tag` 枚举**（如 `审题漏看关键条件`、`计算粗心与未验算`、`书写不规范/抄错`、`概念公式混淆`、`步骤跳步漏写`、`时间紧张未复查`），**不混入知识点叶节点**。这样既保证知识图谱纯粹，又能让家长在成长报告里看到「不是孩子笨，而是验算/审题习惯问题」，强化晚托核心价值。

### 3. 三科模块划分与推荐叶节点数量分布（总计 132 个核心叶节点）

| 学科 | L3 课标模块（锚定 2022 新课标） | 1–2 年级 | 3–4 年级 | 5–6 年级 | 跨年级贯通 | 合计叶节点 | 单年级注入候选数（含前一年级回顾） |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **数学** | ① 数与运算 ② 量与单位 ③ 图形与几何 ④ 应用与统计 | 16 | 20 | 20 | — | **56** | 18–24 个 |
| **语文** | ① 拼音与识字写字 ② 词语与句子 ③ 古诗文与积累 ④ 阅读与表达 | 10 | 11 | 11 | 14 | **46** | 16–22 个 |
| **英语** | ① 语音与拼写 ② 词汇与词法 ③ 核心句型与时态 ④ 阅读与情景交际 | 4（预备级） | 12（一级） | 14（二级） | — | **30** | 1–2年级 4–6 个；3–6年级 12–18 个 |
| **总计** | **12 个一级模块** | 30 | 43 | 45 | 14 | **132**（+3 兜底） | **每生当年级约 38–58 个** |

#### 代表性叶节点粒度示例（展示「晚托巩固粒度」边界）

- **数学（56 叶）**：
  - `g12`（16 叶）：`math.g12.add_sub_20`（20以内进退位加减）、`math.g12.add_sub_100_vertical`（100以内竖式进退位）、`math.g12.mul_table`（表内乘法与口诀）、`math.g12.div_remainder`（表内除法与余数初步）、`math.g12.mixed_order`（两步混合运算顺序）、`math.g12.money_time`（人民币与钟表时间换算）、`math.g12.length_unit`（厘米米长度换算）、`math.g12.pic_word_problem`（看图列式与一步应用题）等。
  - `g34`（20 叶）：`math.g34.mul_vertical`（多位数乘法竖式进位）、`math.g34.div_trial`（多位数除法与试商）、`math.g34.calc_laws`（四则混合运算与简便计算）、`math.g34.decimal_add_sub`（小数意义与小数加减）、`math.g34.fraction_intro`（分数初步认识与简单加减）、`math.g34.unit_area_mass`（时分秒/质量/面积单位换算）、`math.g34.rect_perimeter_area`（长正方形周长与面积变式）、`math.g34.angle_triangle`（角的度量与三角形特征）、`math.g34.two_step_app`（归一归总与和差倍应用题）等。
  - `g56`（20 叶）：`math.g56.decimal_mul_div`（小数乘除法与近似数）、`math.g56.fraction_ops`（分数四则运算与简算）、`math.g56.simple_equation`（简易方程与列方程解题）、`math.g56.factor_multiple`（因数倍数与质合数）、`math.g56.ratio_percent`（比和比例与百分数应用）、`math.g56.polygon_circle`（组合图形与圆的周长面积）、`math.g56.solid_volume`（长正方体与圆柱圆锥体表面积体积）、`math.g56.complex_word`（行程工程与分数百分数应用题）等。
- **语文（46 叶）**：
  - 跨年级贯通（14 叶）：`cn.all.pinyin_write`（看拼音写词语）、`cn.all.similar_chars`（形近字与同音字辨析）、`cn.all.polyphone`（多音字辨音组词）、`cn.all.stroke_order`（易错字笔顺与偏旁结构）、`cn.all.punctuation`（标点符号规范运用）、`cn.all.word_collocation`（词语搭配与近反义词）、`cn.all.poem_dictation`（古诗词默写与易错字）、`cn.all.reading_extract`（阅读提取关键信息）等。
  - 分学段补充（32 叶）：1–2 年级侧重声韵调拼读、音序/部首查字典、照样子写句子、看图写话；3–4 年级侧重成语与关联词、把/被/反问/转述句改写、修辞辨析、概括段意与修改病句；5–6 年级侧重文言文实词句意、古诗词意象赏析、说明方法/描写手法作用、体会文章中心思想与审题立意。
- **英语（30 叶）**：
  - `g12` 预备级（4 叶）：`en.g12.alphabet`（26字母认读与规范书写）、`en.g12.basic_words`（基础启蒙词汇图文匹配）、`en.g12.greetings`（日常问候与课堂指令）、`en.g12.simple_qa`（基础问答句听辨与跟读）。
  - `g34` 一级（12 叶）：自然拼读与元音发音、核心词汇拼写、名词单复数、冠词与代词、方位介词（in/on/under/near）、数词与价格时间、be 动词与 There be 句型、一般疑问句与特殊疑问句（What/Where/Who/How many）、情态动词 can 与祈使句、日常情景交际、连词成句、配图短文判断。
  - `g56` 二级（14 叶）：字母组合辨音、频度副词与时间介词、形容词/副词比较级、物主代词与宾格辨析、一般现在时与第三人称单数、现在进行时、一般将来时（be going to / will）、一般过去时（规则与不规则动词）、复合疑问句与句型转换、短文细节推理与首字母/选词填空、看图写句与简短书面表达。

---

## 三、Part B：ADR-0002 下三种标签归并机制深度对比

### 1. 外部协议与平台能力核验（SiliconFlow vs 本地 Ollama）

- **SiliconFlow Structured Outputs**：官方文档确认 `https://api.siliconflow.cn/v1/chat/completions` 对 Qwen2.5 系列（含 `Qwen/Qwen2.5-7B-Instruct`、`Qwen/Qwen2.5-72B-Instruct`、`Qwen/Qwen2.5-VL-72B-Instruct`）同时支持 `response_format: { type: "json_object" }` 与 `response_format: { type: "json_schema", json_schema: ... }`。其中 `Qwen/Qwen2.5-7B-Instruct` 处于平台 **Free Tier（免费调用）**，适合作为低成本文本归并模型。
- **Ollama OpenAI 兼容层差异**：Ollama 原生结构化输出采用顶层 `format` 参数；通过 `/v1/chat/completions` 传递 OpenAI 嵌套 `response_format: { type: "json_schema" }` 在不同 Ollama 版本下存在被忽略或退化为纯文本的风险，且携带大枚举列表的语法约束在视觉多模态模型上易引入首请求延迟抖动。相对地，**`response_format: { type: "json_object" }`（代码库当前已在 [`openai_compatible_adapter.rb`](../../../server/app/gateways/ai_gateway/openai_compatible_adapter.rb#L104) 使用）+ 提示词强约束 + Rails 服务端严格白名单校验**，在 SiliconFlow、vLLM、Ollama 之间具备 **100% 可移植性**。
- **SiliconFlow Embedding 能力**：`BAAI/bge-m3`（1024 维，支持 8192 tokens）在 SiliconFlow 标准版免费、Pro 版为 `¥0.07 / 百万 Tokens`，经 `/v1/embeddings` 调用；但切换到本地 Ollama 时需额外拉取并常驻独立向量模型。

### 2. 三种归并机制横向对比

| 评估维度 | 方案 1：识图提示词注入当年级词表（Prompt + `json_object` 约束） | 方案 2：Embedding 向量近邻映射（如 SiliconFlow `BAAI/bge-m3`） | 方案 3：确定性别名表 + 轻量 LLM（Qwen2.5-7B）二次映射 |
| :--- | :--- | :--- | :--- |
| **核心原理** | 在 `Mistakes::Extractor` 识图 Prompt 中按 `student.grade` 注入 38–58 个 `code:name` 候选词表，让 Qwen2.5-VL 看图直出标准编码 | 预计算 132 个节点向量；错题入库后对 `knowledge_tags + summary` 调 `/v1/embeddings`，在同学科年级子集内算余弦相似度 Top-1 | 两级管线：L1 确定性清洗+标准名/同义别名表+关键词规则（0ms）；未命中才走 L2 轻量 `Qwen2.5-7B` 文本归并 |
| **归并准确率** | **高（约 85%–92%）**：视觉模型直看原题与手写步骤，上下文最完整；仍有 5%–10% 输出近似别名或漏选 code 的漂移 | **中（约 70%–82%）**：小学短词高度字面重叠（如「两位数加法进位」vs「两位数乘法进位」、「周长」vs「面积」），易发生近邻误判 | **高（约 88%–95%）**：L1 高频规则零幻觉；L2 结合题干摘要 + 15–24 个单科候选词表做语义消歧，准确率极稳 |
| **端到端延迟（15s 预算）** | **最优（+0 次网络往返）**：仅增加 ~600 input tokens，prefill 增时约 0.2–0.5s，完全保留在原 4–9s 单次识图内 | **中（+1 次串行网络往返）**：额外调用 `/v1/embeddings` 约 0.3–1.2s，增加外部超时与故障面 | **优**：L1 命中（60%–80%）耗时 `<5ms`；L2 仅在未命中时走异步 Solid Queue，**不挤占主流程 15s 预算** |
| **单校区月增量成本** | 约 ¥0.1–¥0.3（仅多 ~600 输入 token/图） | 免费（`bge-m3` 标准版）或 <¥0.1（Pro 版），但增加架构运维隐性成本 | **几乎为 ¥0**（L1 零成本 + SiliconFlow `Qwen2.5-7B-Instruct` 免费层） |
| **ADR-0002 可移植性与维护成本** | **极低**：复用现有 `analyze_study_images` 端口，SiliconFlow/Ollama 无缝切换；词表放版本化 YAML | **高**：需在 `AiGateway` 新增 `embed_texts` 端口与 `FakeAdapter`；需引入 `pgvector` 或静态向量文件同步；切 Ollama 需额外常驻向量模型；阈值调参黑盒 | **低–中**：复用现有 `compose_educational_content` 端口（可配置 `AI_FAST_TEXT_MODEL`）；别名表随 Git 迭代，越用 L1 命中率越高 |
| **老师手录/修改覆盖** | ❌ 无法覆盖 `Mistakes::Book` 手动建改 | ✅ 可覆盖，但需同步阻塞等待外部接口或异步刷新 | ✅ **无缝覆盖**：L1 同步即时归并，前端还可提供当年级受控选择器 |
| **V1 历史错题回填** | ⚠️ 不可直接重跑视觉识图（太慢太贵），需改用文本模型 | ✅ 批量快、便宜，但短文本误判率高，人工抽检成本大 | ✅ **最佳**：先跑 L1 规则瞬间归并 60%+，剩余按 10–20 条/批送 `Qwen2.5-7B` 幂等回填，零破坏 V1 原字段 |

---

## 四、推荐落地架构：方案 1（前置注入）+ 方案 3（确定性别名表 + 轻量 LLM 异步兜底）

综合准确率、15 秒超时预算、ADR-0002 零新增基础设施依赖及 V1 历史数据平滑演进，**强烈建议采用「方案 1 + 方案 3」混合架构，并在 V2 明确排除 Embedding 方案**：

```text
[1. 错题来源]
  ├─ AI 视觉识图 (Mistakes::Extractor)
  │    └─ 按 student.grade 注入当年级受控词表（38–58 叶，~600 tokens，json_object 模式）
  │         └─ Qwen2.5-VL 直接输出 canonical_codes + error_habit_tag + knowledge_tags
  └─ 老师手动补录/编辑 (Mistakes::Book)
       └─ 小程序提供「当年级受控词表分组点选 + 自由补充」

[2. 同步确定性归并器 KnowledgeTaxonomy::Normalizer（0ms，零外部调用）]
  ├─ Step A: 校验 AI/前端传入的 canonical_codes 是否命中白名单（config/knowledge_taxonomy/v1.yml）
  ├─ Step B: 剥离冗余年级学科前缀（如 "3年级数学"），将未命中文本经「精确名 → 同义别名表 → 学科+年级关键词规则」归并
  └─ Step C: 写入规范映射；若全部未命中 → 暂挂学科兜底节点（*.other）并标记 normalization_status = pending_llm

[3. 异步轻量兜底 & V1 存量回填（Solid Queue 独立任务，不阻塞主链路）]
  └─ 仅对 pending_llm / 历史存量记录调用 AiGateway.compose_educational_content（默认 Qwen/Qwen2.5-7B-Instruct，15s 独立预算）
       ├─ 输入：学科 + 年级 + question_summary + 原始 knowledge_tags + 单学科当年级候选清单（12–24 叶）
       ├─ 输出：1–2 个白名单 canonical_code（经服务端二次白名单校验）
       └─ 失败/超时降级：保持 *.other + 原始 knowledge_tags，写入未命中日志供教研月度沉淀进别名表
```

### 1. 数据存储与 V1 向后兼容建议

- **词表配置化（零 DB 迁移维护词表）**：将 132 个核心叶节点、模块树、同义别名表与家长友好释义维护在版本化文件 `server/config/knowledge_taxonomy/v1.yml`（启动加载进内存只读冻结常量，便于单测验证唯一性、覆盖率与前端下发）。
- **错题表与聚合索引设计**：
  - **保留 `mistake_records.knowledge_tags`（`jsonb`）**：继续承载人类可读标签数组（归并后自动将标准 `name` 置前），确保 V1 小程序错题筛选、`PracticeSheets::Generator` 变式题生成与既有 GIN 索引 **100% 向后兼容**。
  - **新增规范关联表 `mistake_knowledge_nodes`**（列：`campus_id`, `student_id`, `mistake_record_id`, `subject`, `node_code`, `module_code`, `recorded_date`, `match_source` [`vision_prompt`/`alias_rule`/`llm_fallback`/`manual_picker`], `taxonomy_version`）：
    - 建立复合索引 `(student_id, recorded_date, node_code)` 与 `(campus_id, student_id, subject, node_code)`。
    - 相比在 PostgreSQL 中用 `jsonb_array_elements_text` 展开统计，规范关联表可让下游 [`07-knowledge-graph-and-study-plan-prototype.md`](../issues/07-knowledge-graph-and-study-plan-prototype.md) 所需的 **「本周 Top 3 薄弱知识点」「跨 4 周复错/攻克折线」「同晚托组共性薄弱点汇总」** 全部通过标准 SQL `GROUP BY` 在毫秒级完成。
  - **可选新增字段 `mistake_records.error_habit_tag`**（`string`, limit 40）：独立承载 6–8 个固定错因习惯枚举。

### 2. V1 历史错题回填路径（安全、幂等、可审计）

1. **Dry-run 试跑审计**：编写幂等 Rake Task（如 `bin/rails knowledge_taxonomy:backfill[dry_run]`），先对存量 `mistake_records` 仅执行 L1 确定性规则，输出命中率、各节点分布及未命中 Top 50 自由文本，据此补充一轮高频别名表（通常可将 L1 命中率迅速拉至 75%+）。
2. **分批异步归并**：剩余未命中记录按 `(subject, grade)` 分组、每批 10 条打包调用 `Qwen/Qwen2.5-7B-Instruct`（通过 Solid Queue 限速排队，遵守 15 秒单次超时），产出结果须经 Rails 白名单校验后写入 `mistake_knowledge_nodes`（`match_source: "llm_fallback"`），**全程只增不删原 `knowledge_tags`**。
3. **持续飞轮**：在内部管理或日志中每月统计一次 `match_source == "llm_fallback"` 与 `*.other` 的高频原始词，10 分钟即可追加进 `v1.yml` 别名表，系统随校区使用越跑越准、LLM 兜底调用逐步趋近于零。

### 3. 给下游原型工单（07）的关键接口与数据约定

面向 [`07-knowledge-graph-and-study-plan-prototype.md`](../issues/07-knowledge-graph-and-study-plan-prototype.md) 的前端与交互原型设计，可直接基于以下确定性数据口径：

- **节点展示层级**：家长端优先展示 **L4 核心叶节点名称（6–10 字，如「多位数乘法竖式进位」）+ 所属 L3 模块徽标（如「数与运算」）**，辅以独立「习惯提醒」（如「进位小数字未标记」），避免出现年级编码或抽象考纲编号。
- **Top 3 薄弱知识点排序口径建议**：按最近 14–28 天内「未通关（`pending_correction` + `corrected_on_site`）错题数降序 > 跨周复错周数降序 > 最近一次出错时间降序」聚合，且当某知识点关联错题均进入 `mastered`（巩固已通关）时，在跨周趋势中正向展示为「已攻克亮点」以强化续费体感。
- **辅导老师端选点效率**：每个学员当年级单科仅 12–24 个标准节点（按 4 个模块分组），老师手动补录或按薄弱点一键生成「本周靶向巩固练习卷」时，可在 1 屏胶囊选择器内 10 秒内完成，无需手动打字。

---

## 五、参考来源

1. **仓库内部文档与代码**：
   - [`docs/adr/0002-openai-compatible-open-source-ai-gateway.md`](../../../docs/adr/0002-openai-compatible-open-source-ai-gateway.md)
   - [`server/app/gateways/ai_gateway.rb`](../../../server/app/gateways/ai_gateway.rb)
   - [`server/app/gateways/ai_gateway/openai_compatible_adapter.rb`](../../../server/app/gateways/ai_gateway/openai_compatible_adapter.rb)
   - [`server/app/models/mistake_record.rb`](../../../server/app/models/mistake_record.rb)
   - [`server/app/services/mistakes/extractor.rb`](../../../server/app/services/mistakes/extractor.rb)
   - [`server/app/services/mistakes/book.rb`](../../../server/app/services/mistakes/book.rb)
   - [`server/app/services/mistakes/serializers.rb`](../../../server/app/services/mistakes/serializers.rb)
   - [`server/db/schema.rb`](../../../server/db/schema.rb)
2. **外部权威资料**：
   - 中华人民共和国教育部：《义务教育课程方案和课程标准（2022年版）》（数学、语文、英语学段划分与核心内容结构；人教版数学/统编版语文/人教版 PEP 三年级起点小学英语课程框架）。
   - SiliconFlow 官方文档（`docs.siliconflow.cn`）：OpenAI 兼容 `/v1/chat/completions` `response_format`（`json_object` / `json_schema`）、`Qwen/Qwen2.5-7B-Instruct` 免费调用及 `BAAI/bge-m3`（1024 维）模型定价说明。
   - Ollama 官方文档与 OpenAI 兼容层说明：原生 `format` 与 `/v1/chat/completions` `json_schema` 兼容性差异。
