require "digest"
require "yaml"

module Mistakes
  class SocraticGuideService
    # @api private
    # Pure in-process collaborator hidden behind Mistakes::SocraticGuideService.
    # Owns versioned YAML prompt & fallback template loading, PII-scrubbed canonical
    # content hashing, deterministic habit classification, prompt assembly, and AI JSON parsing.
    class PromptCatalog
      PROMPT_CONFIG_PATH = Rails.root.join("config/ai_prompts/socratic_guide_v1.yml")
      FALLBACK_TEMPLATES_PATH = Rails.root.join("config/ai_prompts/socratic_fallback_templates.yml")

      class << self
        def prompt_config(version = MistakeGuideCard::DEFAULT_PROMPT_VERSION)
          @prompt_configs ||= {}
          key = version.to_s.presence || MistakeGuideCard::DEFAULT_PROMPT_VERSION
          @prompt_configs[key] ||= begin
            path = Rails.root.join("config/ai_prompts/socratic_guide_#{key}.yml")
            path = PROMPT_CONFIG_PATH unless File.exist?(path)
            YAML.safe_load_file(path, aliases: false).deep_stringify_keys
          end
        end

        def fallback_templates_config
          @fallback_templates_config ||= YAML.safe_load_file(
            FALLBACK_TEMPLATES_PATH,
            aliases: false
          ).deep_stringify_keys
        end

        # Computes a deterministic, PII-free SHA-256 content hash for same-brand cache reuse.
        # Scrubs minor PII and replaces nickname with the neutral placeholder before hashing so
        # identical mistakes across students/campuses hit the exact same cache key.
        def compute_content_hash(mistake_record:, prompt_version: MistakeGuideCard::DEFAULT_PROMPT_VERSION)
          student = mistake_record.student
          scrubbed_question = canonical_hash_fragment(mistake_record.question_summary, student: student)
          scrubbed_cause = canonical_hash_fragment(mistake_record.cause_diagnosis, student: student)
          scrubbed_tags = Array(mistake_record.knowledge_tags)
            .map { |tag| canonical_hash_fragment(tag, student: student) }
            .reject(&:empty?)
            .uniq
            .sort

          material = [
            prompt_version.to_s.strip,
            mistake_record.subject.to_s.strip,
            scrubbed_question,
            scrubbed_cause,
            scrubbed_tags.join("|")
          ].join("\u001F")

          Digest::SHA256.hexdigest(material)
        end

        # Classifies a mistake into one of the deterministic habit/cause fallback categories.
        def classify_habit_category(mistake_record)
          return "default" if mistake_record.nil?

          cfg = fallback_templates_config
          keywords_map = cfg["category_keywords"] || {}
          cause_text = mistake_record.cause_diagnosis.to_s
          combined_text = [
            cause_text,
            mistake_record.question_summary.to_s,
            Array(mistake_record.knowledge_tags).join(" ")
          ].join(" ")

          # Prefer explicit cause_diagnosis first so primary habit diagnosis wins.
          [ cause_text, combined_text ].each do |haystack|
            next if haystack.blank?

            keywords_map.each do |category, words|
              return category.to_s if Array(words).any? { |word| haystack.include?(word.to_s) }
            end
          end

          "default"
        end

        def fallback_template_for(mistake_record)
          cfg = fallback_templates_config
          templates = cfg["templates"] || {}
          subject = mistake_record&.subject.to_s
          category = classify_habit_category(mistake_record)

          subject_map = templates[subject] || templates["default"] || {}
          entry = subject_map[category] || subject_map["default"] || templates.dig("default", "default") || {}

          {
            habit_category: category,
            step1_focus: entry["step1_focus"].to_s.strip,
            step2_hint: entry["step2_hint"].to_s.strip,
            step3_mini_check: entry["step3_mini_check"].to_s.strip,
            folded_answer: entry["folded_answer"].to_s.strip
          }
        end

        def build_scrubbed_prompt_bundle(student:, mistake:, prompt_version:, include_personal_memory: nil)
          cfg = prompt_config(prompt_version)
          scrubbed_summary = scrub_neutral_text(mistake.question_summary, student: student)
          scrubbed_cause = scrub_neutral_text(mistake.cause_diagnosis, student: student)
          scrubbed_tags = Array(mistake.knowledge_tags)
            .map { |tag| scrub_neutral_text(tag, student: student) }
            .reject(&:empty?)

          system_prompt = scrub_neutral_text(cfg["system_prompt"].to_s, student: student)
          rendered_user_prompt = format(
            cfg["user_prompt_template"].to_s,
            grade: student.grade,
            subject: mistake.subject,
            prompt_version: prompt_version,
            knowledge_tags: scrubbed_tags.join("、"),
            question_summary: scrubbed_summary,
            cause_diagnosis: scrubbed_cause
          ).strip

          has_personal =
            if include_personal_memory.nil?
              Memory::LearningMemoryService.personalized_profile_present?(student)
            else
              include_personal_memory
            end
          memory_context = has_personal ? Memory::LearningMemoryService.prompt_context_for(student) : ""
          combined_prompt =
            if memory_context.present?
              "#{rendered_user_prompt}\n\n#{memory_context}"
            else
              rendered_user_prompt
            end

          {
            personalized: memory_context.present?,
            system_prompt: system_prompt,
            prompt: scrub_neutral_text(combined_prompt, student: student),
            context: {
              student_nickname: Privacy::MinorTextScrubber::STUDENT_PLACEHOLDER,
              grade: student.grade,
              subject: mistake.subject,
              prompt_version: prompt_version,
              knowledge_tags: scrubbed_tags,
              question_summary: scrubbed_summary,
              cause_diagnosis: scrubbed_cause,
              habit_category: classify_habit_category(mistake)
            }
          }
        end

        def parse_and_validate_ai_output!(ai_result, student:)
          data =
            if ai_result.is_a?(Hash)
              raw_data = ai_result[:data] || ai_result["data"]
              raw_data.is_a?(Hash) ? raw_data.deep_stringify_keys : {}
            else
              {}
            end

          step1 = sanitize_ai_field(data["step1_focus"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
          step2 = sanitize_ai_field(data["step2_hint"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
          step3 = sanitize_ai_field(data["step3_mini_check"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
          answer = sanitize_ai_field(data["folded_answer"], student: student, max_len: MistakeGuideCard::MAX_ANSWER_LENGTH)

          if step1.empty? || step2.empty? || step3.empty? || answer.empty?
            raise AiGateway::InvalidResponseError, "AI 返回的防剧透启发式讲题卡缺少必需的四段结构字段"
          end

          {
            step1_focus: step1,
            step2_hint: step2,
            step3_mini_check: step3,
            folded_answer: answer
          }
        end

        private

        def scrub_neutral_text(raw_text, student:, max_length: nil)
          Privacy::MinorTextScrubber.scrub_neutral(raw_text, student: student, max_length: max_length)
        end

        def canonical_hash_fragment(raw_text, student:)
          scrubbed = scrub_neutral_text(raw_text, student: student)
          return "" if scrubbed.empty?

          scrubbed.gsub(/\s+/, " ").strip.downcase
        end

        def sanitize_ai_field(value, student:, max_len:)
          return "" unless value.is_a?(String)

          scrub_neutral_text(value, student: student, max_length: max_len)
        end
      end
    end
  end
end
