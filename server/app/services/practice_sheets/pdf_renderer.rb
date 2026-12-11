require "prawn"

module PracticeSheets
  # Renders a printable A4 (595.28 x 841.89 pt) PracticeSheet PDF with embedded Unicode CJK
  # TrueType glyphs (zero mojibake for Chinese + math operators) and an independent final
  # page dedicated to the Tutor's reference answer key & explanations.
  class PdfRenderer
    CJK_FONT_NAME = "BanduxueCJK"
    FONT_CANDIDATES = [
      -> { ENV["PDF_CJK_FONT_PATH"].presence },
      -> { Rails.root.join("app/assets/fonts/NotoSansSC-Regular.ttf").to_s },
      -> { "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc" },
      -> { "/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc" },
      -> { "/usr/share/fonts/truetype/noto/NotoSansSC-Regular.ttf" },
      -> { "/System/Library/Fonts/Supplemental/Arial Unicode.ttf" }
    ].freeze

    INK_STRONG = "16231D"
    INK_SECONDARY = "43574E"
    INK_MUTED = "5F746A"
    FOREST_PRIMARY = "146C54"
    BORDER_SUBTLE = "C6D4CC"

    class MissingFontError < StandardError; end

    VariantQuestion = Data.define(:index, :subject, :knowledge_tag, :prompt, :answer, :explanation) do
      def self.from_hash(entry, fallback_index:)
        raw = entry.is_a?(Hash) ? entry.transform_keys(&:to_s) : {}
        new(
          index: raw["index"].presence || fallback_index,
          subject: raw["subject"].to_s,
          knowledge_tag: raw["knowledge_tag"].to_s,
          prompt: raw["prompt"].to_s,
          answer: raw["answer"].to_s,
          explanation: raw["explanation"].to_s
        )
      end
    end

    def self.render(practice_sheet:, student:, questions:)
      font_path = resolve_cjk_font_path!
      typed_questions = Array(questions).each_with_index.map do |entry, idx|
        VariantQuestion.from_hash(entry, fallback_index: idx + 1)
      end

      pdf = Prawn::Document.new(
        page_size: "A4",
        margin: [ 44, 44, 52, 44 ],
        info: {
          Title: practice_sheet.title,
          Author: "伴读学",
          Subject: "小学晚托一对一靶向巩固练习卷"
        }
      )

      font_spec = font_spec_for(font_path)
      pdf.font_families.update(
        CJK_FONT_NAME => {
          normal: font_spec,
          bold: font_spec
        }
      )
      pdf.font(CJK_FONT_NAME)

      render_sheet_header(pdf: pdf, practice_sheet: practice_sheet, student: student)
      render_questions_section(pdf: pdf, questions: typed_questions)
      render_answer_key_page(pdf: pdf, practice_sheet: practice_sheet, student: student, questions: typed_questions)
      render_page_footers(pdf: pdf, student: student)

      pdf.render
    end

    def self.font_spec_for(font_path)
      # Prawn/TTFunk requires `{ file:, font: 0 }` hash syntax to open TrueType Collections (.ttc).
      font_path.to_s.downcase.end_with?(".ttc") ? { file: font_path, font: 0 } : font_path
    end

    def self.resolve_cjk_font_path!
      FONT_CANDIDATES.each do |resolver|
        candidate = resolver.call
        return candidate if candidate.present? && File.exist?(candidate)
      end

      raise MissingFontError, "未找到可用的中文 TrueType 字体文件，请配置 PDF_CJK_FONT_PATH 环境变量"
    end

    def self.render_sheet_header(pdf:, practice_sheet:, student:)
      pdf.fill_color FOREST_PRIMARY
      pdf.text "伴读学 · 一对一靶向巩固练习卷（A4 打印版）", size: 16, align: :center
      pdf.move_down 6

      pdf.fill_color INK_STRONG
      header_meta =
        "学员：#{student.full_name}（小名：#{student.nickname}）   年级：#{student.grade}年级   " \
        "日期：#{practice_sheet.practice_date.iso8601}"
      pdf.text header_meta, size: 10.5, align: :center
      pdf.move_down 4

      pdf.fill_color INK_SECONDARY
      pdf.text "实际用时：________ 分钟     自主检查：□ 已检查     辅导老师批改：______________",
               size: 9.5, align: :center
      pdf.move_down 8

      # Double thick-line practice sheet header rule
      y = pdf.cursor
      pdf.stroke_color INK_STRONG
      pdf.line_width = 1.8
      pdf.stroke_horizontal_line 0, pdf.bounds.width, at: y
      pdf.line_width = 0.6
      pdf.stroke_horizontal_line 0, pdf.bounds.width, at: y - 3.5
      pdf.move_down 14

      pdf.fill_color INK_SECONDARY
      pdf.text "针对近期 #{Array(practice_sheet.source_mistake_ids).size} 条错题记录，由 AI 按同知识点变式生成共 #{questions_count_label(practice_sheet)}：",
               size: 9.5
      pdf.move_down 10
    end
    private_class_method :render_sheet_header

    def self.render_questions_section(pdf:, questions:)
      questions.each do |q|
        pdf.start_new_page if pdf.cursor < 130

        pdf.fill_color FOREST_PRIMARY
        pdf.text "#{q.index}.【#{q.subject} · #{q.knowledge_tag}】", size: 10.5
        pdf.move_down 3

        pdf.fill_color INK_STRONG
        pdf.text q.prompt, size: 10.5, leading: 5
        pdf.move_down 14

        # Two clean ruled workspace lines for elementary-school handwritten solutions
        pdf.stroke_color BORDER_SUBTLE
        pdf.line_width = 0.5
        2.times do
          pdf.stroke_horizontal_line 12, pdf.bounds.width - 6, at: pdf.cursor
          pdf.move_down 22
        end
        pdf.move_down 6
      end
    end
    private_class_method :render_questions_section

    def self.render_answer_key_page(pdf:, practice_sheet:, student:, questions:)
      # Always place Teacher Reference Answer Key on an independent trailing page
      pdf.start_new_page

      pdf.stroke_color INK_SECONDARY
      pdf.line_width = 0.8
      pdf.dash(4, space: 3)
      pdf.stroke_horizontal_line 0, pdf.bounds.width, at: pdf.cursor
      pdf.undash
      pdf.move_down 12

      pdf.fill_color FOREST_PRIMARY
      pdf.text "【独立尾页 · 辅导老师批改参考答案与解析】", size: 13.5, align: :center
      pdf.move_down 4

      pdf.fill_color INK_SECONDARY
      pdf.text "对应巩固练习卷：#{practice_sheet.title}  |  学员：#{student.full_name}（#{student.nickname}）  |  日期：#{practice_sheet.practice_date.iso8601}",
               size: 9.5, align: :center
      pdf.move_down 14

      questions.each do |q|
        pdf.start_new_page if pdf.cursor < 85

        pdf.fill_color INK_STRONG
        pdf.text "#{q.index}. 【#{q.subject}】参考答案：#{q.answer}", size: 10, leading: 3
        pdf.move_down 2

        pdf.fill_color INK_SECONDARY
        pdf.text "   解题解析：#{q.explanation}", size: 9.5, leading: 3
        pdf.move_down 10
      end
    end
    private_class_method :render_answer_key_page

    def self.render_page_footers(pdf:, student:)
      pdf.fill_color INK_MUTED
      pdf.number_pages(
        "第 <page> / <total> 页  ·  伴读学 #{student.nickname} 专属巩固练习卷（私有打印资料）",
        at: [ 0, -18 ],
        width: pdf.bounds.width,
        align: :center,
        size: 8.5
      )
    end
    private_class_method :render_page_footers

    def self.questions_count_label(practice_sheet)
      "#{practice_sheet.question_count} 道同类变式练习题"
    end
    private_class_method :questions_count_label
  end
end
