class AddAppleClientIdToUsers < ActiveRecord::Migration[7.2]
  def change
    add_column :users, :apple_client_id, :string
  end
end
