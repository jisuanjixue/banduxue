class CreateIdentityAndSessionTables < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :phone_number, null: false
      t.string :wechat_openid
      t.string :wechat_unionid
      t.string :display_name, null: false, default: ""
      t.string :active_role, null: false, default: "guest"

      t.timestamps
    end
    add_index :users, :phone_number, unique: true
    add_index :users, :wechat_openid, unique: true, where: "wechat_openid IS NOT NULL"

    create_table :user_roles do |t|
      t.references :user, null: false, foreign_key: true
      t.string :role, null: false
      t.boolean :active, null: false, default: true

      t.timestamps
    end
    add_index :user_roles, [ :user_id, :role ], unique: true

    create_table :user_sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.string :token_digest, null: false
      t.string :active_role, null: false
      t.datetime :expires_at, null: false
      t.datetime :revoked_at

      t.timestamps
    end
    add_index :user_sessions, :token_digest, unique: true
  end
end
