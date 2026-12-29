# 饮刻 SipMoment — 界面设计优化方案与设计规范 v1.0

> 适用版本：v2.1（UI 设计优化落地，319 用例 / 27 套件）
> 落地状态：**P0 / P1 / P2 全部完成**（见第 7 节清单与文末「落地记录」）
> 范围：视觉（字体 / 配色 / 图标 / 动效）、布局、交互细节、多屏适配、协作流程
> 不改动：`Domain/` 层零改动，零网络约束与 `scripts/assert-no-network.sh` 校验继续成立

---

## 1. 现状审计（问题清单）

对 `Sources/SipMomentKit/Features/` 下 8 个界面文件（约 5,000 行）做了样式采集，问题集中在「无统一 Token」与「固定像素布局」两类：

### 1.1 视觉层问题

| 编号 | 现象 | 证据 | 影响 |
|---|---|---|---|
| V1 | 颜色直接散落在视图代码里，无品牌主色 | `NSColor.secondaryLabelColor` 45 处、`systemOrange` 11 处、`windowBackgroundColor` 7 处、`systemGreen` 6 处、`white` 8 处、`black` 6 处、`systemRed` 4 处、`separatorColor` 4 处、`controlBackgroundColor` 5 处 | 换肤/调色要改 8 个文件；浅色深色下观感不一致 |
| V2 | 全屏遮罩写死深色 | `OverlayViews.swift:293` `NSColor(red: 0.06, green: 0.09, blue: 0.13, alpha: 0.92)` | 系统浅色模式下突兀，无法随外观联动 |
| V3 | 悬浮卡写死白色半透明 | `OverlayViews.swift:130` `NSColor.white.withAlphaComponent(0.08)` | 浅色背景上几乎不可见 |
| V4 | 字号不成阶梯 | 9 / 10 / 11 / 12 / 13 / 14 / 15 / 16 / 30 / 44 共 10 档，`systemFont(ofSize: 11)` 17 处、`12` 15 处 | 层级混乱；9pt 在非 Retina 屏不可读 |
| V5 | 强调色语义混乱 | 同一屏里 `systemOrange`（暂停态）、`systemGreen`（达标）、`controlAccentColor`（焦点）三种语义并存 | 用户分不清「品牌色 / 状态色 / 系统色」 |
| V6 | 圆角只有一处（6 / 10 / 14 三种） | `cornerRadius` 仅 4 处命中 | 卡片、按钮、浮层圆角不统一，视觉不"成套" |
| V7 | 菜单栏角标与进度弧对比不足 | `ProgressRingRenderer.swift:25` 轨道 alpha 0.28、进度 1.0、角标 4.4pt | 菜单栏密集时角标易被忽略 |

### 1.2 布局层问题

| 编号 | 现象 | 证据 |
|---|---|---|
| L1 | 窗口尺寸全部固定，不可缩放 | 设置窗 `700×620`（`SettingsView.swift:107,1200`）、Popover `336×560`（`PopoverView.swift:204`）、引导页 `520×460`（`OnboardingView.swift:82,729`）、历史 `500×300`（`HistoryView.swift:267`）、诊断 `500×400`（`DiagnosticsView.swift:57`） |
| L2 | 间距非 4 的倍数 | Popover `rootStack.spacing = 7`、上下内边距 10、左右 14；设置页 12 / 16 混用 |
| L3 | 固定高度约束多 | 26 / 40 / 30 / 24 / 22 / 52 / 400 / 300 / 120 共 9 种；行高 26 与系统控件 22 不对齐 |
| L4 | 固定宽度约束多 | 280 / 180 / 170 / 140 / 130 / 120 / 110 / 86 / 80 / 60 / 42 / 22 / 16 共 13 种，文字一长就截断或撑破 |
| L5 | 无滚动兜底 | 设置页仅部分 Tab 包了 `ScrollView`；小屏或辅助功能大字号下内容会被裁掉 |
| L6 | 底部操作区不固定 | 设置页「保存/还原」在滚动内容末尾，长 Tab 需要滚到底才能保存 |

### 1.3 交互层问题

| 编号 | 现象 |
|---|---|
| I1 | 按钮无主次层级：Popover 底部「记录」「撤销上次」「收起到后台」视觉权重接近 |
| I2 | 图标按钮缺 `accessibilityLabel`（`OverlayViews` 关闭按钮、设置页若干 `NSButton` 仅设 `title` 或 `image`） |
| I3 | 输入校验只在 `controlTextDidChange` 打红字，缺行内错误文案与失焦校验 |
| I4 | Toast 无统一时长与出入场动效 |
| I5 | 快捷键不成体系（仅 ⌘Q 被接管、⌘W 未接管，⌘, 未绑定设置） |
| I6 | 无「减少动效 / 增强对比度」适配 |

---

## 2. 协作分工与衔接（美工工程师 ↔ 前端设计工程师）

两条线**并行开工、契约交接、双人走查**，不是「设计稿 → 丢给开发」的单向流水线。

### 2.1 职责边界

| 维度 | 美工工程师（视觉设计） | 前端设计工程师（UI 实现） |
|---|---|---|
| 负责 | 色板、字体阶梯、图标、动效曲线、各界面高保真规格、深浅色截图走查 | Design Token 代码化、组件库、布局约束、交互状态机、多屏适配、键盘可达性 |
| 产出物 | `design-tokens.json`（唯一事实源）、SF Symbols 选型表、界面规格卡（标注图）、视觉验收报告 | `UI/Theme.swift`、`UI/Components.swift`、改造后界面、UI 回归脚本 |
| 不做 | 不写布局约束代码、不改业务逻辑 | 不私自定义色值/字号/间距，一切引用 Token；不改 `Domain/` |

### 2.2 三段式衔接流程

```
① Token 定稿          ② 组件契约              ③ 双人走查
美工 → design-tokens.json    美工 → 组件规格卡        前端提交 PR
前端 → UI/Theme.swift        前端 → UI/Components.swift  美工按视觉清单截图比对
双方签字冻结                  命名一一对应              前端跑交互回归
                                                      ↓
                                              差异清单 → 修复 → 复审 → 合并
```

**硬规则（Single Source of Truth）**
1. 任何颜色、字号、间距、圆角、阴影、动效时长，**必须先在 Token 表登记**，再在代码中引用；禁止出现裸值。
2. `UI/Theme.swift` 是唯一实现入口，命名为 `SipTheme.Color.* / SipTheme.Font.* / SipTheme.Space.* / SipTheme.Radius.* / SipTheme.Motion.*`。
3. 组件命名与规格卡一一对应：规格卡叫 `SipCard`，代码里就是 `SipCard`，禁止别名。
4. 走查不通过时，由美工出「差异清单」（位置 + 期望值 + 实际值 + 截图），前端只改差异，不重构。

### 2.3 交接节奏（RACI）

| 阶段 | 美工 | 前端 | 主理人 |
|---|---|---|---|
| Token 定稿 | R（主责） | C（评审可行性） | A（签字） |
| 组件规格卡 | R | C | A |
| 实现 | I（知会） | R | A |
| 视觉走查 | R | C（修差异） | A |
| 交互回归 | I | R | A |
| 合入主干 | I | R | A |

> R=Responsible 主责 / A=Accountable 签字 / C=Consulted 咨询 / I=Informed 知会

---

## 3. Design Tokens 规范

### 3.1 颜色（语义化 + 动态适配浅色/深色）

全部用 `NSColor(name:dynamicProvider:)` 定义，跟随系统外观自动切换。

**品牌色（Brand）**

| Token | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `brand` | `#1F7AEC` | `#4D9BFF` | 进度弧、主按钮、选中态、链接 |
| `brandHover` | `#1A6CD4` | `#66A9FF` | 主按钮悬停 |
| `brandPressed` | `#155BB5` | `#3A87E8` | 主按钮按下 |
| `brandSoft` | `brand @ 10%` | `brand @ 16%` | 品牌色浅底（pill、选中行背景） |

**语义状态色**

| Token | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `success` | `#28A745` | `#34C759` | 达标、保存成功 |
| `warning` | `#E08600` | `#FF9F0A` | 暂停、额度不足、注意 |
| `danger` | `#D93025` | `#FF453A` | 校验错误、清空数据、删除 |
| `info` | 同 `brand` | 同 `brand` | 提示条 |

> 约定：系统 `controlAccentColor` **只**用于系统原生控件（复选框勾选、焦点环、Popover 箭头），不参与业务语义。

**文本层级**

| Token | 取值 | 用途 |
|---|---|---|
| `textPrimary` | `labelColor` | 标题、数值、正文 |
| `textSecondary` | `secondaryLabelColor` | 说明、单位、次要标签 |
| `textTertiary` | `tertiaryLabelColor` | 占位符、禁用态 |
| `textOnBrand` | 固定 `#FFFFFF`（浅深一致） | 品牌色底上的文字 |

**表面层级**

| Token | 取值 | 用途 |
|---|---|---|
| `surfaceWindow` | `windowBackgroundColor` | 窗口底、Popover 底 |
| `surfaceCard` | `controlBackgroundColor` | 卡片、输入框底 |
| `surfaceElevated` | 浅 `#FFFFFF` / 深 `#2C2C2E` | 悬浮卡、弹出层 |
| `surfaceSunken` | 浅 `#F5F5F7` / 深 `#1C1C1E` | 分组底、列表底 |
| `surfaceOverlay` | 浅 `#FFFFFF @ 0.86` / 深 `#0F1620 @ 0.92` | 全屏遮罩（替换硬编码深色） |
| `separator` | `separatorColor` | 分隔线 |
| `separatorStrong` | `separatorColor @ 1.6x`（或 `quaternaryLabelColor`） | 卡片描边 |

