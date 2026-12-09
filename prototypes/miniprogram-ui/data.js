/* ==========================================================================
 * 伴读学 — 原型矢量图标库、17 张任务单路由映射表与内存响应式业务数据集
 * 说明：原型数据完全驻留浏览器内存（刷新即恢复初始状态），严格使用 GLOSSARY.md 领域词汇。
 * ========================================================================== */

// 纯 SVG 线性矢量图标集（统一 24x24 视口与 1.8 线宽，杜绝使用 Emoji 充当系统图标）
window.BANDUXUE_ICONS = {
  bookOpen: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 4h6a4 4 0 0 1 4 4v13a3 3 0 0 0-3-3H2z"/><path d="M22 4h-6a4 4 0 0 0-4 4v13a3 3 0 0 1 3-3h7z"/></svg>',
  check: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>',
  clock: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
  camera: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3z"/><circle cx="12" cy="13" r="3"/></svg>',
  mic: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="2" width="6" height="11" rx="3"/><path d="M5 10a7 7 0 0 0 14 0"/><path d="M12 17v5"/><path d="M8 22h8"/></svg>',
  sparkles: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9z"/><path d="M19 16l.9 2.1L22 19l-2.1.9L19 22l-.9-2.1L16 19l2.1-.9z"/></svg>',
  alert: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/><path d="M12 9v4"/><path d="M12 17h.01"/></svg>',
  printer: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9V3h12v6"/><rect x="6" y="14" width="12" height="7"/><path d="M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2"/></svg>',
  award: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="8" r="6"/><path d="M15.5 13.5 17 22l-5-3-5 3 1.5-8.5"/></svg>',
  share: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><path d="m8.6 13.5 6.8 4"/><path d="m15.4 6.5-6.8 4"/></svg>',
  users: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>',
  building: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="2" width="16" height="20" rx="2"/><path d="M9 22v-4h6v4"/><path d="M8 6h.01"/><path d="M16 6h.01"/><path d="M8 10h.01"/><path d="M16 10h.01"/><path d="M8 14h.01"/><path d="M16 14h.01"/></svg>',
  shield: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/></svg>',
  chevronLeft: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>',
  chevronRight: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>',
  plus: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg>',
  close: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>',
  refresh: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 12a9 9 0 0 1 15-6.7L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-15 6.7L3 16"/><path d="M3 21v-5h5"/></svg>',
  fileText: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6"/><path d="M16 13H8"/><path d="M16 17H8"/></svg>',
  heart: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M19 14c1.5-1.5 3-3.2 3-5.5A5.5 5.5 0 0 0 16.5 3c-1.8 0-3 .5-4.5 2-1.5-1.5-2.7-2-4.5-2A5.5 5.5 0 0 0 2 8.5c0 2.3 1.5 4 3 5.5l7 7Z"/></svg>'
};

// 三套结构截然不同的 UI 原型变体定义
window.BANDUXUE_VARIANTS = {
  A: {
    key: "A",
    label: "A (经典底部Tab流水线)",
    summary: "微信标准底部 4-Tab 栏 + 纵向流式卡片，符合微信原生直觉，功能分区一目了然。"
  },
  B: {
    key: "B",
    label: "B (无Tab课桌矩阵+快采坞)",
    summary: "取消底部 Tab！老师端一屏双列座位矩阵 + 底部悬浮语音拍照坞；家长端一屏时间轴手账流。"
  },
  C: {
    key: "C",
    label: "C (顶部工序轨+单人焦点大卡)",
    summary: "顶部单行工序胶囊轨 + 一次聚焦一位学员的大字防误触卡片，极适合走动巡堂与长辈无障碍阅读。"
  }
};

