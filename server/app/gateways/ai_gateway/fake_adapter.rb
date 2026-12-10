# Deterministic in-memory AiGateway adapter for automated tests and offline local development.
# Supports explicit timeout/error injection as well as filename trigger conventions so UI
# fallback flows can be exercised end-to-end without external API calls.
class AiGateway
  class FakeAdapter
    attr_reader :calls, :timeout_seconds

    def initialize(timeout_seconds: AiGateway::HARD_TIMEOUT_SECONDS)
      @timeout_seconds = timeout_seconds
      @calls = []
      @simulated_failures = {}
      @stubbed_responses = {}
    end

    def adapter_name
      "fake"
    end

    def simulate_timeout!(method = :all, message: "AI 接口响应超时（已达 #{@timeout_seconds} 秒上限）")
      @simulated_failures[method.to_sym] = AiGateway::TimeoutError.new(message)
    end

    def simulate_error!(method = :all, message: "模拟 AI 服务暂不可用")
      @simulated_failures[method.to_sym] = AiGateway::Error.new(message)
    end

    def stub_response(method, payload)
      @stubbed_responses[method.to_sym] = payload
    end

    def reset_simulations!
      @simulated_failures.clear
      @stubbed_responses.clear
    end

    def transcribe_voice(audio_bytes:, filename:, content_type:, language: "zh", prompt: nil, context: {})
      record_call(:transcribe_voice, filename: filename, content_type: content_type, language: language, context: context)
      raise_if_simulated!(:transcribe_voice, filename: filename)
      return @stubbed_responses[:transcribe_voice].deep_dup if @stubbed_responses.key?(:transcribe_voice)

      nickname = context[:student_nickname].presence || "学员"
      {
        text: "#{nickname}今天作业专注度不错，数学计算一步步核对得很仔细，字迹也比昨天工整。",
        model: "fake/SenseVoiceSmall",
        adapter: adapter_name
      }
    end

    def analyze_study_images(task:, images:, prompt: nil, context: {})
      image_list = Array(images)
      first_filename = image_list.first&.dig(:filename).to_s
      record_call(:analyze_study_images, task: task.to_sym, image_count: image_list.size, filename: first_filename, context: context)
      raise_if_simulated!(:analyze_study_images, filename: first_filename)
      return @stubbed_responses[:analyze_study_images].deep_dup if @stubbed_responses.key?(:analyze_study_images)

      case task.to_sym
      when :extract_homework_list
        build_homework_list_response(filename: first_filename, context: context)
      when :extract_mistakes
        build_mistakes_response(filename: first_filename, context: context)
      else
        {
          items: [],
          summary: "已完成模拟学习图片解析",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json)
      record_call(:compose_educational_content, task: task.to_sym, context: context, response_format: response_format)
      raise_if_simulated!(:compose_educational_content)
      return @stubbed_responses[:compose_educational_content].deep_dup if @stubbed_responses.key?(:compose_educational_content)

      nickname = context[:student_nickname].presence || "学员"
      if task.to_sym == :daily_report
        return build_daily_report_response(nickname: nickname, context: context)
      end

      summary = "#{nickname}今日晚托整体表现稳健，已按计划推进各项作业与习惯巩固。"
      {
        content: summary,
        data: { summary: summary, home_tip: "回家后可请学员复述一道今日收获最大的题目，鼓励自主整理书包。" },
        model: "fake/Qwen2.5-72B",
        adapter: adapter_name
      }
    end

    private

    def build_daily_report_response(nickname:, context:)
      grade_band = context[:grade_band].to_s
      duration = context[:total_duration_minutes].to_i
      duration_note = duration.positive? ? "今日共投入约 #{duration} 分钟完成各项任务，" : ""

      data =
        if grade_band == DailyReport::GRADE_BAND_LOWER
          {
            highlight: "【1–2年级习惯专版】#{nickname}今天晚托坐姿端正、握笔规范，#{duration_note}书写工整度与口算专注习惯稳步进步！",
            detail: "本阶段重点关注书写习惯、口算速度与阅读专注力。#{nickname}在辅导老师陪伴下按步骤完成今日任务，遇到卡壳愿意主动提问并认真修改。",
            advice: "回家后请多肯定#{nickname}的坐姿与认真态度，可陪伴共读 10 分钟绘本并鼓励自主整理书包。"
          }
        else
          {
            highlight: "【3–6年级效率专版】#{nickname}今日晚托整体节奏稳健，#{duration_note}各科作业按计划高效推进！",
            detail: "分科辅导与错因剖析：针对今日作业中的易错步骤，老师已引导#{nickname}先审题、后验算并完成当场错因复盘与订正，薄弱知识点掌握更扎实。",
            advice: "回家后可请#{nickname}当“小老师”讲一遍今天订正的题目，巩固审题与检查习惯，早点休息。"
          }
        end

      {
        content: JSON.generate(data),
        data: data,
        model: "fake/Qwen2.5-72B",
        adapter: adapter_name
      }
    end

    def record_call(method_name, payload)
      @calls << { method: method_name, payload: payload, called_at: Time.current }
    end

    def raise_if_simulated!(method_name, filename: "")
      failure = @simulated_failures[method_name] || @simulated_failures[:all]
      raise failure if failure

      lower = filename.to_s.downcase
      if lower.include?("timeout")
        raise AiGateway::TimeoutError, "AI 识图响应超时（已达 #{@timeout_seconds} 秒上限）"
      elsif lower.include?("ai_error") || lower.include?("fail")
        raise AiGateway::Error, "AI 识图服务暂时繁忙，请改用手动快捷添加"
      end
    end

    def build_homework_list_response(filename:, context:)
      lower = filename.to_s.downcase
      if lower.include?("risky_text")
        return {
          items: [
            { subject: "数学", title: "违规代写保过广告作业条目", estimated_minutes: 20 }
          ],
          raw_summary: "模拟识别到不合规文案",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end

      if lower.include?("empty")
        return {
          items: [],
          raw_summary: "照片字迹较模糊，未识别到明确作业条目",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end

      grade = context[:grade].to_i
      items =
        if grade.between?(1, 2)
          [
            { subject: "习惯与阅读", title: "亲子或自主绘本共读 20 分钟并完成口算打卡", estimated_minutes: 20 },
            { subject: "语文", title: "本课生字田字格规范描红与听写巩固", estimated_minutes: 15 },
            { subject: "数学", title: "20 以内进位加减法口算练习 1 页", estimated_minutes: 15 }
          ]
        else
          [
            { subject: "数学", title: "课本竖式计算与同步练习第 1-8 题（先审题后验算）", estimated_minutes: 25 },
            { subject: "语文", title: "本单元生字词抄写 2 遍并背诵古诗", estimated_minutes: 20 },
            { subject: "英语", title: "本单元课文跟读 2 遍并巩固核心单词", estimated_minutes: 15 }
          ]
        end

      {
        items: items,
        raw_summary: "已从作业通知图中识别出 #{items.size} 条分科作业",
        model: "fake/Qwen2.5-VL",
        adapter: adapter_name
      }
    end

    def build_mistakes_response(filename:, context:)
      lower = filename.to_s.downcase
      if lower.include?("risky_text")
        return {
          mistakes: [
            {
              subject: "数学",
              question_summary: "违规代写保过广告题目",
              knowledge_tags: [ "违规标签" ],
              cause_diagnosis: "包含违规代写广告内容"
            }
          ],
          raw_summary: "模拟识别到不合规错题文本",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end

      if lower.include?("empty") || lower.include?("blur")
        return {
          mistakes: [],
          raw_summary: "照片字迹较模糊，未能切分出有效错题",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end

      grade = context[:grade].to_i
      mistakes =
        if grade.between?(1, 2)
          [
            {
              subject: "数学",
              question_summary: "口算题 17 + 8 错写成 24（正确答案 25），个位满十进位遗漏。",
              knowledge_tags: [ "#{grade}年级数学", "20以内进位加法", "口算进位" ],
              cause_diagnosis: "计算习惯：个位 7+8=15 进位时漏加十位 1"
            },
            {
              subject: "语文",
              question_summary: "看拼音写词语中“晴天”的“晴”误写成“目”字旁的“睛”。",
              knowledge_tags: [ "#{grade}年级语文", "形近字辨析", "偏旁部首" ],
              cause_diagnosis: "字形混淆：日字旁与目字旁含义区分不够牢固"
            }
          ]
        else
          grade_label = grade.positive? ? "#{grade}年级" : "三年级"
          [
            {
              subject: "数学",
              question_summary: "38 × 26 竖式计算中，十位 3 × 6 = 18 忘记加上个位进上来的 4，算成 948（正确 988）。",
              knowledge_tags: [ "#{grade_label}数学", "两位数乘两位数", "连续进位乘法" ],
              cause_diagnosis: "计算习惯：进位小数字未标记导致十位漏加进位"
            },
            {
              subject: "数学",
              question_summary: "长方形菜地一面靠墙围篱笆，长 12 米宽 8 米，至少需要多少米篱笆？误套用 (12 + 8) × 2 = 40 米。",
              knowledge_tags: [ "#{grade_label}数学", "长方形周长变式", "审题画图" ],
              cause_diagnosis: "审题漏条件：忽略“一面靠墙”与“至少（长边靠墙）”关键信息"
            },
            {
              subject: "语文",
              question_summary: "古诗默写“孤帆远影碧空尽”中“孤”字右半边“瓜”误写成“爪”。",
              knowledge_tags: [ "#{grade_label}语文", "古诗易错字", "形近字辨析" ],
              cause_diagnosis: "字形混淆：“瓜”与“爪”笔画漏点导致写错"
            }
          ]
        end

      {
        mistakes: mistakes,
        raw_summary: "已从单张作业照自动切分出 #{mistakes.size} 道独立错题",
        model: "fake/Qwen2.5-VL",
        adapter: adapter_name
      }
    end
  end
end
