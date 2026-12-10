# Single private photo attached to a DailyReport (1..3 photos per report),
# carrying explicit flags for handwriting sample comparison (Ticket 14) and mistake extraction (Ticket 11).
class DailyReportPhoto < ApplicationRecord
  belongs_to :daily_report
  belongs_to :media_asset
  has_one :mistake_extraction, dependent: :nullify
  has_many :mistake_records, dependent: :nullify

  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :media_asset_id, uniqueness: {
    scope: :daily_report_id,
    message: "该照片已挂载到当前日报"
  }
end
