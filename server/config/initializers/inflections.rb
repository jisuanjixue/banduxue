# Explicit domain inflection so `campus` always pluralizes to `campuses`
# across ActiveRecord table names, foreign keys, and route helpers.
ActiveSupport::Inflector.inflections(:en) do |inflect|
  inflect.irregular "campus", "campuses"
end
