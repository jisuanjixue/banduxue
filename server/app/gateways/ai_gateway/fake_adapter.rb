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
      record_call(:transcribe_voice, filename: filename, content_type: content_type, language: language, prompt: prompt, context: context)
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
      record_call(:analyze_study_images, task: task.to_sym, image_count: image_list.size, filename: first_filename, prompt: prompt, context: context)
      raise_if_simulated!(:analyze_study_images, filename: first_filename)
      return @stubbed_responses[:analyze_study_images].deep_dup if @stubbed_responses.key?(:analyze_study_images)

      case task.to_sym
      when :extract_homework_list
        build_homework_list_response(filename: first_filename, context: context)
      when :extract_mistakes
        build_mistakes_response(filename: first_filename, context: context)
      when :guest_diagnosis
        build_guest_diagnosis_response(filename: first_filename, context: context)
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
      task_sym = task.to_sym
      record_call(
        :compose_educational_content,
        task: task_sym,
        prompt: prompt,
        system_prompt: system_prompt,
        context: context,
        response_format: response_format
      )
      raise_if_simulated!(:compose_educational_content, task: task_sym)
      return @stubbed_responses[task_sym].deep_dup if @stubbed_responses.key?(task_sym)
      return @stubbed_responses[:compose_educational_content].deep_dup if @stubbed_responses.key?(:compose_educational_content)

      nickname = context[:student_nickname].presence || "学员"
      case task_sym
      when :daily_report
        return build_daily_report_response(nickname: nickname, context: context)
      when :practice_sheet_variants
        return build_practice_sheet_response(nickname: nickname, context: context)
      when :growth_report
        return build_growth_report_response(nickname: nickname, context: context)
      when :student_tutoring_profile
        return build_student_tutoring_profile_response(nickname: nickname, context: context)
      when :socratic_guide_card
        return build_socratic_guide_card_response(context: context)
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

    def build_practice_sheet_response(nickname:, context:)
      question_count = (context[:question_count] || PracticeSheet::DEFAULT_QUESTION_COUNT).to_i
        .clamp(PracticeSheet::MIN_QUESTION_COUNT, PracticeSheet::MAX_QUESTION_COUNT)
      grade = (context[:grade] || 3).to_i
      sources = Array(context[:source_mistakes])

      questions = question_count.times.map do |idx|
        src = sources[idx % [ sources.size, 1 ].max] || {}
        subject = (src[:subject] || src["subject"]).presence || "数学"
        tags = Array(src[:knowledge_tags] || src["knowledge_tags"])
        tag = tags.last.presence || tags.first.presence || "#{grade}年级#{subject}巩固"
        source_id = src[:id] || src["id"]
        num = idx + 1

        build_fake_variant_question(
          index: num,
          subject: subject,
          knowledge_tag: tag,
          grade: grade,
          source_mistake_id: source_id
        )
      end

      data = {
        sheet_subtitle: "针对 #{nickname}（#{grade}年级）近期 #{sources.size} 条薄弱错题定制同类变式巩固练习",
        questions: questions
      }

      {
        content: JSON.generate(data),
        data: data,
        model: "fake/Qwen2.5-72B",
        adapter: adapter_name
      }
    end

    def build_fake_variant_question(index:, subject:, knowledge_tag:, grade:, source_mistake_id:)
      case subject
      when "语文"
        {
          index: index,
          subject: "语文",
          knowledge_tag: knowledge_tag,
          prompt: "【形近字与词句变式 #{index}】请先辨析偏旁再填空组词：（孤 / 狐）___独、（晴 / 睛）___朗，并用其中一个词语写一句完整的话。",
          answer: "孤独；晴朗（造句语句通顺、无错别字即可）",
          explanation: "“孤”右半边为“瓜”表示独自；“晴”为日字旁与天气有关，书写时注意区分笔画。",
          source_mistake_id: source_mistake_id
        }
      when "英语"
        {
          index: index,
          subject: "英语",
          knowledge_tag: knowledge_tag,
          prompt: "【语法情景变式 #{index}】用所给词的适当形式填空：Tom usually ___ (walk) to school, and there ___ (be) three trees near the gate.",
          answer: "walks；are",
          explanation: "Tom 为第三人称单数动词加 s；three trees 为复数名词，There be 句型用 are。",
          source_mistake_id: source_mistake_id
        }
      else
        a = 24 + (index * 7)
        b = 15 + (index * 4)
        product = a * b
        if index.even?
          length = 10 + index
          width = 6 + (index / 2)
          fence = length + (width * 2)
          {
            index: index,
            subject: "数学",
            knowledge_tag: knowledge_tag,
            prompt: "【周长与审题变式 #{index}】用篱笆靠一面院墙围一个长 #{length} 米、宽 #{width} 米的长方形菜园，至少需要多少米篱笆？",
            answer: "#{fence} 米（算式：#{length} + #{width} × 2 = #{fence}）",
            explanation: "要求“至少”时应让较长边靠墙，只需围 1 条长边和 2 条宽边。",
            source_mistake_id: source_mistake_id
          }
        else
          {
            index: index,
            subject: "数学",
            knowledge_tag: knowledge_tag,
            prompt: "【竖式进位变式 #{index}】列竖式计算并标出进位小数字：#{a} × #{b} = ______ （#{grade}年级计算专项）",
            answer: "#{product}（算式：#{a} × #{b} = #{product}）",
            explanation: "先用个位与十位分别相乘，每一步进位小数字标注在横线上，再相加核对结果。",
            source_mistake_id: source_mistake_id
          }
        end
      end
    end

    def build_growth_report_response(nickname:, context:)
      period_label = context[:period_type].to_s == GrowthReport::PERIOD_MONTHLY ? "本月" : "本周"
      attendance_days = context[:attendance_days].to_i
      avg_minutes = context[:avg_daily_duration_minutes].to_i
      prev_minutes = context[:previous_avg_daily_duration_minutes]
      mastered = context[:mastered_mistakes_count].to_i
      earned_points = context[:earned_habit_points].to_i

      efficiency_note =
        if prev_minutes.to_i.positive? && avg_minutes.positive? && avg_minutes < prev_minutes.to_i
          "日均作业耗时由 #{prev_minutes} 分钟稳步缩短至 #{avg_minutes} 分钟，专注效率明显提升"
        elsif avg_minutes.positive?
          "日均作业耗时稳定在 #{avg_minutes} 分钟左右，晚托节奏愈发从容"
        else
          "晚托作业配合度持续提升，学习习惯正在稳步扎根"
        end

      data = {
        summary: "#{period_label}#{nickname}共到校晚托 #{attendance_days} 天，#{efficiency_note}；累计攻克并巩固通关错题 #{mastered} 道，收获正向习惯积分 +#{earned_points} 分，字迹工整度与自主检查习惯肉眼可见地进步！",
        advice: "下阶段建议在家继续保持“先复习错题本、再限时完成作业”的小仪式，多夸奖#{nickname}书写工整与主动订正的细节，家校携手把好习惯巩固成长期优势。"
      }

      {
        content: JSON.generate(data),
        data: data,
        model: "fake/Qwen2.5-72B",
        adapter: adapter_name
      }
    end

    def build_student_tutoring_profile_response(nickname:, context:)
      snapshots = Array(context[:l2_snapshots])
      review_events = Array(context[:l1_review_events])
      feedbacks = Array(context[:l1_feedbacks])
      feedbacks_by_key = feedbacks.group_by { |fb| (fb[:insight_key] || fb["insight_key"]).to_s }

      observations = []
      snapshots.first(3).each_with_index do |snap, idx|
        snap_id = (snap[:id] || snap["id"]).to_i
        subject = (snap[:subject] || snap["subject"]).to_s
        label = (snap[:knowledge_label] || snap["knowledge_label"]).to_s
        total = (snap[:total_mistakes_count] || snap["total_mistakes_count"]).to_i
        passes = (snap[:review_pass_count] || snap["review_pass_count"]).to_i
        fails = (snap[:review_fail_count] || snap["review_fail_count"]).to_i
        score = (snap[:mastery_score] || snap["mastery_score"]).to_f.round(1)
        snap_event_ids = Array(snap[:evidence_event_ids] || snap["evidence_event_ids"]).map(&:to_i)
        snap_mistake_ids = Array(snap[:evidence_mistake_ids] || snap["evidence_mistake_ids"]).map(&:to_i)

        key = "obs_#{idx + 1}"
        matched_fbs = feedbacks_by_key[key] || []
        fb_ids = matched_fbs.map { |f| (f[:id] || f["id"]).to_i }
        fb_note = matched_fbs.first&.dig(:correction_note) || matched_fbs.first&.dig("correction_note")

        detail =
          if fb_note.present?
            "结合老师近期线下纠偏（#{fb_note.to_s.slice(0, 80)}），针对#{subject}「#{label}」（累计错题 #{total} 道、复测通过 #{passes} 次/重练 #{fails} 次，掌握度 #{score}%），调整后续辅导重点。"
          else
            "近 28 天在#{subject}「#{label}」累计沉淀错题 #{total} 道，复测通过 #{passes} 次、复测再错 #{fails} 次（当前掌握度 #{score}%），建议在巩固练习卷中优先强化该薄弱点。"
          end

        observations << {
          key: key,
          category: fb_note.present? ? "feedback_adjustment" : "knowledge_weakness",
          title: fb_note.present? ? "#{subject}「#{label}」观察已按老师纠偏修正" : "#{subject}「#{label}」为近期核心薄弱点",
          detail: detail,
          evidence_snapshot_ids: snap_id.positive? ? [ snap_id ] : [],
          evidence_event_ids: snap_event_ids.first(10),
          evidence_mistake_ids: snap_mistake_ids.first(10),
          evidence_feedback_ids: fb_ids
        }
      end

      if observations.empty?
        observations << {
          key: "obs_1",
          category: "learning_rhythm",
          title: "晚托基础节奏稳健",
          detail: "#{nickname}近 14 天到校与作业习惯整体平稳，暂未出现集中高频薄弱知识点，建议保持每日口算与审题复查习惯。",
          evidence_snapshot_ids: [],
          evidence_event_ids: review_events.first(5).map { |e| (e[:id] || e["id"]).to_i },
          evidence_mistake_ids: [],
          evidence_feedback_ids: feedbacks.map { |f| (f[:id] || f["id"]).to_i }
        }
      end

      top_label = snapshots.first&.dig(:knowledge_label) || snapshots.first&.dig("knowledge_label")
      headline =
        if top_label.present?
          "#{nickname}近期需重点巩固「#{top_label}」并保持审题复查节奏"
        else
          "#{nickname}近期晚托作业节奏平稳，基础习惯保持良好"
        end

      data = {
        headline: headline,
        learning_rhythm: "近 14 天累计记录复测事件 #{review_events.size} 条，建议按 3/7/21 天复测节点稳步推进巩固。",
        care_tips: "现场辅导优先引导先圈画题目关键词、再分步验算，完成后给予具体正向肯定。",
        observations: observations
      }

      {
        content: JSON.generate(data),
        data: data,
        model: "fake/Qwen2.5-72B",
        adapter: adapter_name
      }
    end

    def build_socratic_guide_card_response(context:)
      subject = (context[:subject] || context["subject"]).to_s.presence || "数学"
      tags = Array(context[:knowledge_tags] || context["knowledge_tags"]).reject(&:blank?)
      core_tag = tags.last.presence || "#{subject}核心知识点"

      data =
        case subject
        when "语文"
          {
            step1_focus: "请先请学员指读本题与“#{core_tag}”相关的字词或句段，用铅笔圈出容易混淆的偏旁、关键指令词或标点位置，暂不直接翻看原答案。",
            step2_hint: "引导学员结合偏旁表意或上下文语境，口头说出为什么容易写混以及正确辨析的口诀，再在草稿本上工整书空两遍。",
            step3_mini_check: "同类小检验：合上错题本，请学员用刚刚辨析好的字词或句式口头造 1 个生活短句并独立听写一次，自己检查笔画与标点。",
            folded_answer: "【参考答案与核对要点】请对照原错题记录核对正确字形、偏旁与词义；同类小检验只要学员听写笔画无误、造句符合词义即可给予正向肯定。"
          }
        when "英语"
          {
            step1_focus: "请先请学员完整朗读原题句子，圈出围绕“#{core_tag}”的主语人称、单复数或时间线索词，先找出句中关键提示。",
            step2_hint: "引导学员对比对应的句型搭配或自然拼读规则，自己判断空缺处应该用哪种词形，再把句子连读一遍检查语法通顺度。",
            step3_mini_check: "同类小检验：把句中主语或时间词换成一个熟悉词汇，请学员口头说出变化后的完整英文短句并检查首字母大写与标点。",
            folded_answer: "【参考答案与核对要点】请对照原错题记录核对正确词形与拼写细节；确认学员能讲清“看主语/看时间词”的判断规律即可。"
          }
        else
          {
            step1_focus: "请先请学员慢读原题两遍，围绕“#{core_tag}”用铅笔圈出所有已知数字、单位以及“一共、至少、剩余”等限定词，并用自己的话复述所求问题。",
            step2_hint: "引导学员先在草稿纸上画简单示意图或列出分步思路，强调“标出进退位小数字、对齐数位、先列步再验算”，切勿直接提示最终得数。",
            step3_mini_check: "同类小检验：把原题里的关键数字换成一组更小的相近整数，请学员独立说清第一步和第二步思路并口头或列竖式算出结果。",
            folded_answer: "【参考答案与核对要点】请对照原错题记录核对规范列式与正确得数；完成后请学员用逆运算验算同类小检验结果，确认真正掌握。"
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
      @calls << payload.merge(method: method_name, payload: payload, called_at: Time.current)
    end

    def raise_if_simulated!(method_name, filename: "", task: nil)
      failure = (task.present? ? @simulated_failures[task.to_sym] : nil) ||
        @simulated_failures[method_name] ||
        @simulated_failures[:all]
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

    def build_guest_diagnosis_response(filename:, context:)
      lower = filename.to_s.downcase
      if lower.include?("risky_text")
        return {
          subject: "数学",
          estimated_grade: context[:grade].to_i.between?(1, 6) ? context[:grade].to_i : 3,
          weak_knowledge_points: [ "违规代写保过广告" ],
          mistake_summary: "包含违规代写保过广告内容",
          cause_analysis: "违规内容测试",
          home_guidance: "违规内容测试",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end

      grade = context[:grade].to_i.between?(1, 6) ? context[:grade].to_i : 3
      if lower.include?("chinese")
        {
          subject: "语文",
          estimated_grade: grade,
          weak_knowledge_points: [ "#{grade}年级语文", "形近字辨析", "审题漏字检查" ],
          mistake_summary: "看拼音写词语与句子仿写中出现“晴/睛”偏旁混淆，且句末遗漏标点。",
          cause_analysis: "书写速度偏快导致未先辨析偏旁含义，完成句子后缺少通读复查习惯。",
          home_guidance: "建议在家写完作业后留出 3 分钟“指读复查”，把易错偏旁用彩笔圈出，每天巩固 2–3 个高频形近字即可稳步改善。",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      else
        {
          subject: "数学",
          estimated_grade: grade,
          weak_knowledge_points: [ "#{grade}年级数学", "竖式进位计算", "审题画图习惯" ],
          mistake_summary: "两位数乘法竖式十位漏加个位进位数字，导致最终结果偏小 40；应用题忽略关键限定词。",
          cause_analysis: "核心并非知识点完全不会，而是计算过程未随手标记进位小数字、读题时未圈画关键词，属于典型的作业习惯与验算细节漏洞。",
          home_guidance: "建议每天先完成 5 分钟“标进位”规范竖式热身，读应用题时养成用铅笔圈出“至少/一共/剩余”等关键词的习惯，完成后用逆运算验算 1 遍。",
          model: "fake/Qwen2.5-VL",
          adapter: adapter_name
        }
      end
    end
  end
end
