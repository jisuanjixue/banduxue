/* ==========================================================================
 * 伴读学 — 17 张端到端任务单微信小程序交互原型主控制器
 * 包含：URL ?variant=A|B|C 变体状态同步、三套结构化布局渲染、原生 <dialog> 轻关闭兼容、
 *       真实 HTML5 Canvas 隐私脱敏海报绘制，以及 01-17 全部业务微闭环的内存交互。
 * ========================================================================== */

(function () {
  "use strict";

  var ICONS = window.BANDUXUE_ICONS;
  var VARIANTS = window.BANDUXUE_VARIANTS;
  var TICKETS = window.BANDUXUE_TICKETS;
  var state = window.createInitialBanduxueState();
  var VARIANT_KEYS = ["A", "B", "C"];
  var currentVariant = "A";
  var timerIntervalId = null;
  var toastTimeoutId = null;

  // HTML 转义工具，确保用户输入内容渲染安全
  function esc(val) {
    return String(val === undefined || val === null ? "" : val)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function iconHtml(name, extraClass) {
    return '<span class="icon ' + (extraClass || "") + '" aria-hidden="true">' + (ICONS[name] || "") + "</span>";
  }

  // 初始化并读取 URL 中的 ?variant= 参数，兼容 file:// 本地双击打开
  function initVariantFromUrl() {
    try {
      var params = new URLSearchParams(window.location.search);
      var raw = (params.get("variant") || "A").toUpperCase();
      currentVariant = VARIANT_KEYS.indexOf(raw) >= 0 ? raw : "A";
    } catch (_) {
      currentVariant = "A";
    }
  }

  function getVariantFromUrl() {
    return currentVariant;
  }

  // 更新内存与 URL 中的 ?variant= 参数（file:// 严格模式下若 replaceState 受限则静默降级为内存切换）
  function setVariantInUrl(nextKey) {
    currentVariant = VARIANT_KEYS.indexOf(nextKey) >= 0 ? nextKey : "A";
    try {
      var url = new URL(window.location.href);
      url.searchParams.set("variant", currentVariant);
      window.history.replaceState({}, "", url.toString());
    } catch (_) {
      // file:// 协议下部分浏览器限制修改地址栏，保留内存态切换不影响预览
    }
    renderAll();
  }

  function cycleVariant(delta) {
    var cur = getVariantFromUrl();
    var idx = VARIANT_KEYS.indexOf(cur);
    var nextIdx = (idx + delta + VARIANT_KEYS.length) % VARIANT_KEYS.length;
    setVariantInUrl(VARIANT_KEYS[nextIdx]);
    showToast("已切换至结构方案 " + VARIANTS[VARIANT_KEYS[nextIdx]].label);
  }

  // 顶部非阻塞轻提示
  function showToast(msg) {
    var el = document.getElementById("mp-toast");
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    if (toastTimeoutId) clearTimeout(toastTimeoutId);
    toastTimeoutId = setTimeout(function () {
      el.hidden = true;
    }, 2600);
  }

  // 辅助查找器
  function findStudent(id) {
    return state.students.find(function (s) { return s.id === id; }) || state.students[0];
  }

  function findClass(id) {
    return state.schoolClasses.find(function (c) { return c.id === id; }) || state.schoolClasses[0];
  }

  function findGroup(id) {
    return state.careGroups.find(function (g) { return g.id === id; }) || state.careGroups[0];
  }

  // 计算某学员今日作业完成数与总耗时
  function getStudentHomeworkSummary(student) {
    var list = state.schoolHomeworkByClass[student.schoolClassId] || [];
    var total = 0;
    var done = 0;
    var mins = 0;
    list.forEach(function (item) {
      var st = (item.statusByStudent && item.statusByStudent[student.id]) || "pending";
      if (st !== "exempt") {
        total += 1;
        if (st === "done") done += 1;
        mins += Number((item.minutesByStudent && item.minutesByStudent[student.id]) || 0);
      }
    });
    (student.customTasks || []).forEach(function (ct) {
      total += 1;
      if (ct.status === "done") done += 1;
      mins += Number(ct.minutes || 0);
    });
    return { total: total, done: done, minutes: mins };
  }

  // =========================================================================
  // 1. 渲染左侧 17 张任务单导航目录与顶部验收提示条
  // =========================================================================

  function renderSidebarAndBanner() {
    var nav = document.getElementById("ticket-nav-list");
    var groups = [];
    TICKETS.forEach(function (t) {
      if (groups.indexOf(t.group) < 0) groups.push(t.group);
    });

    var html = "";
    groups.forEach(function (grp) {
      html += '<div class="ticket-group-heading">' + esc(grp) + "</div>";
      TICKETS.filter(function (t) { return t.group === grp; }).forEach(function (t) {
        var activeCls = t.id === state.activeTicketId ? " is-active" : "";
        html +=
          '<button type="button" class="ticket-nav-btn' + activeCls + '" data-action="jump-ticket" data-ticket="' + t.id + '">' +
          '<span class="ticket-num num">' + t.id + "</span>" +
          '<span class="ticket-meta">' +
          '<span class="ticket-name">' + esc(t.title) + "</span>" +
          '<span class="ticket-role-tag">' + esc(t.roleLabel) + "</span>" +
          "</span></button>";
      });
    });
    nav.innerHTML = html;

    // 同步角色快捷按钮按下态
    document.querySelectorAll(".role-chip").forEach(function (btn) {
      btn.setAttribute("aria-pressed", btn.getAttribute("data-role") === state.currentRole ? "true" : "false");
    });

    // 渲染顶部当前任务单 UI 验收要点横幅
    var curTicket = TICKETS.find(function (t) { return t.id === state.activeTicketId; }) || TICKETS[0];
    var variantInfo = VARIANTS[getVariantFromUrl()];
    var banner = document.getElementById("active-ticket-banner");
    var pts = curTicket.points.map(function (p) { return "<li>" + esc(p) + "</li>"; }).join("");
    banner.innerHTML =
      '<div class="banner-top">' +
      '<h2 class="banner-ticket-title">任务单 ' + curTicket.id + "：" + esc(curTicket.title) + "</h2>" +
      '<span class="tag tag-green">当前布局：' + esc(variantInfo.label) + "</span>" +
      "</div>" +
      '<ul class="banner-points">' + pts + "</ul>";
  }

  // =========================================================================
  // 2. 渲染角色 01：微信手机号一键登录、内容安全守卫与多角色切换中心
  // =========================================================================

  function renderAuthScreen() {
    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">欢迎进入伴读学晚托小程序</h3>' +
      '<p class="card-sub">实验小学南门总校 · 自家家校与 AI 辅学工作台</p>' +
      '</div><span class="tag tag-green">Ticket 01</span></div>' +
      '<p style="font-size:13px;color:var(--ink-secondary);margin:0 0 12px;">无需注册密码，授权微信绑定手机号后自动匹配您在校区的身份（店长 / 辅导老师 / 家长 / 访客体验）。</p>' +
      '<div style="display:flex;flex-direction:column;gap:8px;">' +
      '<button type="button" class="btn btn-primary btn-block" data-action="login-as" data-role="tutor">' +
      iconHtml("shield") + '<span>微信手机号登录 → 识别为【辅导老师】</span></button>' +
      '<button type="button" class="btn btn-secondary btn-block" data-action="login-as" data-role="parent">' +
      iconHtml("users") + '<span>微信手机号登录 → 识别为【已绑定家长】</span></button>' +
      '<button type="button" class="btn btn-secondary btn-block" data-action="login-as" data-role="manager">' +
      iconHtml("building") + '<span>微信手机号登录 → 识别为【校区店长】</span></button>' +
      '<button type="button" class="btn btn-amber btn-block" data-action="login-as" data-role="guest">' +
      iconHtml("sparkles") + '<span>未在库新手机号 → 进入【潜客访客体验页】</span></button>' +
      "</div></div>" +

      '<div class="card">' +
      '<h3 class="card-title">一人多身份自由切换（个人中心组件）</h3>' +
      '<p class="card-sub">王校长/李老师同时拥有多个角色时，无需退出账号，一键切换小程序工作台：</p>' +
      '<div class="btn-row" style="margin-top:10px;">' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="login-as" data-role="manager">切至店长工作台</button>' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="login-as" data-role="tutor">切至辅导老师端</button>' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="login-as" data-role="parent">切至自家孩子家长端</button>' +
      "</div></div>" +

      '<div class="card">' +
      '<h3 class="card-title">WechatGateway 内容安全与私有签名存储守卫</h3>' +
      '<p class="card-sub">所有提交文本/作业图片均经微信官方内容安全检测，未成年人照片均签发 15 分钟私有签名链接。</p>' +
      '<div style="margin-top:10px;display:flex;gap:8px;">' +
      '<input id="sec-test-input" class="input-box" type="text" value="含违规词测试：代写保过广告" aria-label="测试微信内容安全检测输入">' +
      '<button type="button" class="btn btn-danger btn-sm" data-action="test-content-sec">测试提交</button>' +
      "</div></div>"
    );
  }

  // =========================================================================
  // 3. 渲染【辅导老师端】（涵盖 Ticket 05, 06, 07, 08, 11, 12, 13）
  //    根据 Variant A / B / C 呈现三种截然不同的信息架构与布局！
  // =========================================================================

  function getActiveGroupStudents() {
    return state.students.filter(function (s) {
      return s.lifecycle === "in_care" && s.careGroupId === state.selectedCareGroupId;
    });
  }

  // 老师端公共头部：晚托组切换（含跨组临时顶班代管提示）+ 5天到期预警
  function renderTutorGroupHeader() {
    var grp = findGroup(state.selectedCareGroupId);
    var expiring = getActiveGroupStudents().filter(function (s) { return s.daysLeft >= 0 && s.daysLeft <= 5; });
    var optionsHtml = state.careGroups.map(function (g) {
      var sel = g.id === state.selectedCareGroupId ? " selected" : "";
      var tag = g.isSelf ? "（本组）" : "（同校区临时顶班代管）";
      return '<option value="' + g.id + '"' + sel + ">" + esc(g.name + tag) + "</option>";
    }).join("");

    var coverBanner = !grp.isSelf
      ? '<div class="pin-note" style="margin-top:8px;"><span>当前处于<strong>跨晚托组协同代管</strong>模式：签到与发日报将自动记录实际操作人为【' + esc(state.currentTutorName) + "】</span></div>"
      : "";

    var expiryBanner = expiring.length > 0
      ? '<div class="alert-note" style="margin-top:8px;">' +
        '<strong>续费窗口预警（剩 ≤5 天）：</strong>' +
        expiring.map(function (s) { return esc(s.nickname + "（剩 " + s.daysLeft + " 天）"); }).join("、") +
        " — 建议今晚发日报后顺带发送阶段成长报告。</div>"
      : "";

    return (
      '<div class="card" style="padding:10px 12px;">' +
      '<label class="field-label" for="tutor-group-select">当前执勤晚托组（支持同校区请假代管）</label>' +
      '<div class="toolbar-row">' +
      '<select id="tutor-group-select" class="select-box" data-action="change-care-group">' + optionsHtml + "</select>" +
      '<button type="button" class="btn btn-secondary btn-sm" data-action="batch-checkin">批量到校</button>' +
      "</div>" + coverBanner + expiryBanner + "</div>"
    );
  }

  // 单个学员在老师端的操作卡片（用于方案 A 列表流）
  function renderTutorStudentCard(s) {
    var cls = findClass(s.schoolClassId);
    var hw = getStudentHomeworkSummary(s);
    var attBadge =
      s.attendance === "leave" ? '<span class="tag tag-gray">今日已请假</span>' :
      s.attendance === "arrived" ? '<span class="tag tag-green num">已到校 ' + esc(s.arriveTime) + "</span>" :
      s.attendance === "departed" ? '<span class="tag tag-gray num">已离校 ' + esc(s.departTime) + "</span>" :
      '<span class="tag tag-amber">待接校签到</span>';

    var repBadge =
      s.report.status === "sent" ? '<span class="tag tag-green">日报已发 · ' + (s.report.readAt ? "家长已读" : "家长未读") + "</span>" :
      s.report.status === "ready_for_review" ? '<span class="tag tag-amber">AI草稿待确认</span>' :
      s.report.status === "ai_fallback" ? '<span class="tag tag-red">AI超时·手动模板待发</span>' :
      '<span class="tag tag-gray">待采集日报</span>';

    var noteHtml = s.nextDayNote && !s.nextDayNoteAck
      ? '<div class="pin-note" style="margin-bottom:10px;">' +
        "<div><strong>置顶明日叮嘱（" + esc(s.nextDayNoteBy) + "）：</strong>" + esc(s.nextDayNote) + "</div>" +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="ack-note" data-id="' + s.id + '">已知悉</button>' +
        "</div>"
      : "";

    var leaveHtml = s.attendance === "leave"
      ? '<p style="margin:6px 0;font-size:13px;color:var(--ink-muted);">请假说明：' + esc(s.leaveReason) + "</p>"
      : "";

    return (
      '<article class="card">' +
      noteHtml +
      '<div class="card-header">' +
      "<div>" +
      '<h3 class="card-title">' + esc(s.name) + "（" + esc(s.nickname) + "）" +
      (s.daysLeft <= 5 ? ' <span class="tag tag-red num">剩' + s.daysLeft + "天到期</span>" : "") +
      "</h3>" +
      '<p class="card-sub">' + esc(cls.name) + ' · 习惯积分 <span class="num">' + s.points + "</span> 分</p>" +
      "</div>" + attBadge +
      "</div>" +
      leaveHtml +
      '<div class="toolbar-row" style="margin:8px 0;font-size:13px;color:var(--ink-secondary);">' +
      '<span class="num">今日作业：' + hw.done + "/" + hw.total + " 项 · 共 " + hw.minutes + " 分钟</span>" +
      repBadge +
      "</div>" +
      '<div class="btn-row">' +
      (s.attendance === "pending"
        ? '<button type="button" class="btn btn-primary btn-sm" data-action="checkin" data-id="' + s.id + '">' + iconHtml("check") + "<span>已安全到校</span></button>"
        : "") +
      (s.attendance === "arrived"
        ? '<button type="button" class="btn btn-secondary btn-sm" data-action="checkout" data-id="' + s.id + '">已离校签退</button>'
        : "") +
      (s.attendance !== "leave"
        ? '<button type="button" class="btn btn-secondary btn-sm" data-action="go-student-hw" data-id="' + s.id + '">记作业耗时</button>' +
          '<button type="button" class="btn btn-primary btn-sm" data-action="open-report-modal" data-id="' + s.id + '">' + iconHtml("mic") + '<span>30秒AI日报</span></button>'
        : "") +
      '<button type="button" class="btn btn-sm btn-amber" data-action="open-redeem-modal" data-id="' + s.id + '">兑奖核销</button>' +
      "</div></article>"
    );
  }

  // 老师端 Tab 2：日校班级共享学校作业清单 + 个体作业耗时（Ticket 06 & 07）
  function renderTutorHomeworkScreen() {
    var clsOptions = state.schoolClasses.map(function (c) {
      var sel = c.id === state.selectedHomeworkClassId ? " selected" : "";
      return '<option value="' + c.id + '"' + sel + ">" + esc(c.name) + "</option>";
    }).join("");

    var hwList = state.schoolHomeworkByClass[state.selectedHomeworkClassId] || [];
    var syncedCount = state.students.filter(function (s) {
      return s.lifecycle === "in_care" && s.schoolClassId === state.selectedHomeworkClassId;
    }).length;

    var classItemsHtml = hwList.map(function (item) {
      return (
        '<div style="padding:8px 0;border-bottom:1px solid var(--border-subtle);display:flex;justify-content:space-between;gap:8px;font-size:13px;">' +
        "<div><strong>【" + esc(item.subject) + "】</strong>" + esc(item.title) + "</div>" +
        '<span class="tag tag-gray num">预计' + item.defaultMinutes + "分</span></div>"
      );
    }).join("");

    // 个体学员作业耗时面板
    var inCareList = state.students.filter(function (s) { return s.lifecycle === "in_care"; });
    var curStu = findStudent(state.selectedHomeworkStudentId);
    if (curStu.lifecycle !== "in_care") curStu = inCareList[0];

    var stuOptions = inCareList.map(function (s) {
      var sel = s.id === curStu.id ? " selected" : "";
      return '<option value="' + s.id + '"' + sel + ">" + esc(s.name + "（" + findClass(s.schoolClassId).name + "）") + "</option>";
    }).join("");

    var stuClassHw = state.schoolHomeworkByClass[curStu.schoolClassId] || [];
    var stuTasksHtml = stuClassHw.map(function (item) {
      var st = (item.statusByStudent && item.statusByStudent[curStu.id]) || "pending";
      var mins = (item.minutesByStudent && item.minutesByStudent[curStu.id]) || 0;
      var timerKey = curStu.id + ":" + item.id;
      var isTiming = state.activeTimerTaskKey === timerKey;
      return (
        '<div style="padding:10px 0;border-bottom:1px solid var(--border-subtle);">' +
        '<div class="toolbar-row">' +
        '<span style="font-size:14px;font-weight:600;' + (st === "exempt" ? "text-decoration:line-through;color:var(--ink-muted);" : "") + '">' +
        "【" + esc(item.subject) + "】" + esc(item.title) + "</span>" +
        '<span class="tag ' + (st === "done" ? "tag-green" : st === "exempt" ? "tag-gray" : "tag-amber") + '">' +
        (st === "done" ? "已完成" : st === "exempt" ? "今日免做" : "辅导中") + "</span></div>" +
        '<div class="btn-row" style="margin-top:8px;">' +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="toggle-hw-done" data-stu="' + curStu.id + '" data-hw="' + item.id + '">' +
        (st === "done" ? "改回未完" : "标记完成") + "</button>" +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="set-hw-mins" data-stu="' + curStu.id + '" data-hw="' + item.id + '" data-mins="15">15分</button>' +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="set-hw-mins" data-stu="' + curStu.id + '" data-hw="' + item.id + '" data-mins="30">30分</button>' +
        '<button type="button" class="btn btn-sm ' + (isTiming ? "btn-amber" : "btn-secondary") + '" data-action="toggle-hw-timer" data-stu="' + curStu.id + '" data-hw="' + item.id + '">' +
        iconHtml("clock") + '<span class="num">' + (isTiming ? "停止(" + state.timerSeconds + "s)" : "秒表(" + mins + "分)") + "</span></button>" +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="exempt-hw" data-stu="' + curStu.id + '" data-hw="' + item.id + '">免做</button>' +
        "</div></div>"
      );
    }).join("");

    var customHtml = (curStu.customTasks || []).map(function (ct) {
      return (
        '<div style="padding:8px 0;font-size:13px;display:flex;justify-content:space-between;align-items:center;">' +
        "<span><span class='tag tag-amber'>个体加餐</span> " + esc(ct.title) + "</span>" +
        '<span class="num tag tag-green">已完成 · ' + ct.minutes + "分</span></div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">日校班级共享学校作业清单</h3>' +
      '<p class="card-sub">一人录入，同班今日 <span class="num">' + syncedCount + "</span> 位在托学员自动同步挂载</p>" +
      '</div><span class="tag tag-green">Ticket 06</span></div>' +
      '<select class="select-box" data-action="change-hw-class">' + clsOptions + "</select>" +
      '<div style="margin:8px 0;">' + classItemsHtml + "</div>" +
      '<div class="btn-row">' +
      '<button type="button" class="btn btn-primary btn-sm" data-action="ai-ocr-homework">' + iconHtml("camera") + "<span>拍作业通知 AI 自动拆条</span></button>" +
      '<button type="button" class="btn btn-secondary btn-sm" data-action="add-manual-homework">+ 手动快捷加一条</button>' +
      "</div></div>" +

      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">学员个体辅导任务与分项耗时</h3>' +
      '<p class="card-sub">支持独立增补加餐练习、快捷耗时档位与秒表计时</p>' +
      '</div><span class="tag tag-green">Ticket 07</span></div>' +
      '<select class="select-box" data-action="change-hw-student">' + stuOptions + "</select>" +
      "<div>" + stuTasksHtml + customHtml + "</div>" +
      '<button type="button" class="btn btn-secondary btn-sm btn-block" style="margin-top:10px;" data-action="add-custom-task" data-stu="' + curStu.id + '">+ 为该学员新增个性化加餐任务</button>' +
      "</div>"
    );
  }

  // 老师端 Tab 3：AI 一图多错题本与 A4 PDF 巩固练习卷导出（Ticket 11 & 12）
  function renderTutorMistakesScreen() {
    var stuMistakes = state.mistakes.filter(function (m) { return m.studentId === "s1"; });
    var selectedCount = stuMistakes.filter(function (m) { return m.selectedForPdf; }).length;

    var listHtml = stuMistakes.map(function (m) {
      var stLabel =
        m.status === "pending_correction" ? '<span class="tag tag-red">待订正</span>' :
        m.status === "corrected_on_site" ? '<span class="tag tag-amber">当场已订正</span>' :
        '<span class="tag tag-green">巩固已通关</span>';

      var nextBtnText =
        m.status === "pending_correction" ? "推进为：当场已订正" :
        m.status === "corrected_on_site" ? "推进为：巩固已通关" : "重置为待订正";

      return (
        '<div class="card">' +
        '<div class="card-header">' +
        '<label style="display:flex;align-items:center;gap:8px;font-weight:700;cursor:pointer;">' +
        '<input type="checkbox" data-action="toggle-pdf-select" data-id="' + m.id + '"' + (m.selectedForPdf ? " checked" : "") + ' style="width:20px;height:20px;">' +
        "<span>【" + esc(m.subject) + "】" + esc(m.date) + " 采集</span></label>" +
        stLabel + "</div>" +
        '<p style="margin:0 0 6px;font-size:13px;">' + esc(m.summary) + "</p>" +
        '<p style="margin:0 0 8px;font-size:12px;color:var(--coral-ink);">AI 错因诊断：' + esc(m.cause) + "</p>" +
        '<div class="btn-row" style="margin-bottom:8px;">' +
        m.tags.map(function (tg) { return '<span class="tag tag-gray">' + esc(tg) + "</span>"; }).join("") +
        "</div>" +
        '<button type="button" class="btn btn-sm btn-secondary" data-action="advance-mistake" data-id="' + m.id + '">' + nextBtnText + "</button>" +
        "</div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">陈乐乐（三年级）· AI 个人错题本</h3>' +
      '<p class="card-sub">拍 1 张带红叉作业照，Qwen2.5-VL 自动切分多道错题与错因</p>' +
      '</div><span class="tag tag-green">Ticket 11/12</span></div>' +
      '<div class="btn-row">' +
      '<button type="button" class="btn btn-secondary btn-sm" data-action="simulate-multi-mistake">' + iconHtml("camera") + "<span>模拟一图切分新错题</span></button>" +
      '<button type="button" class="btn btn-primary btn-sm" data-action="open-pdf-modal">' + iconHtml("printer") + '<span class="num">导出A4巩固卷(已选' + selectedCount + "题)</span></button>" +
      "</div></div>" +
      listHtml
    );
  }

  // 按 Variant A / B / C 组装老师端完整视图
  function renderTutorViewport(variant) {
    var topSlot = "";
    var bodyHtml = "";
    var bottomSlot = "";
    var students = getActiveGroupStudents();

    if (variant === "A") {
      if (state.tutorTab === "roster") {
        bodyHtml = renderTutorGroupHeader() + students.map(renderTutorStudentCard).join("");
      } else if (state.tutorTab === "homework") {
        bodyHtml = renderTutorHomeworkScreen();
      } else if (state.tutorTab === "mistakes") {
        bodyHtml = renderTutorMistakesScreen();
      } else {
        bodyHtml = renderAuthScreen();
      }
      bottomSlot =
        '<nav class="mp-tabbar" aria-label="老师端底部主导航">' +
        renderTabBarBtn("set-tutor-tab", "roster", state.tutorTab === "roster", "check", "接校日报") +
        renderTabBarBtn("set-tutor-tab", "homework", state.tutorTab === "homework", "bookOpen", "班级作业") +
        renderTabBarBtn("set-tutor-tab", "mistakes", state.tutorTab === "mistakes", "printer", "错题巩固") +
        renderTabBarBtn("set-tutor-tab", "profile", state.tutorTab === "profile", "users", "切换视角") +
        "</nav>";
    } else if (variant === "B") {
      // 方案 B：无底部 Tab！顶部紧凑模式胶囊 + 双列课桌座位矩阵 + 底部深色悬浮语音拍照快采坞
      topSlot =
        '<div class="mwg-tablist" role="tablist" aria-label="方案B老师驾驶舱模块">' +
        renderMwgTab("set-tutor-tab", "roster", state.tutorTab === "roster", "课桌座位矩阵") +
        renderMwgTab("set-tutor-tab", "homework", state.tutorTab === "homework", "共享作业与计时") +
        renderMwgTab("set-tutor-tab", "mistakes", state.tutorTab === "mistakes", "AI错题与打印卷") +
        "</div>";

      if (state.tutorTab === "homework") {
        bodyHtml = renderTutorHomeworkScreen();
      } else if (state.tutorTab === "mistakes") {
        bodyHtml = renderTutorMistakesScreen();
      } else {
        var curDesk = findStudent(state.selectedDeskStudentId);
        if (curDesk.careGroupId !== state.selectedCareGroupId || curDesk.lifecycle !== "in_care") {
          curDesk = students[0];
          state.selectedDeskStudentId = curDesk.id;
        }
        var tiles = students.map(function (s) {
          var hw = getStudentHomeworkSummary(s);
          var isSel = s.id === curDesk.id ? " is-selected" : "";
          var isLv = s.attendance === "leave" ? " is-leave" : "";
          var dot =
            s.attendance === "leave" ? "请假标灰" :
            s.report.status === "sent" ? "日报已发" :
            s.attendance === "arrived" ? "在店辅导中" : "待接校";
          return (
            '<button type="button" class="desk-tile' + isSel + isLv + '" data-action="select-desk" data-id="' + s.id + '">' +
            '<div class="toolbar-row" style="width:100%;"><strong>' + esc(s.nickname) + "</strong>" +
            '<span class="tag ' + (s.report.status === "sent" ? "tag-green" : "tag-amber") + '">' + dot + "</span></div>" +
            '<span style="font-size:12px;color:var(--ink-secondary);" class="num">作业 ' + hw.done + "/" + hw.total + " · " + hw.minutes + "分</span>" +
            (s.nextDayNote && !s.nextDayNoteAck ? '<span class="tag tag-amber">有明日叮嘱</span>' : "") +
            (s.daysLeft <= 5 ? '<span class="tag tag-red num">剩' + s.daysLeft + "天到期</span>" : "") +
            "</button>"
          );
        }).join("");

        bodyHtml =
          renderTutorGroupHeader() +
          '<div class="desk-matrix" role="group" aria-label="晚托教室双列座位矩阵">' + tiles + "</div>" +
          (curDesk.nextDayNote && !curDesk.nextDayNoteAck
            ? '<div class="pin-note"><div><strong>' + esc(curDesk.nickname) + "家长明日叮嘱：</strong>" + esc(curDesk.nextDayNote) + '</div><button type="button" class="btn btn-sm btn-secondary" data-action="ack-note" data-id="' + curDesk.id + '">知悉</button></div>'
            : "");

        bottomSlot =
          '<div class="mp-action-dock" role="region" aria-label="当前选中学员底部快采坞">' +
          '<div style="font-size:12px;">已选座位<br><strong>' + esc(curDesk.nickname) + "</strong></div>" +
          '<div style="display:flex;gap:6px;">' +
          '<button type="button" class="dock-btn" data-action="checkin" data-id="' + curDesk.id + '">到校</button>' +
          '<button type="button" class="dock-btn dock-btn-primary" data-action="open-report-modal" data-id="' + curDesk.id + '">' +
          iconHtml("mic") + "<span>语音出日报</span></button>" +
          "</div></div>";
      }
    } else {
      // 方案 C：顶部单行工序胶囊轨 + 一次只聚焦一位学员的防误触大字焦点舞台
      topSlot =
        '<div class="mwg-tablist" role="tablist" aria-label="方案C老师四步工序导航">' +
        renderMwgTab("set-tutor-tab", "roster", state.tutorTab === "roster", "① 逐人签到与日报") +
        renderMwgTab("set-tutor-tab", "homework", state.tutorTab === "homework", "② 班级共享作业") +
        renderMwgTab("set-tutor-tab", "mistakes", state.tutorTab === "mistakes", "③ 印A4巩固卷") +
        "</div>";

      if (state.tutorTab === "homework") {
        bodyHtml = renderTutorHomeworkScreen();
      } else if (state.tutorTab === "mistakes") {
        bodyHtml = renderTutorMistakesScreen();
      } else {
        var idx = state.focusStudentIndex % students.length;
        var focusStu = students[idx];
        var fHw = getStudentHomeworkSummary(focusStu);
        bodyHtml =
          renderTutorGroupHeader() +
          '<div class="focus-stage-card">' +
          '<div class="toolbar-row">' +
          '<span class="tag tag-green num">第 ' + (idx + 1) + " / " + students.length + " 位在托学员</span>" +
          '<span class="tag tag-amber num">积分 ' + focusStu.points + "</span></div>" +
          '<h3 class="card-title">' + esc(focusStu.name) + "（小名：" + esc(focusStu.nickname) + "）</h3>" +
          '<p style="margin:0;color:var(--ink-secondary);">' + esc(findClass(focusStu.schoolClassId).name) + " · 今日已完成 " + fHw.done + "/" + fHw.total + " 项作业（共 " + fHw.minutes + " 分钟）</p>" +
          (focusStu.nextDayNote && !focusStu.nextDayNoteAck
            ? '<div class="pin-note"><div><strong>置顶叮嘱：</strong>' + esc(focusStu.nextDayNote) + "</div></div>"
            : "") +
          (focusStu.attendance === "leave"
            ? '<div class="alert-note">今日已请假：' + esc(focusStu.leaveReason) + "</div>"
            : '<button type="button" class="btn btn-primary focus-giant-btn btn-block" data-action="checkin" data-id="' + focusStu.id + '">' +
              iconHtml("check") + "<span>" + (focusStu.attendance === "arrived" ? "已安全到校 (" + focusStu.arriveTime + ") · 点此签退" : "一键确认：已安全接到校") + "</span></button>" +
              '<button type="button" class="btn btn-amber focus-giant-btn btn-block" data-action="open-report-modal" data-id="' + focusStu.id + '">' +
              iconHtml("mic") + "<span>按住录 10 秒语音 · 生成今日 AI 日报</span></button>") +
          "</div>";

        bottomSlot =
          '<div class="focus-stepper-bar">' +
          '<button type="button" class="btn btn-secondary" data-action="focus-prev">' + iconHtml("chevronLeft") + "<span>上一位学员</span></button>" +
          '<button type="button" class="btn btn-primary" data-action="focus-next"><span>下一位学员</span>' + iconHtml("chevronRight") + "</button>" +
          "</div>";
      }
    }

    return { title: "伴读学 · 辅导老师端", topSlot: topSlot, body: bodyHtml, bottomSlot: bottomSlot };
  }

  // =========================================================================
  // 4. 渲染【家长端】（涵盖 Ticket 04, 05请假, 08只读, 09互动, 11错题, 13积分, 14成长报告, 17海报）
  // =========================================================================

  function renderParentChildSwitcher(stu) {
    var isExpired = stu.lifecycle === "expired";
    return (
      '<div class="card" style="padding:10px 12px;">' +
      '<div class="toolbar-row">' +
      '<div style="display:flex;gap:6px;">' +
      '<button type="button" class="btn btn-sm ' + (stu.id === "s1" ? "btn-primary" : "btn-secondary") + '" data-action="select-parent-stu" data-id="s1">乐乐 (三年级·在托)</button>' +
      '<button type="button" class="btn btn-sm ' + (stu.id === "s4" ? "btn-primary" : "btn-secondary") + '" data-action="select-parent-stu" data-id="s4">依依 (五年级·已到期)</button>' +
      "</div>" +
      '<button type="button" class="btn btn-sm btn-amber" data-action="open-poster-modal">' + iconHtml("share") + "<span>晒进步海报</span></button>" +
      "</div>" +
      (isExpired
        ? '<div class="pin-note" style="margin-top:8px;"><span><strong>温情留存只读模式（Ticket 08/31）：</strong>依依当前托管周期已于 ' + esc(stu.expiryDate) + " 结束。您仍可随时翻阅过往全部日报、错题本与成长报告，联系王店长续期即可恢复每日记录。</span></div>"
        : "") +
      "</div>"
    );
  }

  function renderParentDailySection(stu, largeMode) {
    var hw = getStudentHomeworkSummary(stu);
    var isExpired = stu.lifecycle === "expired";
    // 若老师尚未点击“确认发送”，严格守护不可见不变式
    if (stu.report.status !== "sent") {
      return (
        '<div class="card">' +
        '<h3 class="card-title">今日学情日报生成中</h3>' +
        '<p class="card-sub">孩子已于 ' + esc(stu.arriveTime || "16:40") + " 安全到校，辅导老师确认发送日报后将第一时间为您推送微信提醒。</p>" +
        "</div>"
      );
    }

    // 家长打开已发送日报时自动补齐首次已读回执
    if (!stu.report.readAt) {
      stu.report.readAt = "刚刚（家长已读）";
    }

    var fontStyle = largeMode ? "font-size:16px;line-height:1.65;" : "font-size:14px;";
    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">' + esc(stu.nickname) + " · 每日学情日报</h3>" +
      '<p class="card-sub">到校 ' + esc(stu.arriveTime || "16:38") + " · 作业用时 " + (hw.minutes || 35) + " 分钟 · " + esc(stu.report.readAt) + "</p>" +
      '</div><span class="tag tag-green">老师已核验</span></div>' +

      '<div style="background:var(--paper-bg);padding:10px 12px;border-radius:8px;margin-bottom:10px;' + fontStyle + '">' +
      "<strong>今日闪光点：</strong>" + esc(stu.report.aiHighlight) +
      "<br><br><strong>作业与错因辅导：</strong>" + esc(stu.report.aiDetail) +
      "<br><br><strong>家庭配合小建议：</strong>" + esc(stu.report.aiAdvice) +
      "</div>" +

      (!isExpired
        ? '<div class="btn-row" style="margin-bottom:10px;">' +
          '<button type="button" class="btn btn-sm ' + (stu.report.reaction === "老师辛苦了" ? "btn-primary" : "btn-secondary") + '" data-action="parent-react" data-val="老师辛苦了">' + iconHtml("heart") + "<span>老师辛苦了</span></button>" +
          '<button type="button" class="btn btn-sm ' + (stu.report.reaction === "已阅，回家配合巩固" ? "btn-primary" : "btn-secondary") + '" data-action="parent-react" data-val="已阅，回家配合巩固"><span>已阅，回家配合巩固</span></button>' +
          '<button type="button" class="btn btn-sm btn-secondary" data-action="parent-toggle-leave">' + (stu.attendance === "leave" ? "取消今日请假" : "明日/今日请假") + "</button>" +
          "</div>" +
          '<div style="border-top:1px solid var(--border-subtle);padding-top:10px;">' +
          '<label class="field-label" for="next-day-note-input">给辅导老师留一句【明日叮嘱】（次日自动置顶在老师点名卡顶部）</label>' +
          '<div style="display:flex;gap:6px;">' +
          '<input id="next-day-note-input" class="input-box" type="text" value="' + esc(stu.nextDayNote) + '" placeholder="如：明天下午5点提前接走看牙">' +
          '<button type="button" class="btn btn-primary btn-sm" data-action="save-next-day-note">提交叮嘱</button>' +
          "</div></div>"
        : "") +
      "</div>"
    );
  }

  function renderParentMistakesSection(stu) {
    var subjects = ["全部", "数学", "语文", "英语"];
    var chips = subjects.map(function (sub) {
      var cls = state.mistakeFilterSubject === sub ? "btn-primary" : "btn-secondary";
      return '<button type="button" class="btn btn-sm ' + cls + '" data-action="filter-parent-mistake" data-sub="' + sub + '">' + sub + "</button>";
    }).join("");

    var list = state.mistakes.filter(function (m) {
      return m.studentId === stu.id && (state.mistakeFilterSubject === "全部" || m.subject === state.mistakeFilterSubject);
    });

    var cards = list.length === 0
      ? '<div class="card"><p class="card-sub">该筛选条件下暂无错题记录。</p></div>'
      : list.map(function (m) {
          var badge =
            m.status === "mastered" ? '<span class="tag tag-green">巩固已通关</span>' :
            m.status === "corrected_on_site" ? '<span class="tag tag-amber">当场已订正</span>' :
            '<span class="tag tag-red">待专项巩固</span>';
          return (
            '<div class="card">' +
            '<div class="card-header"><strong>【' + esc(m.subject) + "】" + esc(m.date) + "</strong>" + badge + "</div>" +
            '<p style="margin:0 0 6px;font-size:13px;">' + esc(m.summary) + "</p>" +
            '<p style="margin:0;font-size:12px;color:var(--ink-secondary);">错因归类：' + esc(m.cause) + "</p></div>"
          );
        }).join("");

    return '<div class="card"><div class="btn-row">' + chips + "</div></div>" + cards;
  }

  function renderParentGrowthSection(stu) {
    var badgesHtml = state.badges.map(function (b) {
      var unlocked = stu.totalEarnedPoints >= b.threshold;
      return (
        '<div class="kpi-box" style="text-align:left;background:' + (unlocked ? "var(--forest-soft)" : "var(--surface-subtle)") + ';">' +
        '<div class="toolbar-row"><strong>' + esc(b.name) + "</strong>" +
        '<span class="tag ' + (unlocked ? "tag-green" : "tag-gray") + '">' + (unlocked ? "已点亮" : "差" + (b.threshold - stu.totalEarnedPoints) + "分") + "</span></div>" +
        '<span style="font-size:11px;color:var(--ink-secondary);">' + esc(b.desc) + "</span></div>"
      );
    }).join("");

    var ledgersHtml = state.pointLedgers.map(function (pl) {
      return (
        '<div style="padding:7px 0;border-bottom:1px solid var(--border-subtle);display:flex;justify-content:space-between;font-size:12px;">' +
        "<span>" + esc(pl.time + " · " + pl.title) + "</span>" +
        '<strong class="num" style="color:' + (pl.delta > 0 ? "var(--forest-primary)" : "var(--coral-mistake)") + ';">' + (pl.delta > 0 ? "+" + pl.delta : pl.delta) + "</strong></div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">月度成长报告 · 书写样本前后对比</h3>' +
      '<p class="card-sub">日均作业耗时由 52 分钟降至 35 分钟 · 本月攻克错题 14 道</p>' +
      '</div><span class="tag tag-green">Ticket 14</span></div>' +
      '<div class="handwriting-compare">' +
      '<div class="hw-box"><span style="font-size:11px;color:var(--ink-muted);">' + esc(stu.handwritingEarlyLabel) + '</span>' +
      '<div class="hw-grid-paper"><span class="hw-early">孤帆远影</span></div><span class="tag tag-gray">入托初期基准</span></div>' +
      '<div class="hw-box"><span style="font-size:11px;color:var(--forest-primary);font-weight:600;">' + esc(stu.handwritingLatestLabel) + '</span>' +
      '<div class="hw-grid-paper"><span class="hw-latest">孤帆远影</span></div><span class="tag tag-green">最新工整样本</span></div>' +
      "</div>" +
      '<div class="btn-row" style="margin-top:10px;">' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="swap-hw-sample" data-id="' + stu.id + '">切换其他日期书写样本</button>' +
      '<button type="button" class="btn btn-sm btn-primary" data-action="open-poster-modal">' + iconHtml("share") + "<span>生成字迹进步海报</span></button>" +
      "</div></div>" +

      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">习惯积分存折（可用 <span class="num">' + stu.points + "</span> 分）与荣誉勋章墙</h3>" +
      '<p class="card-sub">按时完成、字迹工整、主动订正均可攒积分在线下换文具礼盒</p>' +
      '</div><span class="tag tag-amber">Ticket 13</span></div>' +
      '<div class="kpi-grid" style="margin-bottom:10px;">' + badgesHtml + "</div>" +
      ledgersHtml +
      "</div>"
    );
  }

  function renderParentFamilyAndReferralSection() {
    var count = state.familyBindings.length;
    var membersHtml = state.familyBindings.map(function (m) {
      return (
        '<div style="padding:8px 0;border-bottom:1px solid var(--border-subtle);display:flex;justify-content:space-between;align-items:center;font-size:13px;">' +
        "<span><strong>" + esc(m.relation) + "</strong>（" + esc(m.phone) + "）</span>" +
        (m.isPrimary ? '<span class="tag tag-green">主家长</span>' : '<button type="button" class="btn btn-sm btn-secondary" data-action="remove-family" data-id="' + m.id + '">移除</button>') +
        "</div>"
      );
    }).join("");

    var referralsHtml = state.trialPasses.filter(function (tp) { return tp.referrerName === "乐乐妈妈"; }).map(function (tp) {
      var st = tp.status === "converted" ? '<span class="tag tag-green">已报名转化 · 奖励已发</span>' :
               tp.status === "redeemed" ? '<span class="tag tag-amber">已到店试托</span>' : '<span class="tag tag-gray">已领卡待到店</span>';
      return (
        '<div style="padding:8px 0;border-bottom:1px solid var(--border-subtle);font-size:13px;">' +
        '<div class="toolbar-row"><strong>好朋友：' + esc(tp.childNickname) + "（" + esc(tp.guestPhone) + "）</strong>" + st + "</div>" +
        (tp.rewardNote ? '<p style="margin:4px 0 0;font-size:12px;color:var(--forest-primary);">' + esc(tp.rewardNote) + "</p>" : "") +
        "</div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">家庭共享成员（当前 <span class="num">' + count + "/6</span> 人）</h3>" +
      '<p class="card-sub">一人绑定，全家同步查收安全接送通知与每日学情日报</p>' +
      '</div><span class="tag tag-green">Ticket 04</span></div>' +
      membersHtml +
      '<button type="button" class="btn btn-primary btn-sm btn-block" style="margin-top:10px;" data-action="invite-family-member">' +
      iconHtml("plus") + "<span>转发卡片：邀请家人共同关注（上限 6 人）</span></button></div>" +

      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">赠同班好朋友：3 天免费晚托试托体验卡</h3>' +
      '<p class="card-sub">好朋友到店正式报名后，自动为您顺延 7 天托管期并发双倍积分</p>' +
      '</div><span class="tag tag-amber">Ticket 16</span></div>' +
      referralsHtml +
      '<div class="btn-row" style="margin-top:10px;">' +
      '<button type="button" class="btn btn-amber btn-sm" data-action="open-poster-modal">' + iconHtml("share") + "<span>生成晒娃推荐码海报</span></button>" +
      '<button type="button" class="btn btn-secondary btn-sm" data-action="simulate-friend-open-invite">模拟好朋友点开邀请卡</button>' +
      "</div></div>"
    );
  }

  function renderParentViewport(variant) {
    var stu = findStudent(state.selectedParentStudentId);
    var topSlot = "";
    var bodyHtml = "";
    var bottomSlot = "";

    if (variant === "A") {
      var section =
        state.parentTab === "daily" ? renderParentDailySection(stu, false) :
        state.parentTab === "mistakes" ? renderParentMistakesSection(stu) :
        state.parentTab === "growth" ? renderParentGrowthSection(stu) :
        renderParentFamilyAndReferralSection();

      bodyHtml = renderParentChildSwitcher(stu) + section;
      bottomSlot =
        '<nav class="mp-tabbar" aria-label="家长端底部主导航">' +
        renderTabBarBtn("set-parent-tab", "daily", state.parentTab === "daily", "fileText", "今日学情") +
        renderTabBarBtn("set-parent-tab", "mistakes", state.parentTab === "mistakes", "bookOpen", "错题档案") +
        renderTabBarBtn("set-parent-tab", "growth", state.parentTab === "growth", "award", "成长积分") +
        renderTabBarBtn("set-parent-tab", "family", state.parentTab === "family", "users", "家人与邀请") +
        "</nav>";
    } else if (variant === "B") {
      // 方案 B 家长端：无底部 Tab，一屏连续时间轴手账流！
      bodyHtml =
        renderParentChildSwitcher(stu) +
        '<div class="timeline-stream">' +
        '<div class="timeline-node">' + renderParentDailySection(stu, false) + "</div>" +
        '<div class="timeline-node">' + renderParentGrowthSection(stu) + "</div>" +
        '<div class="timeline-node">' + renderParentFamilyAndReferralSection() + "</div>" +
        "</div>";
    } else {
      // 方案 C 家长端：顶部单行大字标签轨 + 适老化大字号无障碍卡片（方便爷爷奶奶阅读）
      topSlot =
        '<div class="mwg-tablist" role="tablist" aria-label="家长端适老大字导览">' +
        renderMwgTab("set-parent-tab", "daily", state.parentTab === "daily", "今日平安与日报") +
        renderMwgTab("set-parent-tab", "growth", state.parentTab === "growth", "字迹进步与积分") +
        renderMwgTab("set-parent-tab", "mistakes", state.parentTab === "mistakes", "个人错题本") +
        renderMwgTab("set-parent-tab", "family", state.parentTab === "family", "全家共享与邀请") +
        "</div>";

      var cSec =
        state.parentTab === "daily" ? renderParentDailySection(stu, true) :
        state.parentTab === "mistakes" ? renderParentMistakesSection(stu) :
        state.parentTab === "growth" ? renderParentGrowthSection(stu) :
        renderParentFamilyAndReferralSection();

      bodyHtml = renderParentChildSwitcher(stu) + '<div class="focus-stage-card" style="padding:12px;">' + cSec + "</div>";
    }

    return { title: "伴读学 · 家长端", topSlot: topSlot, body: bodyHtml, bottomSlot: bottomSlot };
  }

  // =========================================================================
  // 5. 渲染【店长端】（涵盖 Ticket 02, 03, 10, 16）
  // =========================================================================

  function renderManagerDashboard() {
    var inCare = state.students.filter(function (s) { return s.lifecycle === "in_care"; });
    var arrived = inCare.filter(function (s) { return s.attendance === "arrived" || s.attendance === "departed"; });
    var leave = inCare.filter(function (s) { return s.attendance === "leave"; });
    var sentReports = arrived.filter(function (s) { return s.report.status === "sent"; });
    var unsentStudents = arrived.filter(function (s) { return s.report.status !== "sent"; });
    var unreadStudents = sentReports.filter(function (s) { return !s.report.readAt; });

    var unsentHtml = unsentStudents.length === 0
      ? '<p class="card-sub">太棒了！今日所有已到校学员日报均已发送完毕，零漏发。</p>'
      : unsentStudents.map(function (s) {
          return (
            '<div style="padding:8px 0;border-bottom:1px solid var(--border-subtle);display:flex;justify-content:space-between;align-items:center;">' +
            "<div><strong>" + esc(s.name) + "</strong>（" + esc(findGroup(s.careGroupId).name) + "）<br>" +
            '<span style="font-size:12px;color:var(--amber-ink);">当前状态：AI 草稿已出，待老师点击发送</span></div>' +
            '<button type="button" class="btn btn-sm btn-primary" data-action="open-report-modal" data-id="' + s.id + '">店长代审发送</button></div>'
          );
        }).join("");

    return (
      '<div class="kpi-grid-4">' +
      '<div class="kpi-box"><span class="kpi-val num">' + inCare.length + '</span><span class="kpi-lbl">在托应到</span></div>' +
      '<div class="kpi-box"><span class="kpi-val num" style="color:var(--forest-primary);">' + arrived.length + '</span><span class="kpi-lbl">今日实到</span></div>' +
      '<div class="kpi-box"><span class="kpi-val num">' + leave.length + '</span><span class="kpi-lbl">在线请假</span></div>' +
      '<div class="kpi-box"><span class="kpi-val num" style="color:var(--amber-warm);">' + sentReports.length + "/" + arrived.length + '</span><span class="kpi-lbl">日报已发</span></div>' +
      "</div>" +

      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">防漏发督办：已签到但未发日报（<span class="num">' + unsentStudents.length + "</span> 人）</h3>" +
      '<p class="card-sub">每晚 20:00 前清零，店长可直接点进草稿代为核验发送</p>' +
      '</div><span class="tag tag-red">Ticket 10</span></div>' +
      unsentHtml + "</div>" +

      '<div class="card">' +
      '<h3 class="card-title">家长未读回执跟进（<span class="num">' + unreadStudents.length + "</span> 人）</h3>" +
      '<p class="card-sub">' + (unreadStudents.length === 0 ? "所有已发送日报家长均已点开阅读。" : unreadStudents.map(function (s) { return s.name; }).join("、") + " 家长尚未点开日报。") + "</p></div>"
    );
  }

  function renderManagerOrg() {
    var campusHtml = state.campuses.map(function (c) {
      return '<div style="padding:6px 0;border-bottom:1px solid var(--border-subtle);font-size:13px;"><strong>' + esc(c.name) + "</strong> · " + esc(c.address) + "</div>";
    }).join("");

    var tutorHtml = state.tutors.map(function (t) {
      return (
        '<div style="padding:8px 0;border-bottom:1px solid var(--border-subtle);display:flex;justify-content:space-between;align-items:center;font-size:13px;">' +
        "<div><strong>" + esc(t.name) + "</strong>（" + esc(t.phone) + "）<br><span style='font-size:11px;color:var(--ink-secondary);'>" + esc(t.groupName + " · " + t.rolesText) + "</span></div>" +
        '<button type="button" class="btn btn-sm ' + (t.active ? "btn-secondary" : "btn-amber") + '" data-action="toggle-tutor" data-id="' + t.id + '">' + (t.active ? "已启用" : "已停用") + "</button></div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><h3 class="card-title">自家校区与日校班级字典</h3><span class="tag tag-green">Ticket 02</span></div>' +
      campusHtml +
      '<p style="font-size:12px;color:var(--ink-secondary);margin:8px 0;">已建日校班级：' + state.schoolClasses.map(function (c) { return c.name; }).join("、") + "</p>" +
      '<div class="btn-row">' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="add-campus">+ 新增分校区</button>' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="add-school-class">+ 新增日校班级</button>' +
      "</div></div>" +

      '<div class="card">' +
      '<h3 class="card-title">辅导老师手机号白名单与晚托组</h3>' +
      tutorHtml + "</div>"
    );
  }

  function renderManagerStudents() {
    var rows = state.students.map(function (s) {
      var stBadge =
        s.lifecycle === "in_care"
          ? (s.daysLeft <= 5 ? '<span class="tag tag-red num">在托·剩' + s.daysLeft + "天预警</span>" : '<span class="tag tag-green">在托</span>')
          : '<span class="tag tag-gray">已到期(家长只读)</span>';

      return (
        '<div class="card">' +
        '<div class="card-header"><div>' +
        '<h3 class="card-title">' + esc(s.name) + "（" + esc(s.nickname) + " · " + s.grade + "年级）</h3>" +
        '<p class="card-sub">托管到期日：<span class="num">' + esc(s.expiryDate) + "</span> · " + esc(findClass(s.schoolClassId).name) + "</p>" +
        "</div>" + stBadge + "</div>" +
        '<div class="btn-row">' +
        '<button type="button" class="btn btn-sm btn-primary" data-action="renew-student" data-id="' + s.id + '">一键续期+30天(恢复在托)</button>' +
        (s.lifecycle === "in_care" ? '<button type="button" class="btn btn-sm btn-secondary" data-action="expire-student" data-id="' + s.id + '">模拟到期</button>' : "") +
        "</div></div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="toolbar-row"><h3 class="card-title">全校学员档案与到期续费管理</h3>' +
      '<button type="button" class="btn btn-sm btn-primary" data-action="add-demo-student">+ 新建学员</button></div></div>' +
      rows
    );
  }

  function renderManagerLeads() {
    var passesHtml = state.trialPasses.map(function (tp) {
      var badge =
        tp.status === "issued" ? '<span class="tag tag-amber">已领卡待到店</span>' :
        tp.status === "redeemed" ? '<span class="tag tag-green">已到店核销</span>' :
        '<span class="tag tag-green">已报名转化</span>';

      return (
        '<div style="padding:10px 0;border-bottom:1px solid var(--border-subtle);">' +
        '<div class="toolbar-row"><strong>' + esc(tp.childNickname) + "（" + esc(tp.gradeText) + "）· 核销码 " + esc(tp.code) + "</strong>" + badge + "</div>" +
        '<p style="margin:4px 0;font-size:12px;color:var(--ink-secondary);">潜客手机：' + esc(tp.guestPhone) + " · 预约到店：" + esc(tp.visitDate) + " · <strong>推荐人：" + esc(tp.referrerName) + "</strong></p>" +
        (tp.rewardNote ? '<p style="margin:4px 0;font-size:12px;color:var(--forest-primary);">奖励台账：' + esc(tp.rewardNote) + "</p>" : "") +
        '<div class="btn-row" style="margin-top:6px;">' +
        (tp.status === "issued" ? '<button type="button" class="btn btn-sm btn-primary" data-action="redeem-pass" data-id="' + tp.id + '">确认到店核销</button>' : "") +
        (tp.status === "redeemed" ? '<button type="button" class="btn btn-sm btn-amber" data-action="convert-pass" data-id="' + tp.id + '">确认报名转化(+顺延老家长7天)</button>' : "") +
        "</div></div>"
      );
    }).join("");

    var leadsHtml = state.guestLeads.map(function (gl) {
      return (
        '<div style="padding:6px 0;border-bottom:1px solid var(--border-subtle);font-size:12px;">' +
        "<strong>" + esc(gl.phone) + "</strong>（" + esc(gl.time) + "）· " + esc(gl.topic) + " · 推荐人：" + esc(gl.referrer) + "</div>"
      );
    }).join("");

    return (
      '<div class="card">' +
      '<div class="card-header"><h3 class="card-title">试托体验卡核销与老带新转化台账</h3><span class="tag tag-green">Ticket 16</span></div>' +
      passesHtml + "</div>" +
      '<div class="card">' +
      '<div class="card-header"><h3 class="card-title">免费 AI 访客诊断潜客手机号线索</h3><span class="tag tag-amber">Ticket 15</span></div>' +
      leadsHtml + "</div>"
    );
  }

  function renderManagerViewport(variant) {
    var topSlot = "";
    var bottomSlot = "";
    var content =
      state.managerTab === "dashboard" ? renderManagerDashboard() :
      state.managerTab === "org" ? renderManagerOrg() :
      state.managerTab === "students" ? renderManagerStudents() :
      renderManagerLeads();

    if (variant === "A") {
      bottomSlot =
        '<nav class="mp-tabbar" aria-label="店长端底部主导航">' +
        renderTabBarBtn("set-manager-tab", "dashboard", state.managerTab === "dashboard", "shield", "督办看板") +
        renderTabBarBtn("set-manager-tab", "students", state.managerTab === "students", "users", "学员续期") +
        renderTabBarBtn("set-manager-tab", "leads", state.managerTab === "leads", "sparkles", "试托线索") +
        renderTabBarBtn("set-manager-tab", "org", state.managerTab === "org", "building", "校区组织") +
        "</nav>";
    } else {
      topSlot =
        '<div class="mwg-tablist" role="tablist" aria-label="店长管理模块导航">' +
        renderMwgTab("set-manager-tab", "dashboard", state.managerTab === "dashboard", "今日督办看板") +
        renderMwgTab("set-manager-tab", "students", state.managerTab === "students", "学员与5天预警") +
        renderMwgTab("set-manager-tab", "leads", state.managerTab === "leads", "试托核销与线索") +
        renderMwgTab("set-manager-tab", "org", state.managerTab === "org", "校区与老师授权") +
        "</div>";
    }

    return { title: "伴读学 · 店长管理台", topSlot: topSlot, body: content, bottomSlot: bottomSlot };
  }

  // =========================================================================
  // 6. 渲染【未报名潜客访客端】（涵盖 Ticket 15 & 16）
  // =========================================================================

  function renderGuestViewport() {
    var gs = state.guestSession;
    var leftQuota = Math.max(0, gs.maxQuota - gs.usedQuota);

    var body =
      '<div class="card" style="background:var(--forest-soft);border-color:var(--forest-primary);">' +
      '<span class="tag tag-green">同班家长推荐 · ' + esc(gs.referrerParentName) + " 邀您体验</span>" +
      '<h3 class="card-title" style="margin-top:6px;">免费拍 1 张孩子近期错题，AI 秒出薄弱点诊断</h3>' +
      '<p class="card-sub">实验小学南门总校 · 1–6年级晚间作业习惯培养与一对一查漏补缺</p></div>' +

      '<div class="card">' +
      '<div class="card-header"><div>' +
      '<h3 class="card-title">免费 AI 错题访客诊断（剩余 <span class="num">' + leftQuota + "/" + gs.maxQuota + "</span> 次）</h3>" +
      '<p class="card-sub">需授权微信手机号防刷额度；每次诊断自动为您保留到店打印巩固卷资格</p>' +
      '</div><span class="tag tag-amber">Ticket 15</span></div>' +

      '<div class="toolbar-row" style="margin-bottom:10px;">' +
      '<span style="font-size:13px;">当前微信手机号：<strong>' + (gs.phoneAuthorized ? esc(gs.phone) : "未授权") + "</strong></span>" +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="toggle-guest-auth">' + (gs.phoneAuthorized ? "切换未授权状态" : "一键授权手机号") + "</button></div>" +

      (leftQuota > 0
        ? '<button type="button" class="btn btn-primary btn-block" data-action="run-guest-diagnosis">' +
          iconHtml("camera") + "<span>拍照上传孩子错题 · 立即免费 AI 诊断</span></button>"
        : '<div class="alert-note"><strong>2 次免费 AI 诊断体验额度已用完！</strong><br>立即在下方免费领取《3 天线下晚托试托体验卡》，到店可由辅导老师为您免费打印专属 A4 变式巩固卷。</div>') +

      (gs.lastResult
        ? '<div style="margin-top:10px;padding:10px;background:var(--paper-bg);border-radius:8px;font-size:13px;">' +
          "<strong>最新诊断：" + esc(gs.lastResult.subject) + "</strong><br>" +
          "错因定位：" + esc(gs.lastResult.finding) + "<br>" +
          "<span style='color:var(--forest-primary);'>" + esc(gs.lastResult.advice) + "</span></div>"
        : "") +
      "</div>" +

      '<div class="card">' +
      '<div class="card-header"><h3 class="card-title">在线领取《3 天免费晚托试托体验卡》</h3><span class="tag tag-green">Ticket 16</span></div>' +
      (gs.claimedPassCode
        ? '<div class="pin-note"><div><strong>领取成功！电子核销码：' + esc(gs.claimedPassCode) + "</strong><br>店长端已收到您的预约（推荐人：" + esc(gs.referrerParentName) + "），到店出示此码即可核销体验。</div></div>"
        : '<div style="display:flex;flex-direction:column;gap:8px;">' +
          '<input id="guest-child-nick" class="input-box" type="text" value="糖糖" aria-label="孩子小名" placeholder="孩子小名/昵称">' +
          '<input id="guest-child-grade" class="input-box" type="text" value="实验小学三年级" aria-label="就读小学与年级" placeholder="就读小学与年级">' +
          '<button type="button" class="btn btn-amber btn-block" data-action="claim-trial-pass">立即免费领卡预约到店试托</button></div>') +
      "</div>";

    return { title: "伴读学 · 访客免费体验", topSlot: "", body: body, bottomSlot: "" };
  }

  function renderTabBarBtn(action, val, isCurrent, iconName, label) {
    return (
      '<button type="button" class="mp-tabbar-btn" data-action="' + action + '" data-tab="' + val + '"' +
      (isCurrent ? ' aria-current="page"' : "") + ">" +
      iconHtml(iconName) + "<span>" + esc(label) + "</span></button>"
    );
  }

  function renderMwgTab(action, val, isSelected, label) {
    return (
      '<button type="button" role="tab" class="mwg-tab" data-action="' + action + '" data-tab="' + val + '" aria-selected="' + (isSelected ? "true" : "false") + '">' +
      esc(label) + "</button>"
    );
  }

  // =========================================================================
  // 7. 三大核心模态弹窗：30秒AI日报审核台(08)、A4巩固练习卷PDF(12)、Canvas隐私晒娃海报(17)
  // =========================================================================

  function openModalWithHtml(innerHtml) {
    var dlg = document.getElementById("mp-modal");
    document.getElementById("mp-modal-content").innerHTML = innerHtml;
    if (!dlg.open) dlg.showModal();
  }

  function closeModal() {
    var dlg = document.getElementById("mp-modal");
    if (dlg && dlg.open) dlg.close();
  }

  // 弹窗 1：30 秒采集 + 分学段 AI 日报 + 15 秒超时降级 + 习惯积分勾选（Ticket 08 & 13）
  function openReportEditorModal(studentId) {
    state.activeReportStudentId = studentId;
    var s = findStudent(studentId);
    var isLowGrade = s.grade <= 2;

    if (!s.report.aiHighlight) {
      s.report.aiHighlight = isLowGrade
        ? "【1–2年级习惯专版】今日坐姿端正，握笔规范，口算与绘本阅读专注度极佳！"
        : "【3–6年级提分专版】今日校内作业高效完成，重点错题已当场剖析错因并独立订正过关。";
      s.report.aiDetail = "各科作业均按计划推进，书写卷面整洁度明显提升。";
      s.report.aiAdvice = "回家后请给予口头肯定，早点休息养足精神。";
      s.report.status = "ready_for_review";
    }

    var pointChecks = state.habitRules.map(function (r) {
      var checked = s.report.selectedPointIds.indexOf(r.id) >= 0 ? " checked" : "";
      return (
        '<label style="display:inline-flex;align-items:center;gap:4px;padding:6px 10px;border:1px solid var(--border-strong);border-radius:999px;font-size:12px;cursor:pointer;">' +
        '<input type="checkbox" data-action="toggle-rep-point" data-pid="' + r.id + '"' + checked + ">" +
        "<span>" + esc(r.label) + " +" + r.points + "</span></label>"
      );
    }).join("");

    openModalWithHtml(
      '<div class="dialog-head">' +
      '<h1 id="mp-modal-title">' + esc(s.name) + "（" + s.grade + "年级）· 30秒AI学情日报台</h1>" +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="close-modal">关闭</button></div>' +

      '<div class="toolbar-row">' +
      '<span class="tag tag-green">' + (isLowGrade ? "已匹配 1–2年级习惯/书写模板" : "已匹配 3–6年级错因/效率模板") + "</span>" +
      '<span class="tag ' + (s.report.status === "ai_fallback" ? "tag-red" : "tag-amber") + '">' +
      (s.report.status === "sent" ? "已发送家长" : s.report.status === "ai_fallback" ? "AI超时·已切手动降级" : "未经人工确认家长不可见") + "</span></div>" +

      '<div class="btn-row">' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="sim-voice-ai">' + iconHtml("mic") + "<span>模拟10秒语音转AI草稿</span></button>" +
      '<button type="button" class="btn btn-sm btn-danger" data-action="sim-ai-timeout">' + iconHtml("alert") + "<span>模拟AI超15秒降级模板</span></button></div>" +

      '<div class="btn-row">' +
      '<label style="font-size:13px;display:flex;align-items:center;gap:6px;"><input type="checkbox" id="chk-hw-sample"' + (s.report.isHandwritingSample ? " checked" : "") + "> 照片设为【书写样本】</label>" +
      '<label style="font-size:13px;display:flex;align-items:center;gap:6px;"><input type="checkbox" id="chk-has-mistake"' + (s.report.hasMistakePhoto ? " checked" : "") + "> 照片【含错题】自动入库</label></div>' +

      '<div><label class="field-label" for="rep-highlight">今日亮点与效率点评（老师可微调）</label>' +
      '<textarea id="rep-highlight" class="input-box" rows="2">' + esc(s.report.aiHighlight) + "</textarea></div>" +
      '<div><label class="field-label" for="rep-detail">分科辅导与错题订正情况</label>' +
      '<textarea id="rep-detail" class="input-box" rows="2">' + esc(s.report.aiDetail) + "</textarea></div>" +
      '<div><label class="field-label" for="rep-advice">高情商家庭配合小建议</label>' +
      '<textarea id="rep-advice" class="input-box" rows="2">' + esc(s.report.aiAdvice) + "</textarea></div>" +

      '<div><span class="field-label">顺手点亮今日习惯积分（随日报发送原子入账）</span>' +
      '<div class="btn-row">' + pointChecks + "</div></div>" +

      '<button type="button" class="btn btn-primary btn-block" data-action="confirm-send-report">' +
      iconHtml("check") + "<span>辅导老师人工确认无误 · 正式发送给全体绑定家长</span></button>"
    );
  }

  // 弹窗 2：A4 PDF《巩固练习卷》排版预览与一键批量通关（Ticket 12）
  function openPdfPracticeModal() {
    var chosen = state.mistakes.filter(function (m) { return m.studentId === "s1" && m.selectedForPdf; });
    openModalWithHtml(
      '<div class="dialog-head">' +
      '<h1 id="mp-modal-title">A4 PDF《专属巩固练习卷》预览</h1>' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="close-modal">关闭</button></div>' +

      '<div class="a4-paper">' +
      '<div class="a4-header"><span>伴读学 · 一对一靶向巩固练习卷 (A4)</span><span class="num">学员：陈乐乐(三年级)</span></div>' +
      '<p style="margin:0 0 8px;font-size:12px;color:var(--ink-secondary);">针对近期 ' + (chosen.length || 2) + " 个薄弱知识点由 AI 举一反三生成：</p>" +
      "<ol style='margin:0;padding-left:18px;'>" +
      "<li>【连续进位竖式变式】列竖式计算并标出进位小数字：<strong>47 × 35 = ____</strong> ； <strong>58 × 46 = ____</strong></li>" +
      "<li>【进位易错辨析】王老师买 28 套绘本，每套 34 元，付 1000 元够吗？请列竖式算出准确金额。</li>" +
      "<li>【靠墙围篱笆变式】张爷爷用篱笆靠一面院墙围一个长 15 米、宽 9 米的长方形花圃，<strong>至少</strong>要用多少米篱笆？</li>" +
      "<li>【周长逆向变式】靠墙围一个正方形鸡舍共用去 24 米篱笆（一面靠墙），这个正方形鸡舍的边长是多少米？</li>" +
      "</ol>" +
      '<div class="a4-answer-key">' +
      "<strong>【独立尾页 · 辅导老师批改参考答案】</strong><br>" +
      "1. 1645；2668 &nbsp;|&nbsp; 2. 28×34=952(元)，够，找回48元 &nbsp;|&nbsp; 3. 长边靠墙：15 + 9×2 = 33(米) &nbsp;|&nbsp; 4. 24 ÷ 3 = 8(米)" +
      "</div></div>" +

      '<div class="btn-row">' +
      '<button type="button" class="btn btn-secondary" style="flex:1;" data-action="wx-print-pdf">' + iconHtml("printer") + "<span>微信打开连打印机</span></button>" +
      '<button type="button" class="btn btn-primary" style="flex:1;" data-action="batch-master-pdf">' + iconHtml("check") + "<span>纸质全对·批量标为已通关</span></button>" +
      "</div>"
    );
  }

  // 弹窗 3：线下积分兑奖核销弹窗（Ticket 13）
  function openRedeemPointsModal(studentId) {
    var s = findStudent(studentId);
    openModalWithHtml(
      '<div class="dialog-head">' +
      '<h1 id="mp-modal-title">' + esc(s.nickname) + " · 线下奖品积分核销</h1>" +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="close-modal">关闭</button></div>' +
      '<p style="margin:0;font-size:14px;">当前可用习惯积分余额：<strong class="num" style="color:var(--forest-primary);font-size:18px;">' + s.points + " 分</strong>（核销不影响已点亮荣誉勋章）</p>" +
      '<div><label class="field-label" for="redeem-item-name">兑换实物奖品名称</label>' +
      '<input id="redeem-item-name" class="input-box" type="text" value="得力桌面吸尘器 / 文具盲盒"></div>' +
      '<div><label class="field-label" for="redeem-cost">扣减习惯积分分值</label>' +
      '<input id="redeem-cost" class="input-box num" type="number" value="50"></div>' +
      '<button type="button" class="btn btn-primary btn-block" data-action="confirm-redeem" data-id="' + s.id + '">确认核销并扣减积分</button>'
    );
  }

  // 弹窗 4：真实 HTML5 Canvas 绘制隐私脱敏晒娃进步海报（Ticket 17，严格使用整数像素坐标）
  function openPosterCanvasModal() {
    var stu = findStudent(state.selectedParentStudentId);
    openModalWithHtml(
      '<div class="dialog-head">' +
      '<h1 id="mp-modal-title">隐私脱敏晒娃进步海报 (Canvas)</h1>' +
      '<button type="button" class="btn btn-sm btn-secondary" data-action="close-modal">关闭</button></div>' +
      '<span class="tag tag-green">隐私保护已开启：自动隐去真实大名“' + esc(stu.name) + '”与日校班级全称</span>' +
      '<div class="poster-canvas-wrap"><canvas id="share-poster-canvas" width="560" height="840"></canvas></div>' +
      '<div class="btn-row">' +
      '<button type="button" class="btn btn-secondary" style="flex:1;" data-action="save-poster-toast">保存高清海报发朋友圈</button>' +
      '<button type="button" class="btn btn-amber" style="flex:1;" data-action="simulate-scan-poster">模拟新家长扫海报太阳码</button>' +
      "</div>"
    );
    drawPrivacyPosterCanvas(stu);
  }

  function drawPrivacyPosterCanvas(stu) {
    var canvas = document.getElementById("share-poster-canvas");
    if (!canvas) return;
    var ctx = canvas.getContext("2d");

    // 背景护眼纸色与顶部松石绿头图（全部整数坐标）
    ctx.fillStyle = "#F4F7F4";
    ctx.fillRect(0, 0, 560, 840);

    ctx.fillStyle = "#146C54";
    ctx.fillRect(0, 0, 560, 210);

    ctx.fillStyle = "#FEF3C7";
    ctx.font = "bold 24px sans-serif";
    ctx.fillText("伴读学 · 晚托习惯与书写成长见证", 36, 62);

    ctx.fillStyle = "#FFFFFF";
    ctx.font = "bold 40px sans-serif";
    ctx.fillText(stu.nickname + " 同学本周进步打卡", 36, 124);

    ctx.fillStyle = "#D8F3E9";
    ctx.font = "22px sans-serif";
    ctx.fillText(stu.grade + "年级 · 隐私脱敏保护中（不展示真名与学校）", 36, 170);

    // 核心进步数据白色主卡
    ctx.fillStyle = "#FFFFFF";
    ctx.fillRect(32, 236, 496, 200);
    ctx.strokeStyle = "#D5E0D9";
    ctx.lineWidth = 2;
    ctx.strokeRect(32, 236, 496, 200);

    ctx.fillStyle = "#16231D";
    ctx.font = "bold 26px sans-serif";
    ctx.fillText("高效专注 + 错题当场清零", 56, 284);

    ctx.fillStyle = "#146C54";
    ctx.font = "bold 36px sans-serif";
    ctx.fillText("35 分钟", 56, 346);
    ctx.fillText("14 道", 236, 346);
    ctx.fillText(stu.points + " 分", 392, 346);

    ctx.fillStyle = "#5F746A";
    ctx.font = "20px sans-serif";
    ctx.fillText("今日作业用时", 56, 384);
    ctx.fillText("本月攻克错题", 236, 384);
    ctx.fillText("累计习惯积分", 392, 384);

    // 局部书写样本前后对比卡
    ctx.fillStyle = "#FFFFFF";
    ctx.fillRect(32, 456, 496, 196);
    ctx.strokeRect(32, 456, 496, 196);

    ctx.fillStyle = "#16231D";
    ctx.font = "bold 24px sans-serif";
    ctx.fillText("局部书写样本前后对比（田字格实拍裁剪）", 56, 496);

    ctx.fillStyle = "#EFF4F0";
    ctx.fillRect(56, 516, 210, 110);
    ctx.fillStyle = "#E3F3ED";
    ctx.fillRect(294, 516, 210, 110);

    ctx.fillStyle = "#5F746A";
    ctx.font = "20px sans-serif";
    ctx.fillText("入托第 1 周：偏斜", 76, 552);
    ctx.font = "28px serif";
    ctx.fillText("孤 帆 远 影", 84, 600);

    ctx.fillStyle = "#146C54";
    ctx.font = "bold 20px sans-serif";
    ctx.fillText("第 30 天：工整入格", 312, 552);
    ctx.fillStyle = "#16231D";
    ctx.font = "bold 30px serif";
    ctx.fillText("孤 帆 远 影", 320, 600);

    // 底部老家长专属推荐太阳码区域
    ctx.fillStyle = "#FFFFFF";
    ctx.fillRect(32, 674, 496, 134);
    ctx.strokeRect(32, 674, 496, 134);

    ctx.fillStyle = "#16231D";
    ctx.font = "bold 23px sans-serif";
    ctx.fillText("长按扫码 · 免费测一测孩子错题薄弱点", 52, 722);
    ctx.fillStyle = "#B45309";
    ctx.font = "20px sans-serif";
    ctx.fillText("赠好朋友 3 天免费晚托体验卡（" + stu.nickname + "家长推荐）", 52, 764);

    // 绘制仿真小程序太阳码圆环与定位点（整数像素）
    ctx.strokeStyle = "#146C54";
    ctx.lineWidth = 4;
    ctx.beginPath();
    ctx.arc(466, 740, 44, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = "#146C54";
    ctx.fillRect(450, 724, 32, 32);
    ctx.fillStyle = "#FFFFFF";
    ctx.font = "bold 14px sans-serif";
    ctx.fillText("AI码", 451, 745);
  }

  // =========================================================================
  // 8. 顶层统一渲染入口
  // =========================================================================

  function renderAll() {
    var variant = getVariantFromUrl();
    renderSidebarAndBanner();

    // 更新底部悬浮切换器文案
    document.getElementById("variant-label").textContent = VARIANTS[variant].label;

    var roleTextMap = { auth: "未登录", tutor: "老师视角", parent: "家长视角", manager: "店长视角", guest: "访客体验" };
    document.getElementById("mp-current-role-label").textContent = roleTextMap[state.currentRole] || "切换视角";

    var view;
    if (state.currentRole === "auth") {
      view = { title: "伴读学 · 登录与权限", topSlot: "", body: renderAuthScreen(), bottomSlot: "" };
    } else if (state.currentRole === "tutor") {
      view = renderTutorViewport(variant);
    } else if (state.currentRole === "parent") {
      view = renderParentViewport(variant);
    } else if (state.currentRole === "manager") {
      view = renderManagerViewport(variant);
    } else {
      view = renderGuestViewport();
    }

    document.getElementById("mp-nav-title").textContent = view.title;
    document.getElementById("mp-top-slot").innerHTML = view.topSlot;
    document.getElementById("mp-body").innerHTML = view.body;
    document.getElementById("mp-bottom-slot").innerHTML = view.bottomSlot;

    // 滚动选中的单行 Tab 进入可视区（遵循 Modern Web Guidance 规范）
    var activeTab = document.querySelector('#mp-top-slot .mwg-tab[aria-selected="true"]');
    if (activeTab && activeTab.scrollIntoView) {
      activeTab.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
  }

  // =========================================================================
  // 9. 全局事件委托与 Modern Web Guidance 兼容增强
  // =========================================================================

  function jumpToTicket(ticketId) {
    var t = TICKETS.find(function (item) { return item.id === ticketId; });
    if (!t) return;
    state.activeTicketId = t.id;
    state.currentRole = t.role;
    if (t.role === "tutor") state.tutorTab = t.tab;
    if (t.role === "parent") state.parentTab = t.tab;
    if (t.role === "manager") state.managerTab = t.tab;
    if (t.role === "guest") state.guestTab = t.tab;

    document.getElementById("ticket-sidebar").classList.remove("is-open");
    renderAll();

    if (t.openModal === "reportEditor") {
      openReportEditorModal("s2");
    } else if (t.openModal === "pdfPreview") {
      openPdfPracticeModal();
    } else if (t.openModal === "posterCanvas") {
      openPosterCanvasModal();
    } else {
      closeModal();
    }
  }

  function bindEvents() {
    // 静态头部图标注入
    document.getElementById("brand-logo-icon").innerHTML = ICONS.bookOpen;
    document.getElementById("icon-prev").innerHTML = ICONS.chevronLeft;
    document.getElementById("icon-next").innerHTML = ICONS.chevronRight;

    document.getElementById("variant-prev").addEventListener("click", function () { cycleVariant(-1); });
    document.getElementById("variant-next").addEventListener("click", function () { cycleVariant(1); });

    document.getElementById("open-sidebar-btn").addEventListener("click", function () {
      document.getElementById("ticket-sidebar").classList.toggle("is-open");
    });

    // 顶栏角色胶囊一键循环切换视角
    document.getElementById("mp-role-switch-btn").addEventListener("click", function () {
      var order = ["tutor", "parent", "manager", "guest", "auth"];
      var next = order[(order.indexOf(state.currentRole) + 1) % order.length];
      state.currentRole = next;
      renderAll();
      showToast("已切换小程序角色视角");
    });

    // 左侧 5 角色快捷按钮
    document.querySelectorAll(".role-chip").forEach(function (chip) {
      chip.addEventListener("click", function () {
        state.currentRole = chip.getAttribute("data-role");
        document.getElementById("ticket-sidebar").classList.remove("is-open");
        renderAll();
      });
    });

    // 键盘左右方向键快速切换 UI 方案（输入控件聚焦时不拦截）
    document.addEventListener("keydown", function (e) {
      var tag = (e.target && e.target.tagName) ? e.target.tagName.toLowerCase() : "";
      if (tag === "input" || tag === "textarea" || tag === "select" || (e.target && e.target.isContentEditable)) {
        return;
      }
      if (e.key === "ArrowLeft") cycleVariant(-1);
      if (e.key === "ArrowRight") cycleVariant(1);
    });

    // Modern Web Guidance 必选降级：为不支持原生 closedby="any" 的浏览器补充点击遮罩轻关闭
    var dialogEl = document.getElementById("mp-modal");
    if (!("closedBy" in HTMLDialogElement.prototype)) {
      dialogEl.addEventListener("click", function (event) {
        if (event.target !== dialogEl) return;
        var rect = dialogEl.getBoundingClientRect();
        var inside =
          rect.top <= event.clientY &&
          event.clientY <= rect.top + rect.height &&
          rect.left <= event.clientX &&
          event.clientX <= rect.left + rect.width;
        if (!inside) dialogEl.close();
      });
    }

    // 下拉选择变更事件
    document.addEventListener("change", function (e) {
      var act = e.target.getAttribute("data-action");
      if (act === "change-care-group") {
        state.selectedCareGroupId = e.target.value;
        state.focusStudentIndex = 0;
        renderAll();
      } else if (act === "change-hw-class") {
        state.selectedHomeworkClassId = e.target.value;
        renderAll();
      } else if (act === "change-hw-student") {
        state.selectedHomeworkStudentId = e.target.value;
        renderAll();
      } else if (act === "toggle-pdf-select") {
        var m = state.mistakes.find(function (x) { return x.id === e.target.getAttribute("data-id"); });
        if (m) m.selectedForPdf = e.target.checked;
        renderAll();
      }
    });

    // 全局点击动作路由
    document.addEventListener("click", function (e) {
      var btn = e.target.closest("[data-action]");
      if (!btn) return;
      var act = btn.getAttribute("data-action");

      if (act === "jump-ticket") {
        jumpToTicket(btn.getAttribute("data-ticket"));
      } else if (act === "close-modal") {
        closeModal();
      } else if (act === "login-as") {
        state.currentRole = btn.getAttribute("data-role");
        renderAll();
        showToast("手机号鉴权通过，已进入对应角色工作台");
      } else if (act === "test-content-sec") {
        showToast("已触发 WechatGateway 内容安全拦截：检测到违规营销敏感词，拒绝入库！");
      } else if (act === "set-tutor-tab") {
        state.tutorTab = btn.getAttribute("data-tab");
        renderAll();
      } else if (act === "set-parent-tab") {
        state.parentTab = btn.getAttribute("data-tab");
        renderAll();
      } else if (act === "set-manager-tab") {
        state.managerTab = btn.getAttribute("data-tab");
        renderAll();
      } else if (act === "select-desk") {
        state.selectedDeskStudentId = btn.getAttribute("data-id");
        renderAll();
      } else if (act === "focus-prev") {
        var listPrev = getActiveGroupStudents();
        state.focusStudentIndex = (state.focusStudentIndex - 1 + listPrev.length) % listPrev.length;
        renderAll();
      } else if (act === "focus-next") {
        var listNext = getActiveGroupStudents();
        state.focusStudentIndex = (state.focusStudentIndex + 1) % listNext.length;
        renderAll();
      } else if (act === "checkin") {
        var sIn = findStudent(btn.getAttribute("data-id"));
        if (sIn.attendance === "leave") {
          showToast("该学员今日已请假，无需签到");
          return;
        }
        if (sIn.attendance === "arrived") {
          sIn.attendance = "departed";
          sIn.departTime = "20:05";
          showToast(sIn.nickname + " 已签退离校，已推送服务号模板消息通知全家家长");
        } else {
          sIn.attendance = "arrived";
          sIn.arriveTime = "16:45";
          sIn.operatedBy = state.currentTutorName;
          showToast(sIn.nickname + " 已安全到校（操作人：" + state.currentTutorName + "），微信通知已发全体家长");
        }
        renderAll();
      } else if (act === "checkout") {
        var sOut = findStudent(btn.getAttribute("data-id"));
        sOut.attendance = "departed";
        sOut.departTime = "20:08";
        renderAll();
        showToast(sOut.nickname + " 已安全离校，服务号消息已推送全体绑定家长");
      } else if (act === "batch-checkin") {
        getActiveGroupStudents().forEach(function (s) {
          if (s.attendance === "pending") {
            s.attendance = "arrived";
            s.arriveTime = "16:42";
          }
        });
        renderAll();
        showToast("本组未请假学员已一键批量签到，服务号安全通知已群发对应家庭");
      } else if (act === "ack-note") {
        findStudent(btn.getAttribute("data-id")).nextDayNoteAck = true;
        renderAll();
        showToast("已标记知悉家长明日叮嘱");
      } else if (act === "go-student-hw") {
        state.selectedHomeworkStudentId = btn.getAttribute("data-id");
        state.tutorTab = "homework";
        renderAll();
      } else if (act === "ai-ocr-homework") {
        var arr = state.schoolHomeworkByClass[state.selectedHomeworkClassId] || [];
        arr.push({
          id: "hw" + Date.now(),
          subject: "数学(AI识图)",
          title: "计算小超市第 18 页应用题 2 道 + 订正昨日试卷",
          defaultMinutes: 15,
          statusByStudent: {},
          minutesByStudent: {}
        });
        state.schoolHomeworkByClass[state.selectedHomeworkClassId] = arr;
        renderAll();
        showToast("Qwen2.5-VL 已从照片拆解新增作业项，同日校班级在托学员已自动同步！");
      } else if (act === "add-manual-homework") {
        var mArr = state.schoolHomeworkByClass[state.selectedHomeworkClassId] || [];
        mArr.push({
          id: "hwm" + Date.now(),
          subject: "语文",
          title: "课外阅读打卡 15 分钟并积累 2 个好词好句",
          defaultMinutes: 15,
          statusByStudent: {},
          minutesByStudent: {}
        });
        state.schoolHomeworkByClass[state.selectedHomeworkClassId] = mArr;
        renderAll();
        showToast("已添加日校班级共享作业项");
      } else if (act === "toggle-hw-done") {
        var stuId = btn.getAttribute("data-stu");
        var hwId = btn.getAttribute("data-hw");
        var stuObj = findStudent(stuId);
        var item = (state.schoolHomeworkByClass[stuObj.schoolClassId] || []).find(function (x) { return x.id === hwId; });
        if (item) {
          item.statusByStudent[stuId] = item.statusByStudent[stuId] === "done" ? "in_progress" : "done";
          if (!item.minutesByStudent[stuId]) item.minutesByStudent[stuId] = item.defaultMinutes;
        }
        renderAll();
      } else if (act === "set-hw-mins") {
        var stId = btn.getAttribute("data-stu");
        var hId = btn.getAttribute("data-hw");
        var mVal = Number(btn.getAttribute("data-mins"));
        var stO = findStudent(stId);
        var hItem = (state.schoolHomeworkByClass[stO.schoolClassId] || []).find(function (x) { return x.id === hId; });
        if (hItem) {
          hItem.minutesByStudent[stId] = mVal;
          hItem.statusByStudent[stId] = "done";
        }
        renderAll();
        showToast("已记录单科完成耗时 " + mVal + " 分钟");
      } else if (act === "exempt-hw") {
        var sE = btn.getAttribute("data-stu");
        var hE = btn.getAttribute("data-hw");
        var stE = findStudent(sE);
        var itE = (state.schoolHomeworkByClass[stE.schoolClassId] || []).find(function (x) { return x.id === hE; });
        if (itE) itE.statusByStudent[sE] = "exempt";
        renderAll();
        showToast("已将该项设为今日免做（不影响同班其他同学）");
      } else if (act === "toggle-hw-timer") {
        var tStu = btn.getAttribute("data-stu");
        var tHw = btn.getAttribute("data-hw");
        var key = tStu + ":" + tHw;
        if (state.activeTimerTaskKey === key) {
          clearInterval(timerIntervalId);
          var addedMin = Math.max(1, Math.round(state.timerSeconds / 60));
          var sTim = findStudent(tStu);
          var itTim = (state.schoolHomeworkByClass[sTim.schoolClassId] || []).find(function (x) { return x.id === tHw; });
          if (itTim) {
            itTim.minutesByStudent[tStu] = (itTim.minutesByStudent[tStu] || 0) + addedMin;
            itTim.statusByStudent[tStu] = "done";
          }
          state.activeTimerTaskKey = "";
          state.timerSeconds = 0;
          showToast("计时结束，已自动折算计入耗时");
        } else {
          if (timerIntervalId) clearInterval(timerIntervalId);
          state.activeTimerTaskKey = key;
          state.timerSeconds = 1;
          timerIntervalId = setInterval(function () {
            state.timerSeconds += 1;
            renderAll();
          }, 1000);
        }
        renderAll();
      } else if (act === "add-custom-task") {
        var scStu = findStudent(btn.getAttribute("data-stu"));
        scStu.customTasks.push({ id: "ct" + Date.now(), subject: "错题加餐", title: "AI 同类变式巩固题 3 道", status: "done", minutes: 12 });
        renderAll();
        showToast("已为 " + scStu.nickname + " 单独添加个性化辅导任务");
      } else if (act === "open-report-modal") {
        openReportEditorModal(btn.getAttribute("data-id"));
      } else if (act === "sim-voice-ai") {
        var rs = findStudent(state.activeReportStudentId);
        rs.report.status = "ready_for_review";
        rs.report.aiHighlight = rs.grade <= 2
          ? "【SenseVoice 语音转写 + 低年级润色】今日坐姿端正满 25 分钟，田字格落笔稳健，20以内口算全对！"
          : "【SenseVoice 语音转写 + 中高年级润色】今日作业专注无拖拉，较上周提速 15 分钟；应用题经线段图点拨后已独立订正全对！";
        openReportEditorModal(rs.id);
        showToast("AI 已完成 10 秒口语转写与分学段高情商润色");
      } else if (act === "sim-ai-timeout") {
        var fs = findStudent(state.activeReportStudentId);
        fs.report.status = "ai_fallback";
        fs.report.aiHighlight = "【标准评语降级模板】今日按时到校完成各项校内作业，整体专注度良好，书写态度认真。";
        fs.report.aiDetail = "校内布置作业均已逐项检查并完成当场订正。";
        fs.report.aiAdvice = "外部 AI 接口响应超 15 秒已自动切换本地模板，老师可直接微调发送，零卡顿。";
        openReportEditorModal(fs.id);
        showToast("已模拟 AI 超过 15 秒超时熔断，自动填入本学段标准评语模板！");
      } else if (act === "toggle-rep-point") {
        var ps = findStudent(state.activeReportStudentId);
        var pid = btn.getAttribute("data-pid");
        var pIdx = ps.report.selectedPointIds.indexOf(pid);
        if (pIdx >= 0) ps.report.selectedPointIds.splice(pIdx, 1);
        else ps.report.selectedPointIds.push(pid);
      } else if (act === "confirm-send-report") {
        var cs = findStudent(state.activeReportStudentId);
        cs.report.aiHighlight = document.getElementById("rep-highlight").value;
        cs.report.aiDetail = document.getElementById("rep-detail").value;
        cs.report.aiAdvice = document.getElementById("rep-advice").value;
        cs.report.isHandwritingSample = document.getElementById("chk-hw-sample").checked;
        cs.report.hasMistakePhoto = document.getElementById("chk-has-mistake").checked;
        cs.report.status = "sent";

        // 习惯积分随日报确认原子入账（防重复发放）
        if (!cs.report.pointsAwarded) {
          var earned = 0;
          state.habitRules.forEach(function (r) {
            if (cs.report.selectedPointIds.indexOf(r.id) >= 0) earned += r.points;
          });
          if (earned > 0) {
            cs.points += earned;
            cs.totalEarnedPoints += earned;
            state.pointLedgers.unshift({
              id: "pl" + Date.now(),
              studentId: cs.id,
              time: "刚刚",
              title: "每日学情日报确认入账",
              delta: earned
            });
          }
          cs.report.pointsAwarded = true;
        }
        closeModal();
        renderAll();
        showToast("已由老师人工确认发送！微信服务号模板消息已推送全体家长，习惯积分已原子入账");
      } else if (act === "simulate-multi-mistake") {
        state.mistakes.unshift({
          id: "m" + Date.now(),
          studentId: "s1",
          subject: "数学",
          date: "今日",
          summary: "25 × 44 简便运算拆成 25×4×40（应为 25×4×11 = 1100）。",
          tags: ["三年级数学", "乘法结合律", "拆数变形"],
          cause: "概念混淆：将 44 误拆成 4×40 而非 4×11",
          status: "pending_correction",
          selectedForPdf: true
        });
        renderAll();
        showToast("Qwen2.5-VL 已从作业照自动切分并入库新错题记录！");
      } else if (act === "advance-mistake") {
        var mk = state.mistakes.find(function (x) { return x.id === btn.getAttribute("data-id"); });
        if (mk) {
          mk.status = mk.status === "pending_correction" ? "corrected_on_site" :
                      mk.status === "corrected_on_site" ? "mastered" : "pending_correction";
        }
        renderAll();
      } else if (act === "open-pdf-modal") {
        openPdfPracticeModal();
      } else if (act === "wx-print-pdf") {
        showToast("已调用 wx.openDocument 打开 A4 PDF，可直接点右上角连校区打印机打印！");
      } else if (act === "batch-master-pdf") {
        state.mistakes.forEach(function (m) {
          if (m.studentId === "s1" && m.selectedForPdf) m.status = "mastered";
        });
        closeModal();
        renderAll();
        showToast("该巩固练习卷关联错题已全部批量更新为【巩固已通关】！");
      } else if (act === "open-redeem-modal") {
        openRedeemPointsModal(btn.getAttribute("data-id"));
      } else if (act === "confirm-redeem") {
        var rsStu = findStudent(btn.getAttribute("data-id"));
        var cost = Number(document.getElementById("redeem-cost").value || 0);
        var itemName = document.getElementById("redeem-item-name").value || "文具奖品";
        if (cost <= 0 || cost > rsStu.points) {
          showToast("核销失败：扣减分值不能超过当前可用积分余额（" + rsStu.points + " 分）！");
          return;
        }
        rsStu.points -= cost;
        state.pointLedgers.unshift({ id: "pl" + Date.now(), studentId: rsStu.id, time: "刚刚", title: "线下兑奖核销：" + itemName, delta: -cost });
        closeModal();
        renderAll();
        showToast("核销成功！已扣减 " + cost + " 积分");
      } else if (act === "select-parent-stu") {
        state.selectedParentStudentId = btn.getAttribute("data-id");
        renderAll();
      } else if (act === "parent-react") {
        var pStu = findStudent(state.selectedParentStudentId);
        pStu.report.reaction = btn.getAttribute("data-val");
        renderAll();
        showToast("已向辅导老师传达您的暖心反馈");
      } else if (act === "parent-toggle-leave") {
        var lvStu = findStudent(state.selectedParentStudentId);
        if (lvStu.attendance === "leave") {
          lvStu.attendance = "pending";
          lvStu.leaveReason = "";
          showToast("已取消今日请假");
        } else {
          lvStu.attendance = "leave";
          lvStu.leaveReason = "家长小程序在线提交：今晚家庭聚餐请假一天";
          showToast("已提交请假，老师端今日点名名单已实时同步标灰");
        }
        renderAll();
      } else if (act === "save-next-day-note") {
        var nStu = findStudent(state.selectedParentStudentId);
        var val = document.getElementById("next-day-note-input").value.trim();
        nStu.nextDayNote = val;
        nStu.nextDayNoteBy = "乐乐妈妈";
        nStu.nextDayNoteAck = false;
        renderAll();
        showToast("明日叮嘱已保存！切至【老师端】即可看到它高亮置顶在孩子卡片最上方");
      } else if (act === "filter-parent-mistake") {
        state.mistakeFilterSubject = btn.getAttribute("data-sub");
        renderAll();
      } else if (act === "swap-hw-sample") {
        var hwStu = findStudent(btn.getAttribute("data-id"));
        hwStu.handwritingEarlyLabel = hwStu.handwritingEarlyLabel.indexOf("首周") >= 0 ? "11月20日 期中听写样本" : "11月08日 入托首周样本";
        renderAll();
        showToast("已切换对比书写样本照片");
      } else if (act === "invite-family-member") {
        if (state.familyBindings.length >= 6) {
          showToast("绑定拦截：单个学员最多绑定 6 位家长（当前已满 6/6 人）！");
          return;
        }
        var labels = ["乐乐外婆", "乐乐外公", "乐乐小姨"];
        var nextRel = labels[state.familyBindings.length - 4] || ("协管家人" + state.familyBindings.length);
        state.familyBindings.push({ id: "fb" + Date.now(), relation: nextRel, phone: "137****90" + state.familyBindings.length, isPrimary: false });
        renderAll();
        showToast("模拟家人点击邀请卡片完成绑定（当前 " + state.familyBindings.length + "/6 人）");
      } else if (act === "remove-family") {
        var fId = btn.getAttribute("data-id");
        state.familyBindings = state.familyBindings.filter(function (f) { return f.id !== fId; });
        renderAll();
      } else if (act === "open-poster-modal") {
        openPosterCanvasModal();
      } else if (act === "save-poster-toast") {
        showToast("脱敏高清海报已合成完毕，可分享至微信朋友圈");
      } else if (act === "simulate-scan-poster" || act === "simulate-friend-open-invite") {
        closeModal();
        state.guestSession.referrerParentName = "乐乐妈妈（陈乐乐家长）";
        state.currentRole = "guest";
        state.activeTicketId = "15";
        renderAll();
        showToast("已模拟新家长扫码进入【访客体验页】，老带新推荐人已自动锁定为乐乐妈妈！");
      } else if (act === "toggle-tutor") {
        var tut = state.tutors.find(function (t) { return t.id === btn.getAttribute("data-id"); });
        if (tut) tut.active = !tut.active;
        renderAll();
        showToast("已更新辅导老师白名单权限状态");
      } else if (act === "add-campus") {
        state.campuses.push({ id: "c" + Date.now(), name: "实验二小东门三分校", address: "东门学府路 88 号", phone: "138-0013-8803", active: true });
        renderAll();
        showToast("已新增分校区档案");
      } else if (act === "add-school-class") {
        state.schoolClasses.push({ id: "sc" + Date.now(), campusId: "c1", name: "实验小学四年级1班", grade: 4 });
        renderAll();
        showToast("已新增日校班级字典项");
      } else if (act === "renew-student") {
        var renStu = findStudent(btn.getAttribute("data-id"));
        renStu.lifecycle = "in_care";
        renStu.daysLeft = 33;
        renStu.expiryDate = "2027-01-10";
        renderAll();
        showToast(renStu.name + " 已续期 30 天，状态已恢复为【在托】并回到老师每日签到表");
      } else if (act === "expire-student") {
        var expStu = findStudent(btn.getAttribute("data-id"));
        expStu.lifecycle = "expired";
        expStu.daysLeft = -1;
        renderAll();
        showToast(expStu.name + " 已转为【已到期】，移出每日点名表，家长端保留只读访问权");
      } else if (act === "add-demo-student") {
        state.students.unshift({
          id: "s" + Date.now(),
          campusId: "c1",
          careGroupId: "cg1",
          schoolClassId: "sc1",
          name: "赵安安",
          nickname: "安安",
          grade: 3,
          expiryDate: "2027-01-08",
          daysLeft: 30,
          lifecycle: "in_care",
          attendance: "pending",
          arriveTime: "",
          departTime: "",
          leaveReason: "",
          operatedBy: "",
          points: 10,
          totalEarnedPoints: 10,
          nextDayNote: "",
          nextDayNoteBy: "",
          nextDayNoteAck: true,
          handwritingEarlyLabel: "今日入托首张书写样本",
          handwritingLatestLabel: "今日书写样本",
          customTasks: [],
          report: { status: "collecting", selectedPointIds: ["hp1"], pointsAwarded: false }
        });
        renderAll();
        showToast("已新建在托学员【赵安安】，已自动关联实验小学三年级2班共享作业");
      } else if (act === "redeem-pass") {
        var tp1 = state.trialPasses.find(function (x) { return x.id === btn.getAttribute("data-id"); });
        if (tp1) tp1.status = "redeemed";
        renderAll();
        showToast("试托体验卡到店核销成功！");
      } else if (act === "convert-pass") {
        var tp2 = state.trialPasses.find(function (x) { return x.id === btn.getAttribute("data-id"); });
        if (tp2) {
          tp2.status = "converted";
          tp2.rewardNote = "已确认报名转化！推荐人在读学员（陈乐乐）托管到期日已自动顺延 +7 天";
          var refStu = findStudent(tp2.referrerStudentId || "s1");
          refStu.daysLeft += 7;
        }
        renderAll();
        showToast("已确认正式报名转化！老家长推荐顺延 +7 天托管期已自动记入台账");
      } else if (act === "toggle-guest-auth") {
        state.guestSession.phoneAuthorized = !state.guestSession.phoneAuthorized;
        renderAll();
      } else if (act === "run-guest-diagnosis") {
        if (!state.guestSession.phoneAuthorized) {
          showToast("请先点击上方【一键授权手机号】后再免费体验 AI 错题诊断");
          return;
        }
        if (state.guestSession.usedQuota >= state.guestSession.maxQuota) {
          renderAll();
          return;
        }
        state.guestSession.usedQuota += 1;
        state.guestLeads.unshift({
          id: "gl" + Date.now(),
          phone: state.guestSession.phone,
          time: "刚刚",
          topic: "三年级数学·竖式进位错题体验诊断 (已用" + state.guestSession.usedQuota + "/2次)",
          referrer: "乐乐妈妈"
        });
        renderAll();
        showToast("AI 诊断完成！潜客手机号线索已实时同步至【店长端 · 试托线索】");
      } else if (act === "claim-trial-pass") {
        var nick = (document.getElementById("guest-child-nick") || {}).value || "糖糖";
        var grd = (document.getElementById("guest-child-grade") || {}).value || "实验小学三年级";
        var code = "BDX-" + (Math.floor(Math.random() * 8000) + 1000);
        state.guestSession.claimedPassCode = code;
        state.trialPasses.unshift({
          id: "tp" + Date.now(),
          code: code,
          guestPhone: state.guestSession.phone,
          childNickname: nick,
          gradeText: grd,
          visitDate: "明日 16:30",
          referrerName: "乐乐妈妈",
          referrerStudentId: "s1",
          status: "issued",
          rewardNote: ""
        });
        renderAll();
        showToast("领取成功！切至【店长端 · 试托线索】即可体验到店核销与老带新转化");
      }
    });
  }

  // 启动原型（兼容 DOMContentLoaded 已触发或脚本延迟加载场景）
  function bootPrototype() {
    initVariantFromUrl();
    bindEvents();
    renderAll();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bootPrototype);
  } else {
    bootPrototype();
  }
})();