// 17 张端到端纵向任务单与小程序前端页面的精确映射表
window.BANDUXUE_TICKETS = [
  {
    id: "01",
    group: "底座与组织建档 (01–04)",
    title: "工程底座、微信手机号登录与多角色视角切换",
    role: "auth",
    tab: "login",
    roleLabel: "登录与角色切换",
    points: [
      "体验微信手机号一键授权登录与微信图文内容安全检测拦截演示",
      "演示同一手机号身兼【店长 + 辅导老师 + 家长】三重身份时一键切换视角"
    ]
  },
  {
    id: "02",
    group: "底座与组织建档 (01–04)",
    title: "校区、日校班级、晚托组管理与辅导老师手机号授权",
    role: "manager",
    tab: "org",
    roleLabel: "店长端 · 校区与组织",
    points: [
      "店长新建/切换自家多个校区，独立维护【日校班级】字典与【晚托组】",
      "录入辅导老师手机号白名单并启停权限（支持店长本人兼任带班老师）"
    ]
  },
  {
    id: "03",
    group: "底座与组织建档 (01–04)",
    title: "学员建档、托管到期状态机与 5 天续费高亮预警",
    role: "manager",
    tab: "students",
    roleLabel: "店长端 · 学员与续期",
    points: [
      "管理学员【在托 / 已到期 / 已归档】三态流转，新建学员档案",
      "顶部高亮提示 5 天内即将到期学员（浩宇剩 3 天），支持一键续期 30 天恢复在托"
    ]
  },
  {
    id: "04",
    group: "底座与组织建档 (01–04)",
    title: "首位主家长受邀绑定与最多 6 位家庭成员自主共享",
    role: "parent",
    tab: "family",
    roleLabel: "家长端 · 家庭共享绑定",
    points: [
      "主家长自主转发邀请卡片拉爸爸、爷爷、奶奶入驻，实时演示【最多 6 人上限拦截】",
      "支持家长名下二胎/多孩一键切换（在托的“乐乐” vs 已到期的“依依”）"
    ]
  },
  {
    id: "05",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "家长在线请假、跨晚托组协同签到签退与到离校通知",
    role: "tutor",
    tab: "roster",
    roleLabel: "老师端 · 接校签到台",
    points: [
      "标灰展示家长在线请假学员（小满），拦截已到期学员点名；支持一键单选或批量到离校签到",
      "顶部支持切换同校区其他晚托组临时顶班代管（自动打上实际操作老师审计标记）"
    ]
  },
  {
    id: "06",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "开源 AI 网关底座与日校班级共享学校作业清单",
    role: "tutor",
    tab: "homework",
    roleLabel: "老师端 · 日校作业共享",
    points: [
      "按【日校班级】（如实验小学三年级2班）拍黑板照由 AI 自动拆解分科作业条目，或手动快捷添加",
      "清单保存后，同日校班级所有今日在托学员自动同步挂载，免重复录入"
    ]
  },
  {
    id: "07",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "学员个性化辅导任务增删与分项完成度、耗时记录",
    role: "tutor",
    tab: "homework",
    roleLabel: "老师端 · 个体作业耗时",
    points: [
      "在同步的班级作业基础上，为单个学员单独新增个性化加餐任务或标记今日免做",
      "支持勾选完成状态，并用【15/30/45分快捷档位】或【实时秒表计时】录入单科用时"
    ]
  },
  {
    id: "08",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "照片语音采集、AI 分学段每日学情日报与 15 秒超时降级发送",
    role: "tutor",
    tab: "roster",
    openModal: "reportEditor",
    roleLabel: "老师端 · 30秒AI日报台",
    points: [
      "传照片（可标记书写样本/含错题）+ 录10秒语音，AI 按 1-2年级 vs 3-6年级自动生成差异化日报草稿",
      "可点击模拟【AI 15秒超时降级 -> 一键填入标准评语模板】，且未经老师确认发送家长端绝不可见"
    ]
  },
  {
    id: "09",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "家长端日报已读回执、快捷点赞与“明日叮嘱”次日置顶",
    role: "parent",
    tab: "daily",
    roleLabel: "家长端 · 日报与明日叮嘱",
    points: [
      "家长点开日报自动记录首次【已读回执】，支持一键点亮“老师辛苦了”暖心反馈",
      "底部填写【明日叮嘱】提交后，切回老师端即可看到该叮嘱自动高亮置顶在学员卡片最上方"
    ]
  },
  {
    id: "10",
    group: "闭环一：每日签到与 AI 日报 (05–10)",
    title: "店长端全店出勤率与每日学情日报未发/未读督办看板",
    role: "manager",
    tab: "dashboard",
    roleLabel: "店长端 · 实时督办看板",
    points: [
      "实时查看应到/实到/请假/离校统计与各晚托组日报进度条",
      "一键筛出【已签到但未发日报】学员防每晚漏发（店长可直接点开代审发送）及家长未读名单"
    ]
  },
  {
    id: "11",
    group: "闭环二：AI 错题与巩固打印卷 (11–12)",
    title: "AI 一图多错题自动切分入库、三段状态流转与家校错题本",
    role: "tutor",
    tab: "mistakes",
    roleLabel: "老师/家长 · AI错题本",
    points: [
      "一图识别多道错题（学科、题干摘要、知识点标签、错因诊断），老师可推进【待订正→当场已订正→巩固已通关】",
      "家长端（含已到期学员只读模式）支持按学科与掌握状态筛选查看孩子个人错题本"
    ]
  },
  {
    id: "12",
    group: "闭环二：AI 错题与巩固打印卷 (11–12)",
    title: "AI 同类变式题生成与 A4 PDF 巩固练习卷导出打印及批量通关",
    role: "tutor",
    tab: "mistakes",
    openModal: "pdfPreview",
    roleLabel: "老师端 · A4巩固练习卷",
    points: [
      "勾选薄弱错题，AI 生成同类变式题（附独立尾页参考答案），直接预览 A4 PDF《巩固练习卷》连打印机",
      "孩子纸质练习全对后，点击【全部练习过关】一键将关联错题批量更新为“巩固已通关”"
    ]
  },
  {
    id: "13",
    group: "闭环三：习惯积分与成长留存 (13–14)",
    title: "习惯积分规则配置、日报快捷加分、荣誉勋章墙与线下核销",
    role: "parent",
    tab: "growth",
    roleLabel: "家长/老师 · 积分与勋章",
    points: [
      "老师发日报顺手勾选习惯加分项原子入账、自动解锁荣誉勋章，并支持线下兑换文具手动核销扣分",
      "家长端与孩子共同查看习惯积分存折流水与荣誉勋章墙"
    ]
  },
  {
    id: "14",
    group: "闭环三：习惯积分与成长留存 (13–14)",
    title: "周度/月度成长报告自动汇总与书写样本前后并排对比推送",
    role: "parent",
    tab: "growth",
    roleLabel: "家长/老师 · 书写对比周月报",
    points: [
      "自动汇总作业平均耗时下降趋势、累计消灭错题数，并并排展示【入托首张 vs 最新书写样本】字迹对比",
      "切换到“依依（已到期）”可验证到期家长只读查看历史报告与温情续期提醒的留存设计"
    ]
  },
  {
    id: "15",
    group: "闭环四：隐私晒娃与裂变获客 (15–17)",
    title: "潜客手机号授权与限 2 次免费 AI 访客诊断线索采集",
    role: "guest",
    tab: "diagnose",
    roleLabel: "访客端 · 限2次AI错题诊断",
    points: [
      "未报名潜客授权微信手机号后免费体验 2 次拍错题 AI 薄弱点诊断，实时推送手机号线索给店长",
      "连续点击体验可真实测试【2次配额用尽后第3次精准拦截并平滑引导领取试托体验卡】"
    ]
  },
  {
    id: "16",
    group: "闭环四：隐私晒娃与裂变获客 (15–17)",
    title: "试托体验卡在线预约领取、店长到店核销与报名转化奖励台账",
    role: "manager",
    tab: "leads",
    roleLabel: "访客领卡 & 店长核销转化",
    points: [
      "访客端一键预约生成带核销码的《试托体验卡》（自动绑定推荐老家长“乐乐妈妈”归因）",
      "店长端在招生线索台一键执行【确认到店核销】→【确认报名转化并给老家长顺延 7 天托管期】"
    ]
  },
  {
    id: "17",
    group: "闭环四：隐私晒娃与裂变获客 (15–17)",
    title: "隐私脱敏晒娃进步海报 Canvas 合成与老家长专属推荐码闭环",
    role: "parent",
    tab: "daily",
    openModal: "posterCanvas",
    roleLabel: "家长端 · Canvas隐私晒娃海报",
    points: [
      "真实 HTML5 Canvas 绘制朋友圈海报：默认隐去真名与日校班级全称（仅展示小名、进步数据与书写对比）",
      "点击弹窗内【模拟新家长长按识别海报太阳码】可一键跳转访客体验页并自动锁定老带新推荐关系"
    ]
  }
];

