class AddStudentAndCampusToMediaAssets < ActiveRecord::Migration[8.1]
  def change
    add_reference :media_assets, :student, foreign_key: true
    add_reference :media_assets, :campus, foreign_key: { to_table: :campuses }
  end
end
