class AddRiddenAtToRides < ActiveRecord::Migration[7.2]
  def change
    # Optional: older rides and rides logged on the web only have a date
    add_column :rides, :ridden_at, :datetime
  end
end
