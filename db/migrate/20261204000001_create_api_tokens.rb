require 'digest'

class CreateApiTokens < ActiveRecord::Migration[7.2]
  def up
    create_table :api_tokens do |t|
      t.references :user, null: false, foreign_key: true
      t.string :token_digest, null: false
      t.timestamps
    end
    add_index :api_tokens, :token_digest, unique: true

    # move existing tokens
    select_all('SELECT id, api_token FROM users WHERE api_token IS NOT NULL').to_a.each do |row|
      execute <<~SQL
        INSERT INTO api_tokens (user_id, token_digest, created_at, updated_at)
        VALUES (#{row['id'].to_i},
        #{quote(Digest::SHA256.hexdigest(row['api_token']))}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end

    remove_index :users, :api_token
    remove_column :users, :api_token
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