// 内存状态树初始化
window.createInitialBanduxueState = function () {
  return {
    activeTicketId: "05",
    currentRole: "tutor",
    ownedRoles: ["manager", "tutor", "parent"],
    selectedCampusId: "c1",
    selectedCareGroupId: "cg1",
    currentTutorName: "李知夏老师",
    tutorTab: "roster",
    parentTab: "daily",
    managerTab: "dashboard",
    guestTab: "diagnose",
    selectedParentStudentId: "s1",
    focusStudentIndex: 0,
    selectedDeskStudentId: "s1",
    activeReportStudentId: "s1",
    selectedHomeworkClassId: "sc1",
    selectedHomeworkStudentId: "s1",
    mistakeFilterSubject: "全部",
    activeTimerTaskKey: "",
    timerSeconds: 0,

    // 校区列表
    campuses: [
      { id: "c1", name: "实验小学南门总校", address: "南门书香街 18 号 2 楼", phone: "138-0013-8801", active: true },
      { id: "c2", name: "育才路二分校", address: "育才路阳光里 6 栋底商", phone: "138-0013-8802", active: true }
    ],

    // 日校班级字典（用于同班共享当日学校作业清单）
    schoolClasses: [
      { id: "sc1", campusId: "c1", name: "实验小学三年级2班", grade: 3 },
      { id: "sc2", campusId: "c1", name: "实验小学一年级1班", grade: 1 },
      { id: "sc3", campusId: "c1", name: "实验小学五年级3班", grade: 5 }
    ],

    // 晚托组与辅导老师白名单
    careGroups: [
      { id: "cg1", campusId: "c1", name: "李老师 3-4年级精辅组", tutorName: "李知夏老师", tutorPhone: "139****2048", isSelf: true },
      { id: "cg2", campusId: "c1", name: "张老师 1-2年级习惯组", tutorName: "张明远老师", tutorPhone: "137****6612", isSelf: false }
    ],

    tutors: [
      { id: "t1", name: "李知夏老师", phone: "13910242048", groupName: "李老师 3-4年级精辅组", active: true, rolesText: "辅导老师 / 兼本校家长" },
      { id: "t2", name: "张明远老师", phone: "13788996612", groupName: "张老师 1-2年级习惯组", active: true, rolesText: "辅导老师" },
      { id: "t3", name: "王校长(你)", phone: "13800138000", groupName: "全校区督导兼代班", active: true, rolesText: "店长 / 辅导老师" }
    ],

    // 学员档案（覆盖 1-2低年级、3-4中年级、5天内到期预警、今日请假、已到期只读留存 5 类典型样本）
    students: [
      {
        id: "s1",
        campusId: "c1",
        careGroupId: "cg1",
        schoolClassId: "sc1",
        name: "陈乐乐",
        nickname: "乐乐",
        grade: 3,
        expiryDate: "2027-01-15",
        daysLeft: 38,
        lifecycle: "in_care",
        attendance: "arrived",
        arriveTime: "16:38",
        departTime: "",
        leaveReason: "",
        operatedBy: "李知夏老师",
        points: 128,
        totalEarnedPoints: 168,
        nextDayNote: "明天 19:50 妈妈提前接走看牙；两位数进位乘法麻烦李老师再盯一下。",
        nextDayNoteBy: "乐乐妈妈",
        nextDayNoteAck: false,
        handwritingEarlyLabel: "11月08日 入托首周样本",
        handwritingLatestLabel: "12月08日 今日书写样本",
        customTasks: [
          { id: "ct1", subject: "数学加餐", title: "进位乘法专项订正 4 道", status: "done", minutes: 15 }
        ],
        report: {
          status: "sent",
          voiceTranscript: "乐乐今天口算比上周快了8分钟，两位数乘两位数有一道漏加进位，讲完当场订正全对，书写很工整。",
          aiHighlight: "今日数学作业专注度极高，全程仅用 35 分钟一气呵成，比上周同题量提速约 20%！书写横平竖直，已收录为本周优秀书写样本。",
          aiDetail: "【数学】两位数乘两位数出现 1 道漏加十位进位错题，经老师引导用“进位小数字标在横线上”的方法当场重算全对；【语文】生字词听写全对。",
          aiAdvice: "回家后无需额外加题，睡前可随口表扬孩子“听说今天在晚托班算术又快字又漂亮”，强化他的时间管理成就感。",
          isHandwritingSample: true,
          hasMistakePhoto: true,
          selectedPointIds: ["hp1", "hp2", "hp3"],
          pointsAwarded: true,
          readAt: "19:46（乐乐妈妈 已读）",
          reaction: "老师辛苦了"
        }
      },
      {
        id: "s2",
        campusId: "c1",
        careGroupId: "cg1",
        schoolClassId: "sc1",
        name: "林浩宇",
        nickname: "浩宇",
        grade: 3,
        expiryDate: "2026-12-11",
        daysLeft: 3,
        lifecycle: "in_care",
        attendance: "arrived",
        arriveTime: "16:41",
        departTime: "",
        leaveReason: "",
        operatedBy: "李知夏老师",
        points: 86,
        totalEarnedPoints: 96,
        nextDayNote: "",
        nextDayNoteBy: "",
        nextDayNoteAck: false,
        handwritingEarlyLabel: "11月12日 入托字迹",
        handwritingLatestLabel: "12月08日 最新字迹",
        customTasks: [],
        report: {
          status: "ready_for_review",
          voiceTranscript: "浩宇今天语文阅读理解找中心句有点卡壳，带着画了段落关键词后自己做出来了，英语朗读很流利。",
          aiHighlight: "浩宇今日英语跟读发音饱满流利，语文阅读理解在学会“圈画首尾中心句”后独立完成了订正。",
          aiDetail: "各项校内作业均已完成，总用时 59 分钟；阅读理解审题习惯正在稳步建立。",
          aiAdvice: "浩宇本期托管还剩 3 天即将满月，本周五将为您生成月度字迹与错题进步对比报告，今晚回家可多鼓励他分享学会的找中心句小窍门。",
          isHandwritingSample: true,
          hasMistakePhoto: true,
          selectedPointIds: ["hp1", "hp3"],
          pointsAwarded: false,
          readAt: "",
          reaction: ""
        }
      },
      {
        id: "s3",
        campusId: "c1",
        careGroupId: "cg1",
        schoolClassId: "sc1",
        name: "周小满",
        nickname: "小满",
        grade: 3,
        expiryDate: "2027-02-20",
        daysLeft: 74,
        lifecycle: "in_care",
        attendance: "leave",
        arriveTime: "",
        departTime: "",
        leaveReason: "下午去儿童医院复查视力，今日晚托请假一天",
        operatedBy: "小满爸爸(在线请假)",
        points: 95,
        totalEarnedPoints: 95,
        nextDayNote: "",
        nextDayNoteBy: "",
        nextDayNoteAck: false,
        handwritingEarlyLabel: "10月入托样本",
        handwritingLatestLabel: "12月样本",
        customTasks: [],
        report: {
          status: "collecting",
          voiceTranscript: "",
          aiHighlight: "",
          aiDetail: "",
          aiAdvice: "",
          isHandwritingSample: false,
          hasMistakePhoto: false,
          selectedPointIds: [],
          pointsAwarded: false,
          readAt: "",
          reaction: ""
        }
      },
      {
        id: "s5",
        campusId: "c1",
        careGroupId: "cg2",
        schoolClassId: "sc2",
        name: "苏朵朵",
        nickname: "朵朵",
        grade: 1,
        expiryDate: "2027-03-01",
        daysLeft: 83,
        lifecycle: "in_care",
        attendance: "pending",
        arriveTime: "",
        departTime: "",
        leaveReason: "",
        operatedBy: "",
        points: 110,
        totalEarnedPoints: 110,
        nextDayNote: "一年级握笔容易大拇指内扣，麻烦老师提醒“一寸一尺一拳”坐姿。",
        nextDayNoteBy: "朵朵奶奶",
        nextDayNoteAck: false,
        handwritingEarlyLabel: "11月拼音田字格样本",
        handwritingLatestLabel: "12月生字田字格样本",
        customTasks: [],
        report: {
          status: "ready_for_review",
          voiceTranscript: "朵朵今天一年级无书面家庭作业，在校区做了15分钟看图写话绘本阅读和20以内凑十法口算，坐姿端正握笔没有内扣。",
          aiHighlight: "【1–2年级习惯养成专版】朵朵今日全程保持“一尺一拳一寸”标准坐姿，握笔拇指放松未内扣，专注阅读绘本 20 分钟不离座！",
          aiDetail: "完成 20 以内凑十法口算卡 30 道（全对，用时 8 分钟）；田字格描红“水、火、山”起笔落笔压线准确。",
          aiAdvice: "低年级重在护眼坐姿与阅读兴趣，睡前可听朵朵讲一讲今天在绘本里读到的小故事。",
          isHandwritingSample: true,
          hasMistakePhoto: false,
          selectedPointIds: ["hp2", "hp4"],
          pointsAwarded: false,
          readAt: "",
          reaction: ""
        }
      },
      {
        id: "s4",
        campusId: "c1",
        careGroupId: "cg1",
        schoolClassId: "sc3",
        name: "陈依依",
        nickname: "依依",
        grade: 5,
        expiryDate: "2026-12-01",
        daysLeft: -7,
        lifecycle: "expired",
        attendance: "pending",
        arriveTime: "",
        departTime: "",
        leaveReason: "",
        operatedBy: "",
        points: 215,
        totalEarnedPoints: 245,
        nextDayNote: "",
        nextDayNoteBy: "",
        nextDayNoteAck: true,
        handwritingEarlyLabel: "10月09日 入托书写样本",
        handwritingLatestLabel: "11月30日 结期书写样本",
        customTasks: [],
        report: {
          status: "sent",
          voiceTranscript: "依依五年级小数除法与多边形面积掌握扎实。",
          aiHighlight: "【历史归档日报 · 11月30日】依依在上一托管周期累计攻克五年级数学错题 18 道，作业日均耗时缩短 22 分钟。",
          aiDetail: "平行四边形与梯形面积推导应用题已全部订正通关。",
          aiAdvice: "续期后可继续开启期末专项查漏补缺练习卷定制。",
          isHandwritingSample: true,
          hasMistakePhoto: true,
          selectedPointIds: ["hp1"],
          pointsAwarded: true,
          readAt: "11-30 20:10（已读）",
          reaction: "已阅，回家配合巩固"
        }
      }
    ],

    // 按“日校班级 + 今日”共享的学校作业清单
    schoolHomeworkByClass: {
      sc1: [
        { id: "hw1", subject: "数学", title: "课本 P42 两位数乘两位数竖式计算第 1-8 题", defaultMinutes: 20, statusByStudent: { s1: "done", s2: "done" }, minutesByStudent: { s1: 15, s2: 22 } },
        { id: "hw2", subject: "语文", title: "第六单元生字词抄写 2 遍并默写古诗《望天门山》", defaultMinutes: 20, statusByStudent: { s1: "done", s2: "in_progress" }, minutesByStudent: { s1: 20, s2: 25 } },
        { id: "hw3", subject: "英语", title: "Unit 4 课文跟读打卡 2 遍 + 单词表识记", defaultMinutes: 15, statusByStudent: { s1: "exempt", s2: "done" }, minutesByStudent: { s1: 0, s2: 12 } }
      ],
      sc2: [
        { id: "hw4", subject: "习惯与阅读", title: "一年级无书面作业：20以内凑十法口算卡 + 绘本共读20分钟", defaultMinutes: 25, statusByStudent: { s5: "done" }, minutesByStudent: { s5: 25 } }
      ]
    },

    // 乐乐的家庭绑定成员列表（演示单学员最多绑定 6 位家长）
    familyBindings: [
      { id: "fb1", relation: "乐乐妈妈（主家长）", phone: "139****2048", isPrimary: true },
      { id: "fb2", relation: "乐乐爸爸", phone: "138****5519", isPrimary: false },
      { id: "fb3", relation: "乐乐奶奶", phone: "136****0921", isPrimary: false },
      { id: "fb4", relation: "乐乐爷爷", phone: "135****3310", isPrimary: false }
    ],

    // 个人错题本记录（三段状态机：pending_correction -> corrected_on_site -> mastered）
    mistakes: [
      {
        id: "m1",
        studentId: "s1",
        subject: "数学",
        date: "12-08",
        summary: "38 × 26 竖式计算中，十位 3×6=18 忘记加上个位进上来的 4，算成 948（正确 988）。",
        tags: ["三年级数学", "两位数乘两位数", "连续进位乘法"],
        cause: "计算习惯：进位数字未做标记导致漏加",
        status: "corrected_on_site",
        selectedForPdf: true
      },
      {
        id: "m2",
        studentId: "s1",
        subject: "数学",
        date: "12-06",
        summary: "长方形菜地一面靠墙围篱笆，长 12 米宽 8 米，至少需要多少米篱笆？误套用 (12+8)×2=40 米。",
        tags: ["三年级数学", "长方形周长变式", "靠墙围篱笆"],
        cause: "审题漏条件：忽略“一面靠墙”与“至少（长边靠墙）”",
        status: "pending_correction",
        selectedForPdf: true
      },
      {
        id: "m3",
        studentId: "s1",
        subject: "语文",
        date: "12-04",
        summary: "“孤帆远影碧空尽”中“孤”字右半边“瓜”误写成“爪”。",
        tags: ["三年级语文", "古诗易错字", "形近字辨析"],
        cause: "字形混淆：瓜与爪笔画漏点",
        status: "mastered",
        selectedForPdf: false
      },
      {
        id: "m4",
        studentId: "s4",
        subject: "数学",
        date: "11-28",
        summary: "梯形面积公式忘记除以 2，将 (上底+下底)×高 直接作为最终面积。",
        tags: ["五年级数学", "多边形面积", "梯形公式"],
        cause: "概念推导遗漏：未结合双梯形拼平行四边形理解",
        status: "mastered",
        selectedForPdf: false
      }
    ],

    // 校区快捷习惯积分规则与荣誉勋章
    habitRules: [
      { id: "hp1", label: "按时高效完成作业", points: 5 },
      { id: "hp2", label: "书写工整卷面整洁", points: 3 },
      { id: "hp3", label: "错题当场独立订正", points: 3 },
      { id: "hp4", label: "专注坐得住不离座", points: 2 },
      { id: "hp5", label: "营养晚餐光盘行动", points: 2 }
    ],

    badges: [
      { id: "b1", name: "高效专注小达人", threshold: 50, desc: "累计获得 50 习惯积分" },
      { id: "b2", name: "卷面书法进步星", threshold: 100, desc: "累计获得 100 习惯积分" },
      { id: "b3", name: "错题清零小博士", threshold: 150, desc: "累计获得 150 习惯积分" },
      { id: "b4", name: "自律晚托小榜样", threshold: 220, desc: "累计获得 220 习惯积分" }
    ],

    pointLedgers: [
      { id: "pl1", studentId: "s1", time: "12-08 19:30", title: "每日学情日报达标（高效完成+书写工整+当场订正）", delta: 11 },
      { id: "pl2", studentId: "s1", time: "12-06 18:50", title: "线下兑奖核销：晨光太空人修正带礼盒", delta: -30 },
      { id: "pl3", studentId: "s1", time: "12-05 19:20", title: "每日学情日报达标 + 连续五天全勤奖励", delta: 15 }
    ],

    // 未报名潜客访客诊断状态（严格限免 2 次）
    guestSession: {
      phoneAuthorized: true,
      phone: "135****8829",
      referrerParentName: "乐乐妈妈（陈乐乐家长）",
      usedQuota: 1,
      maxQuota: 2,
      lastResult: {
        subject: "三年级数学 · 周长与倍数应用题",
        finding: "识别到孩子将“宽是长的一半”反向列式为乘法，且最后求周长漏乘 2。",
        advice: "建议引导孩子养成“先画线段图明晰数量关系、再列分步算式”的习惯；凭本报告到店可免费打印 6 道同类巩固题并体验 3 天晚托辅学。"
      },
      claimedPassCode: ""
    },

    // 店长端招生线索与试托体验卡老带新台账
    guestLeads: [
      { id: "gl1", phone: "135****8829", time: "今日 18:15", topic: "三年级数学·周长应用题诊断 (已用1/2次)", referrer: "乐乐妈妈" },
      { id: "gl2", phone: "186****4307", time: "昨日 20:05", topic: "二年级语文·看图写话标点诊断 (已用2/2次)", referrer: "自然扫码到访" }
    ],

    trialPasses: [
      {
        id: "tp1",
        code: "BDX-8921",
        guestPhone: "158****7741",
        childNickname: "果果",
        gradeText: "实验小学三年级",
        visitDate: "2026-12-09",
        referrerName: "乐乐妈妈",
        referrerStudentId: "s1",
        status: "issued",
        rewardNote: ""
      },
      {
        id: "tp2",
        code: "BDX-6630",
        guestPhone: "189****1203",
        childNickname: "小宇",
        gradeText: "实验小学二年级",
        visitDate: "2026-12-05",
        referrerName: "乐乐妈妈",
        referrerStudentId: "s1",
        status: "converted",
        rewardNote: "已为推荐人（陈乐乐）顺延托管到期日 +7 天，双倍好朋友积分已发"
      }
    ]
  };
};