### 3.2 字体阶梯

字族：`SF Pro Text`（西文/数字，系统自动）+ `PingFang SC`（中文回退）。数字统一用 `monospacedDigitSystemFont`，防止倒计时/水量跳变。

| Token | 字号 / 字重 | 行高 | 用途 |
|---|---|---|---|
| `display` | 56 / semibold，等宽数字 | 64 | 全屏遮罩倒计时 |
| `title1` | 34 / semibold | 42 | 全屏遮罩主标题 |
| `title2` | 22 / semibold | 28 | 引导页标题、空态标题 |
| `title3` | 17 / semibold | 24 | Popover 标题「饮刻」、设置页页标题 |
| `headline` | 14 / semibold | 20 | 卡片标题、分组标题 |
| `body` | 13 / regular | 18 | 设置项正文、按钮 |
| `subhead` | 12 / medium | 16 | 次要正文、紧凑按钮、表格行 |
| `caption` | 11 / regular | 14 | 说明文字、单位、计数 |
| `footnote` | 10 / medium | 12 | 仅限徽标/角标数字，**禁止用于正文** |

规则：
- 正文最小 11pt，`9pt` 两处（`OverlayViews`、`HistoryView`）全部提升到 11pt。
- 字重只用 `regular / medium / semibold` 三档，不出现 `bold`。
- 大字号辅助功能：提供 `SipTheme.Font.scaled(_:)`，按 `NSFont.systemFontSize / 13.0` 比例缩放。

### 3.3 间距（4pt 网格）

| Token | 值 | 用途 |
|---|---|---|
| `space1` | 4 | 图标与文字间距、微调 |
| `space2` | 8 | 控件内间距、行内元素 |
| `space3` | 12 | 表单行间距、列表项间距 |
| `space4` | 16 | 页面内边距、分组间距 |
| `space5` | 20 | 卡片内边距 |
| `space6` | 24 | 区块间距 |
| `space8` | 32 | 页面级留白 |

> 现状 `rootStack.spacing = 7`、内边距 `10 / 14` 全部改为 8 的倍数或 4 的倍数（页面内边距 16、区块 16、行 8）。

### 3.4 圆角 / 描边 / 阴影

| Token | 值 | 用途 |
|---|---|---|
| `radiusSm` | 6 | 输入框、小按钮、pill 内的徽标 |
| `radiusMd` | 10 | 卡片、分组容器 |
| `radiusLg` | 14 | 窗口内浮层、悬浮卡 |
| `radiusXl` | 18 | 全屏遮罩主卡 |
| `radiusPill` | 999 | 胶囊按钮、状态标签 |

| Token | 值 | 用途 |
|---|---|---|
| `shadowCard` | `black @ 0.06`，radius 6，y −2 | 卡片 |
| `shadowFloat` | `black @ 0.18`，radius 24，y −8 | 悬浮卡、Popover 内容 |
| `shadowOverlay` | `black @ 0.35`，radius 40，y −12 | 全屏遮罩主卡 |

> 深色模式下阴影减弱 40%（`black @ 0.10`），改用 1px 高光描边（`white @ 0.08`）区分层级。

### 3.5 动效

| Token | 时长 | 曲线 | 用途 |
|---|---|---|---|
| `motionFast` | 120ms | easeOut | 按钮按下、hover、开关切换 |
| `motionBase` | 200ms | easeInOut | Toast 出入场、折叠展开 |
| `motionSlow` | 320ms | easeOut | 全屏遮罩淡入、进度环数值变化 |

规则：
- 所有动效必须先判断 `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`，为 true 时直接跳变（时长置 0）。
- 进度环数值变化用 `motionSlow` 插值，避免数字突跳。

### 3.6 图标规范

**菜单栏图标**（`ProgressRingRenderer`，模板图 `isTemplate = true`）

| 参数 | 现值 | 新值 |
|---|---|---|
| 画布 | 18×18 | 19×19（系统菜单栏标准 18–22 区间取中） |
| 线宽 | 2.4 | 2.6 |
| 轨道 alpha | 0.28 | 0.22（更轻，突出进度） |
| 进度弧 | 1.0 | 1.0 |
| 线帽 | round | round（保持） |
| 暂停态 | 双竖线 | 双竖线，间距 0.36r，高 1.0r（更醒目） |
| 达标态 | 中心实心点 | 中心实心点 0.42r |
| 角标 | 直径 4.4 | 直径 5.0，外圈留 1px 透明环（避免与进度弧粘连） |

**功能图标**（SF Symbols）

| 场景 | 符号 | 字号 / 字重 | 颜色 |
|---|---|---|---|
| 喝水 | `drop.fill` | 14 / medium | `brand` |
| 护眼远眺 | `eye` | 14 / medium | `brand` |
| 久坐起身 | `figure.stand` | 14 / medium | `brand` |
| 拉伸 | `figure.flexibility` | 14 / medium | `textSecondary` |
| 颈肩姿势 | `figure.seated.side` | 14 / medium | `textSecondary` |
| 呼吸放松 | `wind` | 14 / medium | `textSecondary` |
| 微休息 | `cup.and.saucer` | 14 / medium | `textSecondary` |
| 专注 | `timer` | 14 / medium | `textSecondary` |
| 作息 | `moon.stars` | 14 / medium | `textSecondary` |
| 屏幕时间 | `desktopcomputer` | 14 / medium | `textSecondary` |
| 户外光照 | `sun.max` | 14 / medium | `textSecondary` |
| 设置 | `gearshape` | 14 / regular | `textSecondary` |
| 暂停 | `pause.circle` | 14 / regular | `warning` |
| 静默 | `bell.slash` | 14 / regular | `textSecondary` |
| 专注中 | `scope` | 14 / regular | `brand` |
| 收起后台 | `arrow.down.right.and.arrow.up.left` | 14 / regular | `textSecondary` |
| 空态 | `drop` | 40 / light | `textTertiary` |

规则：
- 所有图标按钮必须设置 `accessibilityLabel`；纯装饰图标 `accessibilityElement = false`。
- 图标与文字基线对齐用 `NSImage.alignmentRect`，禁止用固定 padding 硬凑。
- 图标尺寸用 `NSImage.SymbolConfiguration(pointSize:weight:)` 生成，禁止缩放位图。

---

## 4. 各界面优化规格

### 4.1 菜单栏图标

- 尺寸 19×19，线宽 2.6，轨道 alpha 0.22。
- 角标直径 5.0，外圈留白。
- 增加 `accessibilityLabel`：「已喝 X ml，目标 Y ml」/「已暂停」/「已达标」。
- 悬停 tooltip 显示进度百分比（`NSStatusItem.button.toolTip`）。

### 4.2 Popover（336×560 → 360×600，最小 320×480）

| 区域 | 现状 | 优化 |
|---|---|---|
| 根栈 | spacing 7，内边距 10/14 | spacing 12，内边距 16 |
| 标题行 | 16 semibold + 11 日期 | 17 semibold + 12 日期，日期用 `textSecondary` |
| 进度环 | 120×120，自绘 | 132×132，轨道 `brand @ 0.15`，进度 `brand`，数值用等宽数字 |
| 关键数字 | 3 列 `fillEqually` | 保持 3 列，数值 20 semibold 等宽，标签 11 `textSecondary` |
| 期望值 | 11 `textSecondary` | 保持，行距 +2 |
| 下次提醒 | 12 `textSecondary` | 13 `textSecondary`，前置 `clock` 图标 |
| 暂停行 | 两个等宽按钮，高 26 | 胶囊按钮组，高 30，主操作「暂停 1 小时」描边 + 「暂停今天」文字按钮 |
| 静默/专注行 | 两个等宽按钮，高 26 | 胶囊按钮组，高 30；静默中显示 `warning` 色胶囊「静默中 · 恢复」 |
| 快捷记录 | 动态重建按钮 | 按钮高 40，圆角 `radiusMd`，hover 提升到 `brandSoft` 底 |
| 自定义输入 | 高 24，宽 ≥70 | 高 32，宽 ≥80，圆角 `radiusSm`，`monospacedDigit` |
| 今日记录列表 | 表格 + 空态文案 | 保留表格；空态加 40pt `drop` 图标 + 「今天还没有记录」`caption` |
| 底部 | 「收起到后台」与主操作同级 | 主操作「记录一杯」填充 `brand`；「收起到后台」「退出后台」降为 `textSecondary` 文字按钮，tooltip 分别说明常驻与退出（⌘Q） |

### 4.3 设置窗口（700×620 → 760×660，最小 680×560）

- 窗口可缩放：`styleMask` 加 `.resizable`，`contentMinSize = 680×560`，默认 760×660。
- 顶部 Tab 保留（6 个），Tab 标题用 `body`，选中态底部 2px `brand` 指示条。
- 每个 Tab 统一包 `ScrollView`，垂直自适应；**底部「保存 / 还原默认」固定在窗口底部**（不随滚动）。
- 表单行：标题列固定 160pt（`textSecondary`），控件列自适应；输入框右对齐、等宽数字、高 28、圆角 `radiusSm`。
- 分组用卡片：`surfaceCard` 底、`radiusMd`、内边距 20、组标题 `headline` + 上下间距 8/12。
- 校验错误：输入框描边 `danger` 1px + 行内 11pt `danger` 文案，不弹窗。

