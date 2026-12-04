class AddUniqueIndexToTramNumbers < ActiveRecord::Migration[7.2]
  def up
    duplicates = select_values('SELECT number FROM trams GROUP BY number HAVING COUNT(*) > 1')
    raise "Duplicate tram numbers must be fixed first: #{duplicates.join(', ')}" if duplicates.any?

    add_index :trams, :number, unique: true
  end

  def down
    remove_index :trams, :number
  end
end
