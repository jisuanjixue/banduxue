class AddWechatServiceOpenidToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :wechat_service_openid, :string
    add_index :users, :wechat_service_openid
  end
end