### 4.4 健康提醒 Tab（12 类清单）

- 表头说明条：`surfaceSunken` 底、`radiusSm`、11pt `textSecondary`，说明「每条提醒可独立开启全屏强弹窗；未开启时使用默认提醒方式；强弹窗最小间隔 20–45 分钟」。
- 每类一条卡片，两行布局：
  - 第一行：`[图标 18] [名称 13] [层级 pill] [当前提醒方式状态 pill] ......... [启用开关]`；
  - 第二行：`[缩进 26] 提醒间隔 [下拉 96] 分钟 ......... [全屏强弹窗开关]`（开关带 tooltip 与无障碍标签「<名称> 全屏强弹窗」）。
- 层级 pill：强弹窗 = `danger @ 10%` 底 / `danger` 字；引导弹窗 = `warning @ 10%` / `warning`；温和提示 = `textSecondary @ 10%` / `textSecondary`。
- 状态 pill（由 `SipPillView.update(text:tint:)` 运行时刷新）：未启用 = `textSecondary`；默认提醒 = `textSecondary`；全屏强弹窗 = `brand`；单条已开启但总开关关闭 = `warning`「默认提醒（总开关关）」。
- 行间距 8；关闭态整行降透明度（`alphaValue 0.55`）。
- 「一键静默 / 恢复」放在 Tab 顶部操作条右侧，不占独立行。

### 4.5 引导页（520×460 → 560×500）

- 顶部步骤指示器：圆点 6pt，当前步 `brand`，已完成 `brand @ 0.5`，未到 `separator`。
- 标题 `title2`，正文 `body` `textSecondary`，行宽 ≤ 420。
- 主按钮填充 `brand`，宽 ≥ 140，高 36；次按钮文字按钮。
- 窗口 `contentMinSize = 480×420`，可缩放。

### 4.6 历史视图（500×300 → 640×420）

- 可缩放，最小 560×360；表格行高 32，斑马纹用 `surfaceSunken`。
- 顶部日期选择器用系统 `NSDatePicker`，统一样式。
- 空态：40pt `calendar` 图标 + `caption` 文案。

### 4.7 诊断视图（500×400 → 640×480）

- 日志区用 `NSFont.monospacedSystemFont(ofSize: 11)`，`surfaceSunken` 底，`radiusMd`。
- 「复制诊断信息」主按钮填充 `brand`；其余次要。
- 可缩放，最小 560×400。

### 4.8 全屏遮罩（强弹窗）

| 元素 | 现状 | 优化 |
|---|---|---|
| 背景 | 写死深色 0.92 | `surfaceOverlay` 动态色（浅色半透明白 / 深色深蓝黑），叠加 `NSVisualEffectView` 可选 |
| 主标题 | 30 semibold | 34 semibold（`title1`） |
| 详情 | 15 regular | 15 regular，`textSecondary`，行宽 ≤ 620 |
| 倒计时 | 44 semibold | 56 semibold，等宽数字（`display`） |
| 确认按钮 | 高 40，宽 ≥170 | 高 44，宽 ≥180，填充 `brand`，`radiusPill` |
| 稍后按钮 | 高 40，宽 ≥160 | 高 44，宽 ≥160，描边 `separatorStrong`，文字 `textPrimary` |
| 长按跳过条 | 高 52，宽 280 | 高 48，宽 300，圆角 `radiusPill`，底色 `white @ 0.12`（深）/ `black @ 0.06`（浅） |
| 主卡 | 无 | 可选：`surfaceElevated` + `radiusXl` + `shadowOverlay`，内边距 32，最大宽 760 |
| 多屏 | 仅主屏 | 所有屏幕各建一个遮罩窗口（配置项 `allScreens` 默认 true） |

### 4.9 悬浮卡（轻量提示）

- 宽 360，圆角 `radiusLg`（14→16 统一取 `radiusLg`），`surfaceElevated` 底，`shadowFloat`。
- 标题 14 semibold、正文 12 `textSecondary`、信息值 15 semibold 等宽。
- 按钮：主「记一杯」填充 `brand`（高 32），次「稍后」描边；关闭按钮 24×24，`accessibilityLabel = "关闭"`。

---

## 5. 交互细节规范

### 5.1 按钮状态机

| 状态 | 视觉 | 说明 |
|---|---|---|
| normal | 填充 `brand` / 描边 `separatorStrong` / 无底文字 | 三种变体：primary / secondary / ghost |
| hover | 填充 `brandHover`；描边底色 `surfaceSunken`；文字 `textPrimary` | 120ms 过渡 |
| pressed | 填充 `brandPressed`；整体透明度 0.85 | 即时 |
| disabled | 填充 `brand @ 0.35`，文字 `textTertiary` | 不响应 hover |
| focus | 外扩 2px 系统 `controlAccentColor` 焦点环 | 键盘 Tab 到达时显示 |

### 5.2 键盘与快捷键

| 快捷键 | 行为 | 范围 |
|---|---|---|
| `Tab / Shift+Tab` | 焦点在可交互控件间顺序移动 | 所有窗口 |
| `Return` | 触发默认按钮（保存 / 记录 / 确认） | 设置窗、Popover、全屏遮罩 |
| `Esc` | 关闭 Popover / 设置窗 / 引导页 | 全屏遮罩**不**响应 Esc（保持长按跳过，防误触） |
| `⌘,` | 打开设置 | 全局（应用激活时） |
| `⌘H` | 收起到后台（隐藏窗口常驻，不退出进程） | 全局（应用激活时） |
| `⌘W` | 关闭窗口并收起 | 全局（应用激活时） |
| `⌘Q` | 退出后台（强制结束后台进程，与主面板「退出后台」一致） | 全局（应用激活时） |

> 焦点顺序按视觉从上到下、从左到右；`nextKeyView` 显式串联。

### 5.3 反馈

- **Toast**：`surfaceElevated` + `radiusMd` + `shadowFloat`，居中底部，停留 1.8s，`motionBase` 淡入淡出；同屏只保留一条，新消息替换旧消息。
- **保存成功**：Toast「已保存」，不弹窗。
- **危险操作**（清空数据）：`NSAlert` 二次确认，按钮文案具体化（「清空全部记录」而非「确定」）。
- **校验**：失焦即校验；错误文案紧跟输入框下方；修正后立即清除。
- **进度环**：数值变化 `motionSlow` 插值；达标时中心点 `success` 色 + 一次 0.2s 脉冲。

### 5.4 可访问性

- 所有图标按钮 `accessibilityLabel`；进度环 `accessibilityValue = "已喝 X ml，目标 Y ml"`。
- 最小可点击区域 28×28（关闭按钮从 22 提升到 24，仍小于标准，故加 `contentInsets` 扩大热区）。
- 尊重系统设置：
  - `accessibilityDisplayShouldReduceMotion` → 动效时长 0
  - `accessibilityDisplayShouldReduceTransparency` → 遮罩改为不透明纯色
  - `accessibilityDisplayShouldIncreaseContrast` → 分隔线/描边加粗到 1.5px，文字提升到 `textPrimary`

### 5.5 鼠标

- 遵循 macOS 惯例：按钮不设 `pointingHand` 光标（仅文本链接使用）。
- 表格行 hover 显示 `surfaceSunken` 底。

---

## 6. 多屏与尺寸适配规范

### 6.1 支持范围

| 维度 | 范围 |
|---|---|
| 逻辑分辨率 | 1024×640（最小）～ 6016×3384（Pro Display XDR） |
| 缩放 | 默认 / 更大文本 / 更多空间 三档 |
| Retina | 1x / 2x 均需清晰（矢量图标 + `contentsScale`） |
| 多屏 | 主屏 + 外接屏；全屏遮罩默认全屏显示 |

### 6.2 适配策略（按优先级）

1. **可缩放优先**：所有独立窗口加 `.resizable` 并设 `contentMinSize`，禁止写死 `frame`。
   - 设置窗 min 680×560 / 默认 760×660
   - 引导页 min 480×420 / 默认 560×500
   - 历史 min 560×360 / 默认 640×420
   - 诊断 min 560×400 / 默认 640×480
2. **滚动兜底**：设置页每个 Tab 包 `NSScrollView`；Popover 根栈高度超 600 时启用滚动。
3. **约束优先级**：
   - 文本 `setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)`
   - 按钮 `.required`
   - 宽度用 `greaterThanOrEqualTo` + `lessThanOrEqualTo` 双约束，不用 `equalToConstant`
4. **内容最大宽度**：全屏遮罩主卡 `min(760, screen.width * 0.62)`；引导页正文 `min(420, width - 64)`。
5. **多屏**：全屏遮罩遍历 `NSScreen.screens`，每屏一个窗口，主屏用 `NSScreen.main` 定位；Popover 跟随菜单栏图标所在屏。
6. **字体缩放**：`SipTheme.Font.scaled` 基准 13pt，按 `NSFont.systemFontSize / 13` 比例放大；放大后布局用 `>=` 约束 + 滚动，不裁切。
7. **矢量清晰**：图标全部用 SF Symbols；自绘进度环按 `backingScaleFactor` 重绘，不缩放位图。

### 6.3 断点表

