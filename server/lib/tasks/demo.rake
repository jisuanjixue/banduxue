# frozen_string_literal: true

namespace :demo do
  desc "仅开发环境：幂等叠加伴读学全量演示假数据（不删除手工录入数据）"
  task seed: :environment do
    require Rails.root.join("db/seeds/full_demo")
    summary = DemoSeeds::Runner.seed!
    print_demo_seed_summary("demo:seed", summary)
  end

  desc "仅开发环境：平滑清空开发库/队列/本地附件并重建全量演示假数据（不 DROP DATABASE）"
  task reset: :environment do
    require Rails.root.join("db/seeds/full_demo")
    summary = DemoSeeds::Runner.reset!
    print_demo_seed_summary("demo:reset", summary)
  end

  def print_demo_seed_summary(command, summary)
    puts ""
    puts "=== 伴读学 #{command} 完成（基准日期：#{summary[:today]}） ==="
    puts "提示：若终端启用了 mise，请先 cd 到 server/ 再前置 PATH=\"$HOME/.rbenv/shims:$PATH\"。"
    puts "已填充表计数："
    summary[:counts].each do |table, count|
      puts "  - #{table}: #{count}"
    end
    puts "固定家长绑定邀请码："
    puts "  - 陈乐乐（家庭成员，可复用 5 次）：#{summary[:invitations][:lele_family]}"
    puts "  - 林浩宇（6 位家长满员拦截测试）：#{summary[:invitations][:full_family]}"
    puts "  - 许安然（未绑家长首位主家长绑定）：#{summary[:invitations][:unbound_primary]}"
    puts "干净未报名访客手机号（零记录）：#{summary[:clean_guest_phone]}"
    puts ""
  end
end
