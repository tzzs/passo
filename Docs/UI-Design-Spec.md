# Passo UI 设计规范

本文档只记录无法从代码或检查推导出的设计判断。可执行规则已移入
`scripts/lint_agent_rules.py`；组件行为以 `Passo/Components/` 源码为准。

## 设计定位

界面接近系统 Wallet 的直接、可信、低干扰，同时保留票据类型带来的情绪化色彩。
重点是快速识别下一张可用票据、确认条码可扫、完成导入和添加到 Wallet。

- 票据优先：主要屏幕的视觉中心是票据卡片或识别结果。
- 类型有色彩，结构保持一致：类型通过主题色和字段布局区分，导航与信息层级稳定。
- 深色沉浸、浅色系统：深色页面用票据主题渐变和玻璃材质；浅色页面用系统背景色。
- 操作路径短：扫描、相册导入、确认、添加 Wallet 保持单步可见或贴近当前上下文。

## 字体与信息层级

系统字体，不引入外部字体。字号是设计判断，不是 token：

| 场景 | 字号 / 权重 |
|---|---|
| 首页品牌标题 | 34 bold |
| 票据标题 full card | 24 bold |
| 票据标题 compact card | 18 bold |
| 页面导航标题 | 17 semibold |
| 主按钮文字 | 16 semibold / medium |
| 字段值 | 15-18 semibold |
| 字段标签 / 辅助说明 | 11-13 regular / medium |
| 条码原文 | 10 monospaced |

- 票据标题单行显示，必要时 `minimumScaleFactor(0.8)`。
- 条码、编号、原始码值用 monospaced 并保持字距。
- 辅助信息用降低透明度表达权重，而不是新增强颜色。

## 组件使用中的非显然约束

- `GlassCardView`：当宿主使用 `rotation3DEffect`（卡片翻转）时必须传
  `useStaticBackground: true`，否则离屏渲染会让材质发灰。
- `TicketCardView` 的条码区用白底，保证可扫性优先于沉浸视觉；条码占位必须稳定，
  不因异步生成造成布局跳动。
- 不要在 `GlassCardView` 外再套一层装饰性卡片。

## 交互

- 票据滑动操作要有阈值，不能轻触误触发。
- 重要状态变化使用 `withAnimation` 和既有 `AppAnimation` token。
- Wallet 添加、签名、购买、恢复购买等异步流程必须有 loading 或错误状态。
- 触觉反馈只用于扫描成功、卡片翻转、关键确认等少数场景。

## 无障碍与本地化

- 图标-only 按钮必须有可读含义；主要按钮补 `accessibilityLabel`，
  UI 测试稳定节点补 `accessibilityIdentifier`。
- 票据标题、时间、地点、条码状态应能被 VoiceOver 读出。
- 源语言是 zh-Hans（`project.yml` 的 `developmentLanguage`），英文字符串在
  `Localizable.xcstrings` 中维护；新增文案保持两语言一致。
- 日期优先使用系统 `formatted(...)`，避免手写格式导致地区不一致。