| 界面 | 最小 | 默认 | 最大 | 超限行为 |
|---|---|---|---|---|
| Popover | 320×480 | 360×600 | 420×700 | 纵向滚动 |
| 设置窗 | 680×560 | 760×660 | 无 | 表单列拉伸，标题列固定 160 |
| 引导页 | 480×420 | 560×500 | 720×640 | 正文换行 |
| 历史 | 560×360 | 640×420 | 无 | 表格滚动 |
| 诊断 | 560×400 | 640×480 | 无 | 日志区滚动 |
| 全屏遮罩 | 跟随屏幕 | 跟随屏幕 | 主卡宽 ≤760 | 主卡居中，文字换行 |
| 悬浮卡 | 320 | 360 | 400 | 正文换行 |

---

## 7. 落地任务清单

### P0（视觉统一，必须先做）

| # | 任务 | 文件 | 验收 |
|---|---|---|---|
| P0-1 | 新建 `UI/Theme.swift`：Color / Font / Space / Radius / Shadow / Motion 六组 Token | 新增 | 编译通过，Token 命名与第 3 节一致 |
| P0-2 | 全量替换硬编码颜色为 `SipTheme.Color.*`（`secondaryLabelColor` 45 处、`systemOrange` 11 处等） | 8 个界面文件 | 全局 grep 无裸 `NSColor.` 业务色 |
| P0-3 | 字号全部走 `SipTheme.Font.*`，9pt 提升到 11pt | 8 个界面文件 | 无 `systemFont(ofSize:)` 裸调用 |
| P0-4 | 间距统一为 4 的倍数（Popover rootStack 7→12、内边距 10/14→16） | PopoverView | 无 7/10/14 等非网格值 |
| P0-5 | 按钮主次层级：主按钮填充 `brand`，次按钮描边，文字按钮 ghost | PopoverView / SettingsView / OverlayViews | 每屏主操作唯一 |
| P0-6 | 图标按钮补 `accessibilityLabel`；进度环补 `accessibilityValue` | OverlayViews / SettingsView / PopoverView | 辅助功能检查器无未命名控件 |
| P0-7 | 菜单栏进度环视觉微调（19pt / 2.6 线宽 / 轨道 0.22 / 角标 5.0） | ProgressRingRenderer | 浅色深色菜单栏均清晰 |

### P1（布局与组件化）

| # | 任务 | 文件 | 验收 |
|---|---|---|---|
| P1-1 | 新建 `UI/Components.swift`：`SipCard` / `SipButton` / `SipPill` / `SipFormRow` / `SipSectionHeader` | 新增 | 各界面复用，无重复工厂方法 |
| P1-2 | 设置窗可缩放 + 底部操作条固定 + 各 Tab 滚动兜底 | SettingsView | 最小 680×560 无截断，长 Tab 可滚且保存按钮常驻 |
| P1-3 | 健康提醒 Tab 卡片化（行高 44、层级 pill、A 级「全屏」徽标） | SettingsView | 11 行信息层级清晰，开关/输入不挤 |
| P1-4 | 全屏遮罩视觉升级（`surfaceOverlay` 动态色、主卡 `radiusXl`、倒计时 56、按钮 44 高） | OverlayViews | 浅色/深色下均协调 |
| P1-5 | 悬浮卡 `surfaceElevated` + `shadowFloat` + 圆角统一 | OverlayViews | 浅色背景可见 |
| P1-6 | 引导页/历史/诊断可缩放 + 最小尺寸 + 空态图标 | OnboardingView / HistoryView / DiagnosticsView | 最小尺寸无裁切 |
| P1-7 | 快捷键体系：`⌘,` 设置、`⌘W` 收起、`⌘⌥Q` 彻底退出、`Esc` 关窗 | AppContainer / MenuBarController | 各键位生效且不冲突 |
| P1-8 | 全屏遮罩多屏显示（每屏一个窗口） | OverlayWindowController | 外接屏同时显示 |
| P1-9 | 输入校验行内错误文案 + 失焦校验 | SettingsView | 错误态可见、修正后消失 |

### P2（体验打磨）

| # | 任务 | 验收 |
|---|---|---|
| P2-1 | Toast 统一 1.8s + `motionBase` 淡入淡出 | 不闪烁、不堆叠 |
| P2-2 | 进度环数值 `motionSlow` 插值 + 达标脉冲 | 数字不跳变 |
| P2-3 | 减少动效 / 减少透明 / 增强对比度三项系统适配 | 开关切换后即时生效 |
| P2-4 | UI 回归脚本：`SIPMOMENT_DEBUG_*` 启动各界面截图比对（浅色/深色/最小窗口） | 快照可重复 |
| P2-5 | 字体缩放 `SipTheme.Font.scaled` + 大字号下无裁切 | 系统字号调大后布局不破 |
| P2-6 | 设计走查报告（美工出图，附深浅色对照） | 差异清单归零 |

---

## 8. 验收清单

### 视觉（美工签字）
- [ ] 全局无裸色值，全部引用 `SipTheme.Color.*`
- [ ] 字号只出现在 9 档阶梯内，最小 11pt
- [ ] 间距均为 4 的倍数，页面内边距 16
- [ ] 圆角只用 5 档（6 / 10 / 14 / 18 / pill）
- [ ] 浅色、深色两套截图均通过对比度检查（正文 ≥ 4.5:1，大字 ≥ 3:1）
- [ ] 品牌色只用于进度、主按钮、选中态，不与系统强调色混用

### 交互（前端签字）
- [ ] 每屏主操作唯一且视觉最重
- [ ] 所有图标按钮有 `accessibilityLabel`
- [ ] Tab 顺序与视觉顺序一致，`Return` 触发默认按钮
- [ ] 校验错误有行内文案，修正即清除
- [ ] 危险操作有二次确认，按钮文案具体
- [ ] 快捷键表全部生效，无冲突

### 适配（双方共同）
- [ ] 最小窗口尺寸下无文字截断、无控件重叠
- [ ] 内容超出一屏时可滚动，底部操作区常驻
- [ ] 1x / 2x 屏图标均清晰
- [ ] 多屏时全屏遮罩正确显示
- [ ] 系统字号放大、减少动效开启后布局与交互正常

---

## 9. 实施顺序建议

1. **第 1 步**：美工出 `design-tokens.json`（第 3 节内容定稿）→ 主理人签字。
2. **第 2 步**：前端落 `UI/Theme.swift` + 全量替换颜色/字号/间距（P0-1 ~ P0-4）→ 构建 + 现有 317 用例回归通过。
3. **第 3 步**：前端做 P0-5 ~ P0-7（按钮层级、可访问性、菜单栏图标）。
4. **第 4 步**：美工按第 8 节视觉清单走查浅色/深色截图，出差异清单。
5. **第 5 步**：前端做 P1（组件库 + 可缩放 + 遮罩升级 + 快捷键）。
6. **第 6 步**：双人复验 + 打包安装 `/Applications/SipMoment.app`。
7. **第 7 步**：P2 体验打磨与 UI 回归脚本。

> 风险提示：P1-2（设置窗可缩放）会改动 `SettingsView` 的根布局，需同步检查 `SIPMOMENT_DEBUG_TAB=0..5` 各 Tab 启动无崩溃；P1-8（多屏遮罩）需确认 `collapseToBackground` 不误关遮罩窗口（现有逻辑已保证，改动时勿破坏）。


---

## 10. 落地记录（v2.1）

### 已完成

- **P0**：`UI/Theme.swift` 六组 Token（Color / Font / Space / Radius / Shadow / Motion）+ 辅助功能开关；8 个界面文件颜色/字号全部 Token 化（零裸 `NSColor.`、零裸 `systemFont(ofSize:)`）；4pt 网格间距；按钮主次层级（`SipButton` primary/secondary/ghost）；图标按钮 `accessibilityLabel` 与进度环 `accessibilityValue`；菜单栏进度环 19pt / 2.6 线宽 / 轨道 0.22 / 角标 5.0 带透明环。
- **P1**：`UI/Components.swift`（`SipButton` / `SipCardView` / `SipPillView` / `SipSectionHeader` / `SipEmptyState` / `SipIcon`）；设置窗 760×660 可缩放（min 680×560）+ 全 Tab 滚动兜底 + 底部操作条常驻；健康提醒 Tab 卡片化（图标 + 名称 + 层级 pill + 全屏徽标 + 间隔 + 开关，关闭态降透明度）；全屏遮罩 `surfaceOverlay` 动态色 + 倒计时 56pt + 按钮 44 高 + 长按条 300×48；悬浮卡 `surfaceElevated` + `shadowFloat`；引导页 560×500 可缩放；主菜单快捷键 `⌘,` 设置 / `⌘Q,⌘W` 收起 / `⌘⌥Q` 彻底退出 / `Esc` 关窗；多屏遮罩沿用 `NSScreen.screens` 全屏覆盖；行内校验沿用 `errorLabels`。
- **P2**：Toast 1.8s + `motionBase` 淡入淡出；进度环 `motionSlow` 插值 + 达标脉冲；减少动效 / 减少透明 / 增强对比度适配；`scripts/ui-snapshot.sh` 走查脚本（浅色/深色 × 10 场景，隔离数据目录）；`SipTheme.Font.scale` 字号缩放；浅色/深色走查截图已完成核验。
- **测试与约束**：新增 `AppPathsTests`（2 用例）→ 319 用例 / 27 套件全通过；`assert-no-network.sh` ALL PASS。

### 落地时对规范的微调

