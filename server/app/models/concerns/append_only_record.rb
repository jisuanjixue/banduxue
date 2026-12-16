# Enforces strict append-only immutability at the ActiveRecord model layer:
# once persisted, records reject in-place UPDATE, DELETE, destroy, update_all, and delete_all
# (both class-level and relation-scoped) by raising ActiveRecord::ReadOnlyRecord.
module AppendOnlyRecord
  extend ActiveSupport::Concern

  module RelationGuard
    def update_all(*)
      raise ActiveRecord::ReadOnlyRecord, "#{klass.append_only_record_label}只增不改，禁止批量修改"
    end

    def delete_all(*)
      raise ActiveRecord::ReadOnlyRecord, "#{klass.append_only_record_label}只增不改，禁止批量删除"
    end
  end

  included do
    class_attribute :append_only_record_label, instance_writer: false, default: "审计记录"

    before_update :raise_immutable_record!, prepend: true
    before_destroy :raise_immutable_record!, prepend: true

    relation_delegate_class(ActiveRecord::Relation).prepend(RelationGuard)
  end

  class_methods do
    def append_only_label(label)
      self.append_only_record_label = label
    end

    def update_all(*)
      raise ActiveRecord::ReadOnlyRecord, "#{append_only_record_label}只增不改，禁止批量修改"
    end

    def delete_all(*)
      raise ActiveRecord::ReadOnlyRecord, "#{append_only_record_label}只增不改，禁止批量删除"
    end
  end

  def readonly?
    persisted?
  end

  def delete
    raise_immutable_record!
  end

  private

  def raise_immutable_record!
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.append_only_record_label}只增不改，禁止原地修改或物理删除"
  end
end
