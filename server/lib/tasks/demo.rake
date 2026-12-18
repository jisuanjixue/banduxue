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
    puts "=================================================================="
    puts "伴读学 #{command} 执行完成（基准日期：#{summary[:today]}，共 #{summary[:counts].size} 张业务表）"
    puts "=================================================================="
    puts ""
    puts "[1] 本地运行与环境提示"
    puts '  - 若终端启用了 mise，请先 cd 到 server/ 再前置 rbenv 路径：'
    puts '    cd server && PATH="$HOME/.rbenv/shims:$PATH" bin/rails demo:seed'
    puts '  - 首次使用或重置前，如队列库尚未初始化，请先执行：'
    puts '    cd server && PATH="$HOME/.rbenv/shims:$PATH" bin/rails db:prepare'
    puts '  - demo:seed 为幂等叠加（保留手工数据）；demo:reset 为平滑清空重建（不删库）。'
    puts ""
    puts "[2] 数据表计数（业务表 #{summary[:counts].size} 张 + 私有附件表）"
    summary[:counts].each_slice(3) do |slice|
      line = slice.map { |table, count| format("%-36s %3d", table, count) }.join(" | ")
      puts "  #{line}"
    end
    storage = summary[:storage_counts] || {}
    puts "  active_storage_blobs: #{storage["active_storage_blobs"].to_i} | active_storage_attachments: #{storage["active_storage_attachments"].to_i} | user_sessions: #{storage["user_sessions"].to_i}"
    puts ""
    puts "[3] 各角色测试账号（无密码，使用微信手机号授权或 mock_phone:<11位> 登录）"
    puts "  手机号       | 角色 / 称呼                 | 可测重点"
    puts "  -------------|-----------------------------|--------------------------------------------"
    puts "  13800000001  | 管理员/辅导老师/家长 王管理员| 品牌负责人（双校区全览、三角色切换、可建校区）"
    puts "  13800000004  | 管理员 张分校管理员         | 东门分校受限管理员（仅见东门 4 学员/2 线索/1 卡）"
    puts "  13800000002  | 辅导老师 李辅导老师         | 总校中高年级提效组（待发草稿、错题闭环、PDF）"
    puts "  13800000006  | 辅导老师 孙辅导老师         | 总校低年级习惯组（林浩宇跨组代管、唐子墨降级）"
    puts "  13800000005  | 辅导老师 赵辅导老师         | 东门分校（苏沐辰静止生成中、陆景明请假）"
    puts "  13800000003  | 家长 乐乐妈妈               | 双学员切换：陈乐乐（在托）+ 周依依（已到期只读）"
    puts "  13800000101  | 家长 浩宇妈妈（首位主家长） | 林浩宇（6 位家长满员户、成长报告 AI 降级隔离）"
    puts "  13800000108  | 家长 子墨爸爸               | 唐子墨（今日日报 AI 降级，家长视角不可见）"
    puts "  13800000110  | 家长 沐辰妈妈               | 苏沐辰（跨校区转校、今日日报静止生成中、勋章保留）"
    puts "  13900008801  | 访客/潜客（乐乐妈妈推荐）   | 2/2 免费诊断配额已用尽（含 2 成功 + 1 失败）"
    puts "  13900008802  | 访客/潜客（沐辰妈妈推荐）   | 1/2 配额剩余，东门分校已到店核销试托体验卡"
    puts "  13900008803  | 访客/潜客（乐乐妈妈推荐）   | 1/2 配额剩余，已报名转化并关联转介绍积分流水"
    puts "  13900008804  | 访客/潜客（自然流量无推荐） | 1/2 配额剩余，仅品牌负责人可见"
    puts "  13900008805  | 访客/潜客（星禾爸爸推荐）   | 0/2 已用（仅授权未诊断），东门分校归因"
    puts "  #{summary[:clean_guest_phone]}  | 干净未报名访客（严禁预建）  | 零记录对照号，用于验收首次授权与新人路径"
    puts ""
    puts "[4] 固定家长绑定邀请码与小程序启动参数示例"
    inv = summary[:invitations]
    puts "  - 陈乐乐（家庭成员，可复用 5 次）：#{inv[:lele_family]}"
    puts "    pages/invite-bind/index?token=#{inv[:lele_family]}"
    puts "  - 林浩宇（6 位家长满员上限拦截）：#{inv[:full_family]}"
    puts "    pages/invite-bind/index?token=#{inv[:full_family]}"
    puts "  - 许安然（未绑家长首位主家长绑定）：#{inv[:unbound_primary]}"
    puts "    pages/invite-bind/index?token=#{inv[:unbound_primary]}"
    scenes = summary[:referral_scenes] || {}
    puts "  - 老带新推荐落地页示例（乐乐妈妈 / 沐辰妈妈）："
    puts "    pages/workspace/index?scene=#{scenes[:lele]}"
    puts "    pages/workspace/index?scene=#{scenes[:muchen]}"
    puts ""
    puts "[5] 试托体验卡固定核销码（不含 0/O/1/I）"
    passes = summary[:trial_passes] || {}
    puts "  - #{passes[:issued]}：已领取待到店（总校 · 小宇 · 13900008801）"
    puts "  - #{passes[:redeemed]}：已到店核销（东门分校 · 朵朵 · 13900008802）"
    puts "  - #{passes[:converted]}：已报名转化（总校 · 糖糖 · 13900008803，顺延 7 天 + 30 积分）"
    puts ""
    puts "[6] 窄屏长文案、空状态与核心边界定位索引"
    puts "  - 超长晚托组名：东门分校 -> #{summary[:long_care_group_name]}"
    puts "  - 0 学员空晚托组：东门分校 -> #{summary[:empty_care_group_name]}"
    puts "  - 超长作业条目：实验小学 3 年 2 班今日英语作业（AI OCR 来源，陈乐乐设为免做）"
    puts "  - 超长明日叮嘱：陈乐乐昨日已发送日报（今日在辅导老师名册与作业卡片顶部置顶）"
    puts "  - 超长知识点标签：陈乐乐错题本 -> #{summary[:long_knowledge_tag]}"
    puts "  - 6 位家长满员户：林浩宇（13800000101-106）；0 位未绑家长学员：许安然"
    puts "  - 核销后余额低于勋章门槛且勋章保留：陈乐乐（46/71 分，门槛 50）；苏沐辰（27/42 分，门槛 40）"
    puts "  - 书写样本 400x400 对比图：陈乐乐周度成长报告（已发送）与月度成长报告（待确认草稿）"
    puts "  - 静态进行中状态（不入 Solid Queue）：苏沐辰今日日报 / 排队识题 / 生成中巩固练习卷 / 排队讲题卡"
    puts ""
    puts "[7] 模拟 AI 网关 15 秒超时降级与异常触发（上传文件名关键字，不区分大小写）"
    puts "  - 包含 timeout           ：触发 15 秒超时降级（AiGateway::TimeoutError）"
    puts "  - 包含 fail 或 ai_error  ：触发服务繁忙失败（AiGateway::Error）"
    puts "  - 包含 empty             ：触发作业清单空识别（0 条目）"
    puts "  - 包含 risky_text        ：触发文本内容安全拦截"
    puts "=================================================================="
    puts ""
  end
end