| 项 | 规范原值 | 实际值 | 原因 |
|---|---|---|---|
| 设置页表单标题列宽 | 132pt | 160pt | 「快捷按钮数值（逗号分隔）」等中文标题 132pt 会截断 |
| 全屏遮罩说明文字 | 15pt | `bodyLarge` 15pt | 补入字体阶梯 |
| 胶囊圆角 | `Radius.pill = 999` | `SipPillView.height / 2 = 9` | `CALayer.cornerRadius` 超过短边一半时圆角路径退化为空，导致标签不渲染 |
| 进度环三列数字 | 20pt | 16pt 等宽 | 336→360 宽下三列均分，20pt 会挤压「1800 ml」 |
| 暂停/静默行按钮高度 | 30pt | 30pt | 与系统 rounded bezel 高度对齐 |

### 走查截图

- 浅色：`artifacts/ui-snapshots/light/`（10 张）
- 深色：`artifacts/ui-snapshots/dark/`（10 张）
- 覆盖：Popover、设置页 6 个 Tab、引导页、全屏遮罩、悬浮卡；均通过存活检查与视觉比对。

---

## 11. 落地记录（v2.2）：强弹窗可读性 + 设置页苹果风格精简

### 目标
用户反馈「弹窗字体偏小」「设置页观感复杂、手动填写内容过多、操作繁琐」。按 Apple HIG 的「预设优先、渐进披露、默认值即最优」原则重构设置页，并为强弹窗建立独立大字号阶梯。

### 强弹窗与悬浮卡字号阶梯（`Theme.swift` + `OverlayViews.swift`）

| Token | 字号 | 用途 |
|---|---|---|
| `overlayDisplay` | 72pt semibold | 全屏倒计时数字 |
| `overlayTitle` | 44pt semibold | 全屏主标题 |
| `overlayDetail` | 20pt regular | 全屏说明文字 |
| `overlayHint` | 18pt medium | 解锁提示 |
| `overlayButton` | 18pt medium | 确认 / 稍后按钮 |
| `overlayLongPress` | 16pt medium | 长按跳过条 |
| `floatingTitle / Body / Info / Button / Caption` | 17 / 13 / 18 / 14 / 11pt | 悬浮卡各层级 |

配套放大：全屏按钮高 44→52pt、最小宽 180/160→200/180pt；长按条 300×48→320×56；文本最大宽 760/640→880/760；间距 8→10、4→6、24→28、20→24；新增 `SipTheme.Space.overlayTight=6 / overlayLoose=10 / overlayWide=28`。悬浮卡按钮高 30→36pt、宽 140/110→150/112。

### 设置页精简（`SettingsView.swift`）

1. **顶部「快速开始」常驻预设条**：3 张卡片（标准办公（推荐）/ 久坐防护 / 轻量提醒），由 `PresetKind` 定义，`presetClicked` 一键写入整套 `AppSettings`、`refreshControls()`、`revalidate()` 并 `model.saveSettings` 落盘；选中态卡片高亮 + 蓝色边框 + 「推荐」pill。
2. **20 类手动输入全部下拉化**：`ChoiceKey` + `choiceTable` + `choicePopups` + `makeChoicePopup` 构成唯一事实源；工作时段 07:00–22:00 每 30 分钟 31 档；饮水间隔、目标、杯容量、快捷记录组合、稍后、严格模式、护眼/起身、强弹窗最小间隔、11 类任务间隔全部为 `NSPopUpButton`。若持久化值不在候选表内则动态追加当前选项，保证既有行为不变。
3. **自动填充**：杯容量变化时 `autoMarkMl` 按 85% 自动推算 `markMl`，表单显示「xxx ml（杯容量 85%）」，不再手填。
4. **渐进披露**：「高级选项」disclosure 默认收起，收纳 `snoozeLimit`、`escalationDelaySeconds`、`strictDailyCap`、`floatingCardSuppressHours`、`eyeRestDuration`、`standUpDuration` 与提前预告开关。
5. **约束保持**：6 个 Tab 顺序与 `SIPMOMENT_DEBUG_TAB=0..5` 不变；保存前仍执行 `SettingsValidator.validate(draft)`；Token、按钮层级、可缩放与滚动兜底沿用 v2.1。

### 验证
- `swift build --disable-sandbox` 零错误；`.build/debug/SipMomentTests` 319 用例 / 27 套件全通过。
- 裸色值 / 裸字号自检 0；`assert-no-network.sh` ALL PASS。
- `build-app.sh release universal` 成功；`ui-snapshot.sh` 浅色/深色各 10 场景存活。
- 视觉走查：`/tmp/win-tab0.png`、`/tmp/win-settings-tab2.png`、`/tmp/win-settings-tab3-wellness.png`、`/tmp/sc-fullscreen.png`、`/tmp/sc-floatingcard.png` 逐张核验，预设卡片、下拉框、层级胶囊、大字号遮罩与悬浮卡均清晰无截断、无重叠。

---

## 12. 落地记录（v2.3）：全屏强弹窗卡片化与视觉层级精修

### 目标
用户要求「强弹窗展示时界面美观大气、字体足够大且层级清晰」。v2.2 的全屏遮罩为纯文字等宽居中堆叠，缺少视觉锚点与内容容器，层级仅靠字号区分，观感平淡。

### 视觉结构（自上而下，居中卡片内）
1. **顶部类别徽章**：按 `request.taskID` 映射 SF Symbol + 中文类别（饮水/护眼/起身/拉伸/姿势/呼吸/微休息/番茄/作息/屏幕/户外/健康），品牌色浅底圆角胶囊，`overlayBadge` 15pt semibold。
2. **主标题** `overlayTitle` 52pt bold + **说明** `overlayDetail` 22pt。
3. **分隔线** `overlayDivider`（360×1）。
4. **倒计时视觉焦点** `overlayDisplay` 96pt 等宽数字 + **解锁进度条** `OverlayProgressBar`（品牌色填充，随 `BreakViewModel.unlockProgress` 增长）+ **提示** `overlayHint` 19pt。
5. **主次按钮行**：确认（品牌色填充）/ 稍后（描边），`overlayButton` 20pt、高 56pt、最小宽 220/190pt。
6. **长按跳过条** `LongPressSkipControl`：360×60、`Radius.xl` 圆角、`overlayLongPress` 17pt、进度条加粗至 8pt。

### 新增 Token（`Theme.swift`）
- 字号：`overlayBadge` 15pt；`overlayDisplay` 72→96、`overlayTitle` 44→52 bold、`overlayDetail` 20→22、`overlayButton` 18→20、`overlayHint` 18→19、`overlayLongPress` 16→17。
- 颜色：`overlayCardFill`（浅/深色近不透明 0.99，杜绝背景透字）、`overlayCardStroke`、`overlayBadgeFill`、`overlayBadgeTint`、`overlayCountdownTrack`、`overlayDivider`；`surfaceOverlay` 不透明度 0.86→0.90。
- 间距/圆角/阴影：`overlayCardPadding` 44、`overlaySectionGap` 32、`Radius.overlayCard` 28、`Shadow.overlayCard`。

### 关键坑
`applyOverlayBackground()` 若在子视图 `wantsLayer = true` 之前调用，`layer?.backgroundColor` 因可选链静默失败，卡片实际透明并透出背后界面文字。修复：将调用移至 `setupUI()` 末尾，待所有子视图 layer 就绪后统一应用深浅色。

### 验证
319 用例 / 27 套件全通过；业务 UI 裸色值/裸字号 0；`assert-no-network.sh` ALL PASS；universal 包 7.5M；浅色/深色各 10 场景存活，放大核验 `artifacts/ui-snapshots/{light,dark}/fullscreen.png` 无透字、无截断、无重叠，深浅色对比度正常。

---

## 13. 落地记录（v2.4）：高级折叠组件、模块化拆分与主页面提醒倒计时

### 目标
用户反馈「提醒栏下方高级按钮显示异常」「项目组件/逻辑/样式耦合」「主页面希望看到每个提醒事项距离下次触发的倒计时，且准确、随数据同步刷新」。

### 高级折叠组件 `SipDisclosureView`（`UI/Components.swift`）
- 问题：系统 `.roundedDisclosure` + `.toggle` 在 `NSStackView` 中被水平压缩为「高...」，展开区易被裁切。
- 方案：自研 `NSView` 折叠组件，标题行由箭头（`chevron.right` / `chevron.down` 随状态切换）+ 完整标题组成，内容区以 `isHidden` 为唯一事实源，展开态铺满整行（`widthAnchor.constraint(equalTo: stack.widthAnchor)`），并写入 `setAccessibilityValue("已展开"/"已收起")`。
- 验证：`SIPMOMENT_DEBUG_ADVANCED=1` 走查显示完整「高级选项」、向下箭头与 7 项进阶参数，无压缩、无裁切。

### 模块化拆分
- **Settings**：`SettingsDefinitions.swift`（类型/预设/按钮/工具）、`SettingsTabBuilders.swift`（控件工厂与 6 个 Tab）、`SettingsView.swift`（状态、生命周期、订阅、校验、动作）、`SettingsWindowController.swift`（窗口控制器）。
- **Overlay**：`OverlayModels.swift`（`BreakViewModel` 与解锁进度）、`OverlayControls.swift`（`LongPressSkipControl` / `OverlayProgressBar`）、`OverlayViews.swift`、`OverlayWindowController.swift`。
- **Popover**：`PopoverView.swift`、`ProgressRingView.swift`、`ReminderCountdownSection.swift`。
- **Services**：`ReminderCountdownService.swift`（倒计时纯逻辑，独立可单测）。

