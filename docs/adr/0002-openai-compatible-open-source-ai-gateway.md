# 基于 OpenAI 兼容接口的可插拔开源教育 AI 网关

Rails 8 服务端不绑定单一闭源大模型厂商 SDK，也不在初期自建高成本 GPU 显卡服务器，而是封装统一的 OpenAI 兼容多模态与语音网关，默认调用国内云端托管的开源模型组合（SenseVoiceSmall 负责教师口语转文字，Qwen2.5-VL 负责手写作业与错题视觉解析，Qwen / DeepSeek 负责日报润色与同类变式题生成）。

这样既能直接利用托管平台的长期免费与极低单价开源模型额度将单校区月均 AI 成本压至几元级别，又保留了未来随时通过修改环境变量无缝切回本地 Ollama / vLLM 私有显卡主机零成本推理的能力。

## V2.5 深化补充：出站未成年人隐私自动脱敏接缝

所有关联「学员」的外发 AI 调用统一向 `AiGateway` 传入 `student:`（以及在品牌共享缓存场景如「防剧透启发式讲题卡」额外传入 `neutral_student: true`），由 `AiGateway` 接缝在跨入底层模型适配器前通过单一权威的 `Privacy::MinorTextScrubber` 递归清理 `prompt`、`system_prompt` 与 `context` 中的全部文本字段，并剥离学员对象后再透传。严禁在业务模块重复自造独立脱敏器，或绕过 `AiGateway` 直接访问底层适配器。
