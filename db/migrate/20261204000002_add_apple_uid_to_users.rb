class AddAppleUidToUsers < ActiveRecord::Migration[7.2]
  def change
    add_column :users, :apple_uid, :string
    add_column :users, :apple_refresh_token, :string

    add_index :users, :apple_uid, unique: true
  end
end