### Popover 提醒倒计时区块规范
- 位置：进度环与关键数字行之后、暂停/静默控制行之前；卡片宽度与 `rootStack` 对齐。
- 行结构：SF Symbol 图标 + 任务名 + 等宽倒计时（`ReminderCountdownService.format` 输出 `MM:SS` / `H:MM:SS`）；无后续安排显示「今日已结束」。
- 层级着色：A 级强弹窗 → 品牌蓝，B 级引导 → 警告橙，C 级温和 → 次要灰；`CountdownRow.update(seconds:)` 仅在显示文本变化时更新，避免无谓重绘。
- 数据源：`AppModel` 以 1Hz 从 `stateStore.checkpoints` 重算（忽略已终结/过期检查点、剩余秒数向上取整），经 `countdownsPublisher` 推送；`refreshAll()` 同步调用，保证记录与设置变更立即反映。

### 关键坑
`PopoverController.showInDebugWindow()` 中 `PopoverView` 若为局部变量，`NSWindow.contentView` 只强持有 `NSView` 而不强持有 `NSViewController`，控制器随函数返回释放、`cancellables` 销毁，Combine 订阅全部取消，导致调试窗口倒计时仅显示首帧。修复：在 `PopoverController` 中新增 `debugViewController` 强引用并在 `close()` 释放。正式路径 `popover.contentViewController` 本就强持有，不受影响。

### 验证
326 用例 / 28 套件全通过；业务 UI 裸色值/裸字号 0；`assert-no-network.sh` ALL PASS；`build-app.sh release universal` 7.7M；浅色/深色各 10 场景存活；连续截图验证倒计时从 `03:31` 同步递减至 `03:28`（3 秒间隔）。README 嵌入 6 张窗口级干净截图（`docs/screenshots/`），相对路径引用。


---

## 14. 落地记录（v2.5）：提肛运动提醒、三模式主题切换与菜单栏图标改版

### 目标
用户提出三点需求：① 增加提肛运动的定时提醒；② 主页面添加主题切换按钮，支持跟随系统 / 明亮 / 暗黑；③ 菜单栏图标更明显、更明亮，并与应用 Logo 风格一致。

### 提肛运动（B 级引导弹窗，默认关闭）
- 归入 B 级而非 A 级全屏：提肛属于私密性较强的微运动，采用系统通知 / 引导弹窗呈现更得体；默认关闭，间隔默认 60 分钟，可在 5–240 分钟内下拉调整。
- 领域与接线：`TaskIDs.pelvicFloor = "pelvicFloor"`；`TaskReminderConfig.defaults()` 增至 12 类（`tier: .guided, strongPopup: false`）；新增 `PelvicFloorTask`（继承 `ConfigurableWellnessTask`，mergePriority 38）并注册进 `AppContainer.tasks`；主面板倒计时顺序 `AppModel.countdownTaskOrder`、设置页 `wellnessTaskOrder` 与 `symbol`（`heart`）、`PopoverView.symbol(for:)`、强弹窗 `overlayBadge`（`heart.fill` / 提肛运动）同步补齐。
- 文案：标题「做一组提肛运动」，正文「收紧盆底肌 3 秒、放松 3 秒，重复 10 次；坐姿即可完成，缓解久坐不适。」`policy` 不允许升级、不强弹窗、无 `fullScreenCopy`。

### 主题切换（跟随系统 / 明亮 / 暗黑）
- 领域模型：`AppearanceMode: String, Codable, CaseIterable`（`system` / `light` / `dark`），显示名「跟随系统 / 明亮 / 暗黑」与 SF Symbol（`circle.lefthalf.filled` / `sun.max` / `moon.stars`）；存入 `GeneralSettings.appearanceMode`，自定义 `init(from:)` 用 `decodeIfPresent` 向后兼容（旧 JSON 缺字段回落 `.system`）。
- 主页面入口：Popover 顶部标题行右侧新增「外观按钮」（图标 + 当前模式文案，如「☀︎ 明亮」），点击弹出三选项菜单（当前项打勾），调用 `model.setAppearanceMode(_:)`。
- 生效链路：`setAppearanceMode` → `settingsStore.updateUnvalidated` 持久化 → `NSApp.appearance = nil / .aqua / .darkAqua` → `onAppearanceChanged` 刷新菜单栏 → `refreshAll()` → Toast 提示。设置页「通用 → 外观主题」下拉与主页面按钮同源（`saveSettings` 后经 `applySettingsSideEffects` 调用 `applyAppearanceMode()`）。
- 响应刷新：`PopoverView` 订阅 `appearanceModePublisher` 并 KVO `view.effectiveAppearance`，同步更新 `updateLayerColors()` 与按钮图标文案；`SIPMOMENT_DEBUG_APPEARANCE` 走查变量优先于持久化设置。

### 菜单栏图标（与 App Logo 同风格）
- 由 19pt 黑白模板图改为 **21pt 彩色非模板图**（`isTemplate = false`）：圆角方形青绿渐变底（#216467 → #86B5B7）+ 中央白→浅薄荷水滴（尖朝下、柔和阴影）+ 12 点顺时针白色进度环（轨道半透明白 0.32、进度弧纯白）。
- 浅/深色菜单栏通过自适应细描边与内缘高光保持清晰；暂停=双竖线+进度弧弱化；达标=满圈亮白+水滴纯白+左上星芒；降级角标=右上角暖橙圆点并带透明间隔环。
- Token：`SipTheme.Color.menuBarIcon*` 共 12 个新增令牌集中在 `Theme.swift`，业务代码零裸值。`MenuBarController` 移除 `button.title` 文本角标避免重复，角标数改由 `accessibilityLabel` / `toolTip` 传达。

### 验证
330 用例 / 29 套件全通过（新增 `AppearanceModeTests` 4 用例，并更新 `HealthReminderV2Tests` 的 12 类与 9 类 B/C 断言）；业务 UI 裸色值/裸字号 0；`assert-no-network.sh` ALL PASS；universal 包 7.8M；浅色/深色走查存活；专项截图核验：主页面明亮/暗黑主题按钮、设置页提肛运动行、通用页外观下拉、持久化 `appearanceMode=dark` 启动自动进入深色且按钮显示「暗黑」、菜单栏新图标清晰明亮。


---

## 15. 落地记录（v2.6）：低调打赏入口

### 目标
用户提供微信、支付宝收款码，要求在 App 与 GitHub README 中加入打赏功能，且**不放在显眼位置**；同时保持项目「零网络」承诺。

### 设计
- **纯本地展示，零支付 SDK、零联网**：收款码经系统二维码识别器定位矩阵边界后裁剪为 760×760 正方形 JPG（`wechat.jpg` / `alipay.jpg`），去除昵称文字与外框蓝边（保留二维码内嵌容错图，经 `CICodeDetector` 验证裁剪前后 payload 完全一致、仍可扫码），各约 80KB随包分发到 `Resources/donate/`；`scripts/build-app.sh` 将其复制到 `Contents/Resources/donate/`，`DonateWindowController` 用 `Bundle.main.resourceURL` 加载（开发调试回退源码目录 `Resources/donate`），不触发 `assert-no-network.sh` 任何告警。
- **窗口规格**：`DonateWindowController`（560×520 固定尺寸，标题「支持饮刻」，Esc 关闭）；标题 + 副标题（「完全自愿，不影响任何功能」）+ 两张并排收款码卡片（`surfaceCard` + `Radius.md` + `separatorStrong` 描边，图片框 228×228 等比缩放（收款码已裁剪为 760×760 正方形矩阵图））+ 底部浅灰说明「收款码为本地图片 · 零网络请求」；内容垂直居中，无多余留白。
- **三处低调入口**：
  1. 主面板底部页脚「打赏」（`caption` 字号、`textTertiary` 浅灰、ghost 样式，位于「设置」与「收起到后台」之间，不抢主操作）；
  2. 菜单栏右键菜单「支持作者…」（置于「设置…」与「退出后台」之间）；
  3. 设置页「通用」Tab 操作行末尾浅灰小字「支持作者」。
- **收起后台联动**：`collapseToBackground()` 同步关闭打赏窗口。
- **README**：在末尾「支持作者」小节以并排表格嵌入 `docs/donate/wechat.jpg`、`docs/donate/alipay.jpg` 两张相对路径图片，位置靠后、不占据首屏。
- 走查：`SIPMOMENT_DEBUG_OPEN=donate` 调试入口；`ui-snapshot.sh` 场景扩至 11 个（含 donate），浅色/深色均存活。

---

## 16. 落地记录（v2.7）：饮水节奏与跨天统计校正

### 目标与规格
用户要求：跨天重新开始提醒时自动清零当日喝水量与次数（历史页保留旧日期数据）；全屏强弹窗显示数字与实际记录一致；一键快捷加水仅保留 250 ml；默认提醒间隔缩短为 30 分钟（并在设置中提供 40 分钟档）。

