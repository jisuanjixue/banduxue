# 渐进引入 TDesign Miniprogram 并保持暖宣纸书斋主题

在完成伴读学 V2.6 全端 36 个纯原生页面与组件的「暖宣纸书斋风」重塑（`ADR-0010`）后，基础版式与品牌辨识度已稳定，但手写弹出层动效、防滚动穿透、轻提示、确认弹窗、骨架屏与图片懒加载/裂图兜底等高频交互控件仍存在持续维护成本。经过两轮 `/grill-with-docs` 设计对齐，我们决定在**坚守单一微信原生小程序架构（`ADR-0001`）与「暖宣纸书斋风」视觉系统（`ADR-0010`）**的前提下，渐进引入腾讯官方开源的 **`tdesign-miniprogram`（MIT）** 作为唯一主力 UI 组件库，通过全局 `--td-*` CSS 变量将其深度主题化，并在第一阶段（Phase 1）聚焦 7 个高收益交互与加载组件，暂不引入额外图表库。

## Considered Options

1. **继续 100% 纯原生手写，不引入任何开源 UI 组件库**：零第三方依赖与 `npm` 构建负担，但弹窗动效、防穿透、骨架屏、统一 Toast/Dialog 与图片占位需持续自研维护，难以达到成熟商业小程序的交互细腻度。
2. **引入 `@vant/weapp`（有赞，MIT）**：老牌轻量且社区案例多，但整体维护节奏相对放缓、风格偏电商，且在微信 `glass-easel` 组件框架与严格 TypeScript 环境下存在更多历史兼容摩擦。
3. **引入 `weui-miniprogram`（微信官方，MIT）**：可通过 `useExtendedLib` 规避主包体积占用，但现代交互组件偏少、默认视觉偏传统微信工具感，难以支撑家校成长手账体验。
4. **一次性全量重写全部 36 个页面与组件**：会将刚刚收口的 `ADR-0010` 页面全部打散，样式回归面大（含 150 处 `<button>` 与 21 处 `<picker>`），性价比远低于分层渐进接入。
5. **同步引入开源图表库（如 `uCharts` / `echarts-for-weixin`）**：会叠加主包 `2 MB` 体积与 Canvas 调试复杂度；本轮先让主力 UI 组件库与 `"style": "v2"` 移除稳态落地，后续再按需独立叠加。
6. **渐进引入 `tdesign-miniprogram` 并以 `--td-*` 深度换肤（已采纳）**：腾讯官方维护活跃、原生适配 `glass-easel` 与 TypeScript、组件齐全且支持全量 CSS 变量换肤，配合 `lazyCodeLoading: "requiredComponents"` 可将主包体积控制在合理范围内。

## Consequences

- **主题与视觉一致性（延续 `ADR-0010`）**：在 `miniprogram/app.wxss` 的 `page` 选择器中建立全局 `--td-*` 到暖宣纸语义 Token 的映射桥（`#F7F5F0` 画布、`#135D49` 深松墨绿主色、`#B45309` 暖琥珀、`#C83E37` 朱砂红、`#1C231F` / `#525E57` 暖炭墨文字），继续保持 WCAG AA `>= 4.5:1` 对比度、Variant A 4-Tab 导航、零未成年人自由对话窗与长辈 `>= 44px (88rpx)` 外部触控热区。
- **弹出层适配器模式（零调用方改动）**：保留 `<overlay-sheet>` 作为全端唯一对外弹窗门面，仅在其内部将手写遮罩替换为 `t-popup`，使全端现有 17 处抽屉与弹窗零改动获得平滑进出场动效与背景防滚动穿透，同时继续统一把关 `zTier` 三级层叠（`300/400/500`）、`84vh` 胶囊避让、安全区底距与 `slot="footer"`。
- **图标体系分工并行**：全端现有 320 处本地内联 `<svg-icon>` 继续作为业务主图标方案（零 CDN 依赖、1.8px 统一线宽、离线稳定），新增业务图标继续补入 `miniprogram/utils/icons.ts`；仅允许 TDesign 组件内部自带的小图标使用其默认实现，不在主包内嵌全量 Base64 字体。
- **第一阶段（Phase 1）组件边界**：首批仅接入 7 个高收益组件 —— `t-popup`（嵌入 `<overlay-sheet>`）、`t-toast`（替代 14 处 `wx.showToast`）、`t-message`（顶部轻提示）、`t-dialog`（替代 6 处 `wx.showModal`）、`t-skeleton` 与 `t-loading`（升级主视图首屏加载态）、`t-image`（升级作业照片、书写样本与错题缩略图的懒加载与裂图兜底）。`<app-header>`、`<role-tabbar>`、9 处 `.segmented-bar`、21 处原生 `<picker>` 与 150 处 `<button>` 在第一阶段继续保持现有成熟原生实现。
- **移除 `"style": "v2"` 与审计守卫升级**：按 TDesign 官方要求从 `miniprogram/app.json` 移除 `"style": "v2"`（全端经核实有 0 处原生 `<switch>` / `<checkbox>` / `<radio>`，无开关控件回归面），并在 `miniprogram/app.wxss` 补齐非 `v2` 下的原生 `<button>` / `<input>` / `<textarea>` 重置基线。`miniprogram/tests/variant-a-ui-audit.test.mjs` 保留对自研 `pages/` 与 `components/` 的全部既有红线（`miniprogram_npm/` 不在扫描范围内），适配 `<overlay-sheet>` 委托 `t-popup`，并新增防回退断言确保 `app.json` 不含 `"style": "v2"` 且 `app.wxss` 声明核心 `--td-*` 映射。
- **`npm` 构建流与 2 MB 主包监控**：`miniprogram/project.config.json` 保持 `packNpmManually: false`，`.gitignore` 继续忽略 `miniprogram/node_modules/` 与 `miniprogram/miniprogram_npm/`；在 `miniprogram/package.json` 锁定 `tdesign-miniprogram` 版本，拉取代码后需执行 `npm install` 并在微信开发者工具点击「工具 → 构建 npm」。若后续扩展组件导致主包接近 `2 MB` 上限，再评估启用按需分包或 `packNpmManually`。
