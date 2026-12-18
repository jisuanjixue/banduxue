# frozen_string_literal: true

require "stringio"
require "zlib"

module DemoSeeds
  # 零新增依赖的离线私有媒体生成工厂。
  # - PNG：基于 Ruby 标准库 zlib 生成暖宣纸风格的横线/网格模拟图（真实可解码）。
  # - WAV：生成最小合法 PCM 静音音频用于每日学情日报语音评论。
  # - 后续工单 03/04 将在此扩展 A4 PDF 与太阳码/书写对比图生成能力。
  # 所有文件均挂入私有 Active Storage（public: false）并按确定性 filename 幂等复用。
  class MediaFactory
    PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze

    # 严格复用 ADR-0010 暖宣纸书斋色板（#F7F5F0 / #FCFBF8 / #135D49 / #B45309 / #C83E37 / #E5E0D5 / #1C231F）
    THEMES = {
      homework: {
        bg: [ 252, 251, 248 ],
        header: [ 19, 93, 73 ],
        line: [ 229, 224, 213 ],
        accent: [ 180, 83, 9 ],
        ink: [ 82, 94, 87 ],
        grid: false
      },
      notice: {
        bg: [ 247, 245, 240 ],
        header: [ 180, 83, 9 ],
        line: [ 229, 224, 213 ],
        accent: [ 19, 93, 73 ],
        ink: [ 28, 35, 31 ],
        grid: false
      },
      mistake: {
        bg: [ 255, 246, 245 ],
        header: [ 200, 62, 55 ],
        line: [ 242, 184, 181 ],
        accent: [ 19, 93, 73 ],
        ink: [ 82, 94, 87 ],
        grid: true
      },
      handwriting: {
        bg: [ 252, 251, 248 ],
        header: [ 13, 68, 53 ],
        line: [ 212, 226, 220 ],
        accent: [ 19, 93, 73 ],
        ink: [ 28, 35, 31 ],
        grid: true
      }
    }.freeze

    def ensure_png!(filename:, category:, uploaded_by:, owner_user:, student: nil, campus: nil, theme: :homework, width: 300, height: 200, variant: 0)
      ensure_asset!(
        filename: filename,
        category: category,
        content_type: "image/png",
        uploaded_by: uploaded_by,
        owner_user: owner_user,
        student: student,
        campus: campus
      ) do
        build_stationery_png(theme: theme, width: width, height: height, variant: variant)
      end
    end

    def ensure_wav!(filename:, category:, uploaded_by:, owner_user:, student: nil, campus: nil, duration_ms: 250)
      ensure_asset!(
        filename: filename,
        category: category,
        content_type: "audio/wav",
        uploaded_by: uploaded_by,
        owner_user: owner_user,
        student: student,
        campus: campus
      ) do
        build_silent_wav(duration_ms: duration_ms)
      end
    end

    # 复用既有 PracticeSheets::PdfRenderer（Prawn + 系统 CJK 字体）生成真实可预览的 A4 中文 PDF。
    def ensure_practice_sheet_pdf!(filename:, practice_sheet:, student:, questions:, uploaded_by:, owner_user:)
      ensure_asset!(
        filename: filename,
        category: "practice_sheet",
        content_type: "application/pdf",
        uploaded_by: uploaded_by,
        owner_user: owner_user,
        student: student
      ) do
        PracticeSheets::PdfRenderer.render(
          practice_sheet: practice_sheet,
          student: student,
          questions: questions
        )
      end
    end

    # 按 (filename, category, student_id) 幂等查找或创建 MediaAsset，并跳过外部分析器以保离线稳定。
    def ensure_asset!(filename:, category:, content_type:, uploaded_by:, owner_user:, student: nil, campus: nil)
      existing = MediaAsset.joins(file_attachment: :blob)
        .where(category: category, student_id: student&.id, active_storage_blobs: { filename: filename })
        .first
      return existing if existing.present?

      bytes = yield
      asset = MediaAsset.new(
        uploaded_by: uploaded_by,
        owner_user: owner_user,
        student: student,
        campus: student&.campus || campus,
        category: category,
        moderation_status: "approved"
      )
      asset.file.attach(
        io: StringIO.new(bytes),
        filename: filename,
        content_type: content_type,
        identify: false
      )
      asset.save!
      asset
    end

    # 生成暖宣纸风格 RGB PNG：顶部色带、纸张横线/网格、左侧页边距线及随 variant 变化的模拟字迹条。
    def build_stationery_png(theme: :homework, width: 300, height: 200, variant: 0)
      palette = THEMES.fetch(theme, THEMES[:homework])
      bg = rgb(palette[:bg])
      header = rgb(palette[:header])
      line = rgb(palette[:line])
      accent = rgb(palette[:accent])
      ink = rgb(palette[:ink])
      paper_white = rgb([ 255, 255, 255 ])

      header_h = [ (height * 0.17).to_i, 24 ].max
      margin_x = 24
      blank_row = bg * width
      header_row = header * width
      rule_row = line * width

      raw = String.new(encoding: Encoding::BINARY, capacity: (width * 3 + 1) * height)
      seed = variant.to_i.abs

      height.times do |y|
        row =
          if y < header_h
            header_row.dup
          elsif y == header_h || y == height - 1
            rule_row.dup
          elsif y >= header_h + 22 && ((y - header_h) % 22).zero?
            rule_row.dup
          else
            blank_row.dup
          end

        if y < header_h
          # 顶部抬头装饰条与右上角印章圆角块（用于区分不同模拟图）
          if y.between?(header_h / 2 - 3, header_h / 2 + 3)
            fill_span(row, width, 16, 76 + (seed % 4) * 14, paper_white)
            fill_span(row, width, width - 58, 42, accent)
          end
        else
          # 左右细边线与左侧书页竖线
          fill_span(row, width, 0, 1, line)
          fill_span(row, width, width - 1, 1, line)
          fill_span(row, width, margin_x, 2, line)

          if palette[:grid]
            x = margin_x + 28
            while x < width - 12
              fill_span(row, width, x, 1, line)
              x += 28
            end
          end

          # 在横线行间绘制不同长度的模拟字迹色条，便于画廊肉眼区分
          rel = y - header_h
          band = rel / 22
          offset = rel % 22
          if band >= 1 && offset.between?(9, 13)
            bar_w = 110 + ((band * 37 + seed * 53) % [ width - 160, 40 ].max)
            fill_span(row, width, margin_x + 14, bar_w, ink)
            if ((band + seed) % 3).zero?
              fill_span(row, width, margin_x + 14 + bar_w + 8, 22, accent)
            end
          end
        end

        raw << "\x00".b
        raw << row
      end

      encode_png(width: width, height: height, raw_scanlines: raw)
    end

    # 生成标准 8kHz / 16-bit / 单声道静音 WAV，确保播放器与二进制魔数校验合法。
    def build_silent_wav(duration_ms: 250)
      sample_rate = 8000
      channels = 1
      bits_per_sample = 16
      sample_count = [ (sample_rate * duration_ms / 1000.0).round, 80 ].max
      data_size = sample_count * channels * (bits_per_sample / 8)
      byte_rate = sample_rate * channels * (bits_per_sample / 8)
      block_align = channels * (bits_per_sample / 8)

      header = String.new(encoding: Encoding::BINARY)
      header << "RIFF".b << [ 36 + data_size ].pack("V") << "WAVE".b
      header << "fmt ".b << [ 16, 1, channels, sample_rate, byte_rate, block_align, bits_per_sample ].pack("VvvVVvv")
      header << "data".b << [ data_size ].pack("V")
      header << ("\x00".b * data_size)
      header
    end

    private

    def rgb(triple)
      triple.pack("C3")
    end

    def fill_span(row, width, start_x, span_w, color_bytes)
      x0 = [ start_x.to_i, 0 ].max
      x1 = [ (start_x + span_w).to_i, width ].min
      return if x1 <= x0

      row[x0 * 3, (x1 - x0) * 3] = color_bytes * (x1 - x0)
    end

    def encode_png(width:, height:, raw_scanlines:)
      ihdr = [ width, height, 8, 2, 0, 0, 0 ].pack("N2C5")
      idat = Zlib::Deflate.deflate(raw_scanlines, Zlib::BEST_SPEED)
      PNG_SIGNATURE +
        png_chunk("IHDR", ihdr) +
        png_chunk("IDAT", idat) +
        png_chunk("IEND", "".b)
    end

    def png_chunk(type, data)
      type_bin = type.b
      [ data.bytesize ].pack("N") + type_bin + data + [ Zlib.crc32(type_bin + data) ].pack("N")
    end
  end
end