### 实现
- **跨天归零**：`ProgressService.resetForNewDay(day:)` 先发布空快照再按当日记录重算；`AppContainer.onDayRollover` 与 `catchUpDayRolloverIfNeeded` 共用该路径并同步 `stateStore` / `coordinator` / `model` / 遮罩状态。`ProgressService.refresh()` 校验 `stateStore.currentDay == today`，未跨天时禁止昨日检查点与统计泄漏；不删除旧日期 `intake_entries`，历史页不受影响。
- **全屏状态一致**：`WaterCopy.statusLine(drankMl:expectedMl:goalMl:)` 为唯一状态文案纯函数（`已喝 X / Y ml · 还差 Z ml · 今天 P%`）。`ReminderStateMachine` 升级与 `WaterTask.fullScreenCopy` 均以当前 `ctx.drankMl` 生成 `detail`；`OverlayWindowController.statusTextProvider` 读 `ProgressService.snapshot`，在弹窗呈现与 `refreshUI()` 时驱动 `BreakViewModel.statusText` → `FullScreenBreakView.refreshUI()` 实时刷新（悬浮卡同步 `updateStatus`）。确认文案在 v2.8 起由三档容量按钮取代（`confirmButtonTitle` 回退为 `+30 ml`）。
- **快捷容量与间隔**：v2.8 起 `GoalSettings.quickAddMl` 默认 `[30, 50, 100]`，`SettingsValidator` 仅允许 `[30, 50, 100]`（v2.7 时曾为单一 `[250]`，现已由三档替代），设置页 `.quickAdd` 为「30, 50, 100 ml（推荐）」，Popover、全屏强弹窗与悬浮卡统一显示 `+30 ml` / `+50 ml` / `+100 ml`（主面板自定义输入保留）；`WorkSchedule.default.intervalMinutes` 与 `TaskReminderConfig.defaults()[water].intervalMinutes` 均为 30，设置页 `.interval` 提供 `[30, 40, 45, 60, 90, 120]`；「节奏」与「健康提醒」两个饮水间隔入口双向同步，确保检查点生成一致。
- **一次性迁移**：`GeneralSettings.settingsVersion` 标记（旧 JSON 缺省解码为 0，默认 3）；`SettingsStore` 仅在 `settingsVersion < 2` 时把仍为旧默认 60 的饮水间隔迁到 30，并在 `settingsVersion < 3`（或缺 general 行）时将 `quickAddMl` 归一为 `[30, 50, 100]` 且写入 `settingsVersion = 3`；用户后续主动选择的间隔（含 60）不再被改写。

### 验证
362 用例 / 32 套件全通过（v2.8 更新三档快捷容量与迁移断言，新增 `OverlayQuickAdd` 6 用例）；`assert-no-network.sh` ALL PASS。

---

## 17. 落地记录（v2.8）：快捷饮水容量 30 / 50 / 100 ml 三档统一

### 目标与规格
将 App 内三处快捷饮水入口（主面板 Popover、喝水全屏强弹窗、悬浮卡）统一改为符合实际少量多次饮水习惯的 **30 / 50 / 100 ml**，去掉 `+250 ml` 快捷按钮；三处文案与点击行为一致，点击即记录该档容量并立即关闭弹窗。系统通知横幅动作「喝了 250 ml」（`DeliveryAction.log250` / `ReminderConstants.quickActionAmountMl`）不在本次范围内，保持不变。

### 实现
- **唯一事实源与文案**：`ReminderConstants.quickAddAmounts = [30, 50, 100]` 与 `ReminderConstants.quickAddTitle(_:) -> "+N ml"` 为三处共用常量与文案生成函数，标题逐字为 `+30 ml` / `+50 ml` / `+100 ml`。
- **主面板（Popover）**：`quickAddMl` 为 `[30, 50, 100]`，`PopoverView.updateQuickAdd` 一行三个等宽按钮（高 40，`.fillEqually`），保留自定义 ml 输入框，点击即记录并收起/保持在主面板。
- **全屏强弹窗**：`FullScreenRequest` 新增 `quickAddMlOptions: [Int] = []` 与 `resolvedQuickAddMlOptions`（喝水任务缺省回退三档，非喝水任务为空）。喝水任务（真实 `escalationDelayElapsed` 与 `SIPMOMENT_DEBUG_OPEN=fullscreen`）隐藏单一 `confirmButton`，以主色填充三容量按钮（一行 3 个，488×56，间距 16）+ 下一行「稍后 N 分钟」（保留长按跳过与退出严格模式）；沿用 10 秒倒计时门控（`isEnabled = isUnlocked`），解锁提示「现在可以确认饮水量了」。非喝水任务保持原单一确认按钮与稍后同行布局不变。
  - **点击即记并关窗链路**：`BreakViewModel.onQuickLog(ml)` → 先触发 `onAction(.log(ml))`（`AppModel.log` 同步落库并异步发 `.userLogged`，状态机将 `.escalated` 检查点置为无出边的 `.completed` 终态并下发 `.dismissFullScreen`、取消窗口唤醒，不会被 `reconcileWakeups` 重拉），随后**同步兜底调用** `dismissFullScreen(windowID:)`。后者幂等，既保证异步状态机事件到达前窗口已立即消失，又保证 debug 入口等无匹配 checkpoint 场景下窗口不会残留。
- **悬浮卡**：窗口尺寸由 `300×190` 调整为 **`330×256`**；喝水卡第一行三个等宽主色按钮（高 36，间距 8）+ 第二行全宽「稍后」（高 34）+ 进度条 + 自动关闭倒计时，2 行正文上限下最底元素仍距底边 >20pt，无重叠裁切。非喝水悬浮卡仅显示稍后按钮，不出现 250。点击容量按钮先 `onLog(ml)`，再复用 `closeAction()`（`didClose` 防重入 + 停止倒计时 + `onClose`）；`AppContainer` 对 `.dismissFloatingCard` 仅 `break`，不会覆盖刚写入的记录与完成状态。
- **设置与迁移**：`SettingsValidator` 仅允许 `[30, 50, 100]`（错误文案「快捷加水为 30 / 50 / 100 ml」）；设置页 `.quickAdd` 唯一选项为「30, 50, 100 ml（推荐）」（value `30,50,100`）。`SettingsStore.currentMigrationVersion = 3`；v2 库（`[250]`、`settingsVersion=2`）升级后落库为 `[30,50,100]` 与 `3`，且不会把 v2 用户主动选的 60 分钟间隔改回 30；重复启动幂等。

### 验证
362 用例 / 32 套件全通过（基线 353 + 新增 9 用例，另更新相关失效断言）；`assert-no-network.sh` ALL PASS。

---

## 18. 落地记录（v2.9）：单条提醒「全屏强弹窗」独立开关

### 目标与规格
用户要求为每条提醒增加自定义提醒方式：每条提醒可独立开启或关闭「全屏强弹窗」开关（例如将「提肛运动」设为全屏强弹窗）；开关状态可保存并在提醒触发时按配置生效；未开启时使用默认提醒方式；设置界面提供清晰的开关入口与状态展示。

### 实现
- **唯一事实源**：`TaskReminderConfig.strongPopup` 为每条提醒的独立开关，`ReminderSettings.taskConfigs` 为唯一事实源；`strongPopupTaskIDs` 改为由 `taskConfigs` 派生的计算属性（setter 同步回写各条配置），并显式编码以保持导出/备份 JSON 兼容。`TaskReminderConfig` 自定义解码：缺失 `strongPopup` 回落 `false`（默认提醒方式）；`ReminderSettings` 解码时若存在旧字段 `strongPopupTaskIDs`，以其为准覆盖回 `taskConfigs`，避免旧数据丢失或整组设置重置。
- **触发路径**：`ReminderSettings.isStrongPopupEnabled(for:)` = 总开关 && 单条开关；`WaterTask` / `EyeRestTask` / `StandUpTask` / `ConfigurableWellnessTask` 的 `policy(for:context:)` 统一读取它。`ConfigurableWellnessTask` 开启后 `strongPopup = true` 并提供 `fullScreenCopy`（标题 = `spec.title`、说明 = `spec.body`、确认按钮「已完成，继续工作」、`shouldLogWater = false`、10 秒倒计时）；关闭或总开关关闭时 `strongPopup = false`、`fullScreenCopy = nil`，到点仅投递默认系统通知 / 悬浮卡，不安排升级唤醒。`ReminderStateMachine` 沿用既有门控（静默链、跨任务最小间隔、每日上限、升级前复检），无需特判任务类型。
- **设置界面（健康提醒 Tab）**：每条提醒两行卡片——第一行 `[图标] [名称] [层级 pill] [当前提醒方式状态 pill] ... [启用]`，第二行 `[提醒间隔下拉] 分钟 ... [全屏强弹窗开关]`（tooltip 说明开启后升级为全屏、关闭时使用默认提醒）。状态 pill 由 `SipPillView.update(text:tint:)` 在 `refreshControls` / 任意开关变更后刷新：未启用 / 默认提醒 / 全屏强弹窗 / 默认提醒（总开关关）。总开关文案改为「启用全屏强弹窗（总开关）」，表头说明条同步更新。
- **动作来源检查点**：`OverlayWindowController.Action` 的 `.log` / `.complete` / `.snooze` / `.skip` 携带来源 `checkpointID`（全屏取 `FullScreenRequest.checkpointID`，悬浮卡取 `Delivery.checkpointID`）；`AppModel` 通过 `resolveActiveCheckpoint(_:)` 优先命中来源检查点，找不到才回落 `activeCheckpoint()`，避免多任务同时活跃时把完成 / 稍后 / 跳过误作用到其他提醒。

### 验证
371 用例 / 33 套件全通过（新增 `PerTaskStrongPopup` 8 用例与 `OverlayQuickAdd` 1 用例，并更新相关断言）；`assert-no-network.sh` ALL PASS。

