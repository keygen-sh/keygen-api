# frozen_string_literal: true

# lazy_columns excludes columns from the default select and loads them on first
# access instead, e.g. for large columns that are rarely needed.
#
# see: https://github.com/fatkodima/activerecord_lazy_columns
module LazyColumns
  extend ActiveSupport::Concern

  # NB(ezekg) count would otherwise use the default select i.e. COUNT(a, b, ...)
  module Relation
    def count(column_name = nil, &)
      column_name = :all if column_name.nil? && !block_given?

      super
    end
  end

  included do
    class_attribute :lazy_column_names, instance_writer: false, default: []
  end

  class_methods do
    def lazy_columns(*columns)
      columns = columns.map(&:to_s)

      default_scope {
        select(*(column_names - lazy_column_names).map { arel_table[it] }).extending(Relation)
      } if lazy_column_names.empty?

      self.lazy_column_names += columns

      columns.each do |column|
        define_method(column) do
          load_lazy_columns(column)

          super()
        end
      end
    end
  end

  # NB(ezekg) active record would otherwise marshal unloaded lazy columns as nil, e.g.
  #           when caching, which would then be read back as loaded nil values
  def marshal_dump
    super.tap do |(attributes, *)|
      attributes.except!(*lazy_column_names.reject { has_attribute?(it) })
    end
  end

  # NB(ezekg) active record responds false for unselected columns
  def respond_to?(name, include_private = false)
    lazy_column_names.include?(name.to_s) || super
  end

  # loads the given lazy columns (or all of them) in a single query
  def load_lazy_columns(*columns)
    columns = columns.presence&.map(&:to_s) || lazy_column_names
    missing = columns.reject { has_attribute?(it) }

    return self if
      missing.empty? || new_record?

    values = self.class.unscoped.where(id:).pick(*missing)
    values = [values] if missing.one?

    missing.zip(Array(values)) { |column, value| write_attribute(column, value) }
    clear_attribute_changes(missing)

    self
  end
end