---

## 19. 落地记录（v2.10）：强弹窗全类型公平轮转 + 饮水记录即时响应

### 目标与规格
用户反馈两个问题：① 全屏强弹窗里只出现喝水提醒，护眼 / 起身 / 提肛等其他提醒从不展示；② 点击全屏里的 `+30 ml` 后 App 明显卡顿且记录未能及时呈现。

### 根因
- **强弹窗只弹喝水（调度层，非渲染层）**：`FullScreenBreakView` / `OverlayWindowController` 本身已按 `request.taskID` 支持全部类型。真正原因有四：全局唯一 `lastStrongPopupAt` 被每 30 分钟的喝水占满，其他任务无法满足最小间隔；多任务同时到期无公平仲裁，先到先抢且喝水成功后刷新全局时间戳；已有 `.escalated` 状态时第二条仍会调用 `presentFullScreen` 替换当前窗口；`strictDailyCap` 达上限后 `ReminderEngine.reconcileWakeups()` 对 `.notified` 仍排过期 `escalateAt`，被拦后状态不变 → 下次对账立刻 `fire` → 再写一条 `strictDailyCap` 事件，形成事件风暴（本机真实库 `reminder_events` 达 13,931,197 行，其中 13,930,680 条为 `strictDailyCap`，文件 4.2 GB）。
- **点击 30 ml 卡顿**：`AppModel.log` 同步路径末尾调用 `refreshAll()` → `refreshDiagnostics()` → `eventRepo.recent(limit: 20)`；该查询 `ORDER BY occurred_at_utc DESC, rowid DESC LIMIT ?` 无可用索引，在千万行表上全表扫描 + 临时 B-tree（实测 3.128 秒），阻塞主线程。

### 实现
- **按任务独立最小间隔**：`ReduceContext.lastStrongPopupAtByTask: [TaskID: Date]`；`ReminderCoordinator` 在 `refreshCounters` 按 `task_id` 从当日 `escalated` 事件恢复，`noteStrictEscalation(taskID:)` 同时更新全局与按任务时间戳；`Effect.noteStrictEscalation(taskID:)` 与 `ReminderEngine.onStrictEscalation: ((TaskID) -> Void)?` 上报来源任务。`ReminderStateMachine.lastStrongPopupDate(for:ctx:)` 在映射为空时回落全局 `lastStrongPopupAt` 保持兼容。
- **公平仲裁**：`escalationWinner(triggerID:states:ctx:)` 在 `escalationDelayElapsed` 门控前选择本轮胜者：过滤不参与强弹窗、未到升级期限（触发者除外）、仍在自身最小间隔内的任务；剩余按「最近一次全屏时间最早（从未弹过最早）→ `mergePriority` 高 → ID 升序」排序，仅当胜者是当前触发者时才升级。
- **已升级互斥**：`escalationDelayElapsed` 开头若状态表存在任一 `.escalated` 直接 `break`（保持 `notified`，由响应窗口兜底）。
- **排期顺延与防风暴**：`evaluate()` 中 `escalateAt = now + delay + throttleRemaining`，仅当 `< now + 响应窗口(10 分钟)` 才排升级唤醒；`ReminderEngine` 新增 `escalationAttempted: [String: Date]`（checkpointID → notifiedAt），`fire("escalate")` 无论成功或被门控拦下都记录，`reconcileWakeups()` 对同一次通知不再重排，并在状态变化后清理过期条目。
- **记录即时响应**：`AppModel.log` / `undoLast` 改用 `refreshAfterIntakeChange()`（`progressService.refresh()` → `progress` → `onRefreshMenuBar` → `refreshHistory()` → `recomputeCountdowns()`），同步路径不再调用 `refreshDiagnostics()`；诊断页 `DiagnosticsView` 打开时自行调用。
- **Schema v2 索引**：`Migrations.currentVersion = 2`，新增 `CREATE INDEX IF NOT EXISTS idx_events_occurred ON reminder_events(occurred_at_utc)`；`PersistenceTests` 断言 `user_version == 2`、`schema_migrations` 行数、索引存在且 `recent` 查询计划命中索引、无 `TEMP B-TREE`。

### 验证
- 377 用例 / 34 套件全通过（新增 `StrongPopupFairness` 6 用例：按任务限流、公平仲裁、已升级互斥、升级顺延与超窗不排、达上限只记一次 `strictDailyCap`、升级成功只弹一次并上报来源任务）；`assert-no-network.sh` ALL PASS；release universal 8.1M 构建成功。
- 真实库清理：先备份至 `Backups/sipmoment-pre-cleanup-20261228.sqlite`（4.2 GB APFS 克隆），`DELETE FROM reminder_events WHERE kind='strictDailyCap'`（80 秒）+ `VACUUM`（0.7 秒）后：行数 13,931,197 → 517，文件 4.2 GB → 216 KB，`PRAGMA integrity_check = ok`。
- 覆盖安装并启动 `/Applications/SipMoment.app`：v2 迁移自动应用（`schema_migrations` 新增 version 2，`user_version = 2`，`idx_events_occurred` 已建）；`EXPLAIN QUERY PLAN` 为 `SCAN reminder_events USING INDEX idx_events_occurred`（无临时 B-tree）；`recent(20)` 实测 0.053–0.139 ms（原 3.128 s）；点击记录同步路径相关查询均在 0.2 ms 内。
- 启动后首条升级事件为 `standUp-2026-12-28-11:30`（`escalated`，11:36:56），不再是喝水独占；无新增 `strictDailyCap` 事件。

---

## 20. 落地记录（v2.11）：主界面「退出后台」入口与 ⌘Q 强制退出

### 目标与规格
用户要求：主界面提供「退出后台」功能入口；支持快捷键 `Command+Q` 强制退出后台进程；明确触发条件、交互行为与退出后的状态处理，并确保主界面入口与快捷键行为一致。

### 实现
- **统一退出入口**：`AppContainer.terminateApplication()` 作为唯一退出路径——主面板底部「退出后台」按钮（`PopoverView` → `AppModel.quitFromBackground()`）、主菜单 `⌘Q`（`AppDelegate.menuQuit`）、菜单栏右键「退出后台」全部调用它；`AppDelegate.applicationShouldTerminate` 不再拦截 `⌘Q` 为「收起到后台」，统一返回 `.terminateNow`。
- **主菜单**：新增 `App/AppMenu.swift`（`AppMenuBuilder`）集中构建主菜单：`⌘Q` 退出饮刻、`⌘H` 收起到后台、`⌘W` 关闭窗口并收起、`⌘,` 设置；`⌘⌥Q` 旧别名移除。
- **主面板页脚**：保留「收起到后台」（ghost 文字按钮，tooltip 说明常驻），新增「退出后台」（ghost 文字按钮，tooltip「退出饮刻后台进程（⌘Q），退出后不再提醒」，无障碍标签「退出后台」）；页脚顺序：设置 / 打赏 / 收起到后台 / 退出后台。
- **触发条件**：主面板按钮在面板打开时可用；`⌘Q` 在应用激活时生效（主面板、设置窗、引导页、打赏窗、全屏遮罩；全屏倒计时期间同样可强制退出）；不注册系统级全局热键，仅驻留菜单栏未激活时通过右键「退出后台」或打开主面板触发。
- **交互行为**：按钮与 `⌘Q` 均为立即退出，无二次确认；不再出现「按 ⌘Q 却只是收起」的不一致行为。`收起到后台` 仅由主面板按钮 / `⌘H` / `⌘W` / 关窗触发，隐藏窗口并继续常驻提醒。
- **退出后的状态处理**：`prepareForTermination()`（幂等）在退出前执行：`engine.cancelAllWakeups()`、取消事件总线任务、停止 `SleepIdleMonitor` / `FrontmostAppMonitor`、停止 `AppModel` 倒计时定时器、`overlayController.dismissAllFullScreen()` + `dismissFloatingCard()`、关闭设置/引导/打赏窗口与主面板、`notificationService.clearAllNotifications()`（清除已投递与待投递通知）、`PRAGMA wal_checkpoint(TRUNCATE)` 落盘。不修改用户设置与既有记录；进程退出后无菜单栏图标、无后台唤醒；重新启动按当日 `reminder_events` 重建状态，不补发、不重复弹全屏，未响应项按响应窗口自然记为 `missed`。

### 验证
380 用例 / 35 套件全通过（新增 `AppMenuTests` 3 用例：⌘Q 绑定退出且不占用收起、⌘H/⌘W/⌘, 与动作独立、终止委托返回 `.terminateNow`）；`assert-no-network.sh` ALL PASS；`ui-snapshot.sh --no-shot` 11 场景全部存活；release universal 构建成功并覆盖安装 `/Applications/SipMoment.app`。

- **真实实例 ⌘Q 验证**：用隔离数据目录（`SIPMOMENT_DATA_DIR=/tmp/...`、`SIPMOMENT_DEBUG_OPEN=popover`）启动真实 app 进程，再通过 `CGEvent.postToPid` 投递 `Command+Q`：进程立即退出（`pgrep` 仅剩正式实例），退出后 `sipmoment.sqlite-wal` 为 0 字节（`wal_checkpoint(TRUNCATE)` 生效、数据已并入主库），`PRAGMA integrity_check = ok`，`schema_migrations = 1,2`，测试数据保留、设置未被改动。
