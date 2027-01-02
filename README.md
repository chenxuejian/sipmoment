# SipMoment 饮刻

![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Platform: macOS 13+](https://img.shields.io/badge/Platform-macOS%2013%2B-black.svg)
![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-orange.svg)

一款开源（MIT）的 macOS 菜单栏饮水与健康提醒应用。零网络、零账号、零遥测——所有数据只存在本地。欢迎 Star ⭐ 与 Issue。

## 功能

- **菜单栏图标**：与应用 Logo 一致的青绿渐变圆角方 + 白色水滴 + 明亮进度环，实时显示今日饮水进度与百分比，更醒目、更明亮
- **Popover 面板**：进度环、已喝/目标/还差、**各提醒事项实时倒计时**（每秒刷新，与检查点同源）、**外观主题切换按钮**（跟随系统 / 明亮 / 暗黑，即时生效并持久化）、快捷记录（+30 ml / +50 ml / +100 ml 三档）、自定义输入、今日记录列表、暂停/恢复
- **智能提醒**：7 状态提醒机（planned → preNotice → notified → escalated → snoozed → completed/skipped/missed）
- **进度门控**：缺口 < max(150 ml, 8% × 目标) 时不提醒
- **午休静默**：午休期间不生成检查点，进度保持上午段累计
- **上下文静默**：会议白名单（按前台应用 Bundle ID）、睡眠/锁屏、空闲、手动暂停、达标后静默
- **稍后提醒**：自定义稍后时间与次数上限，到上限记为错过
- **后台常驻与退出后台**：主面板底部提供「收起到后台」与「退出后台」两个入口；`⌘H` / `⌘W` / 关窗仅收起到后台并继续提醒；`⌘Q`、主面板「退出后台」与菜单栏右键「退出后台」共用同一条退出路径，强制结束后台进程（退出前停止调度与监视器、关闭窗口与遮罩、清理通知并落盘 WAL；不修改设置与记录，下次启动按事件重建、不补发）
- **12 类健康提醒**：A 级强弹窗（喝水 / 护眼远眺 / 久坐起身，默认开启）、B 级引导弹窗（拉伸、颈肩姿势、呼吸放松、微休息、**提肛运动 / 盆底肌**，默认关闭）、C 级温和提示（番茄钟、作息睡前、屏幕使用时间、户外光照，默认关闭），每类均可独立开关、设置间隔与提醒方式（单条「全屏强弹窗」开关）
- **全屏遮罩强提醒**：默认只开 3 类（喝水 / 护眼 / 起身），每条提醒可独立开启或关闭「全屏强弹窗」（例如把「提肛运动」设为全屏强弹窗）；开启后到点先发系统通知、未响应再升级为全屏，未开启时使用默认提醒方式（系统通知 / 悬浮卡）。全屏渲染按 `request.taskID` 适配全部 12 类提醒（类别徽章 + 任务自身文案；喝水走 30/50/100 ml 三档按钮，其余任务走「已完成，继续工作」）。调度层按任务独立计算最小间隔（20–45 分钟）并做公平轮转：多条同时到期时最久未弹全屏的任务优先，已有全屏展示时不抢占，避免喝水提醒长期独占强弹窗。10 秒倒计时解锁、一键记录 / 完成、长按跳过；居中卡片式大字号布局（类别徽章 → 52pt 主标题 → 22pt 说明 → 96pt 倒计时 + 解锁进度条 → 主次按钮 → 长按跳过），层级清晰、美观大气
- **融合多提醒（v2.12）**：合并时间窗口内到期的多条强弹窗提醒自动合并为一次「聚合全屏列表」展示（顶部「N 项待办」摘要 + 逐项完成），避免每隔几分钟弹一次全屏打断深度工作；合并规则可配置——合并时间窗口（30–120 分钟）、单次最多合并条数（2–5 条）、合并最小间隔（15–60 分钟，间隔内不重复弹聚合全屏）；组内超量项不丢弃、走独立通道，重要提醒不被遗漏
- **提醒模式切换（v3.5）**：设置页「提醒」Tab 提供「单独提醒 / 汇总弹窗提醒」分段选择。单独提醒模式下每个事项到点各自触发提醒（保持 v3.4 前的合并窗口语义）；汇总弹窗提醒模式下，升级全屏时把全部待处理事项集中到同一个弹窗，逐项呈现标题、内容与操作按钮（喝水三档记录、逐项开关、「全部完成」统一确认）。设置随 AppSettings 持久化，旧版 JSON 缺省回落「单独提醒」，导出/导入向后兼容
- **强弹窗视觉重构（v3.5.1，Apple 风格）**：强弹窗整体视觉对齐 apple.com 官网——简洁克制、留白充分、圆角阴影自然。新增 `SurfaceButton`（primary 品牌色胶囊 / secondary 浅灰描边胶囊，悬停渐变 + 主按钮品牌色柔光投影）与 `TextActionButton`（管理提醒项 / 退出严格模式：品牌色文字、悬停浅底）两个组件；Digest 行状态标签升级为品牌色/中性胶囊，悬停底色与描边 0.12s 渐变动效；入场动效收敛为 0.30s ease-out 上浮 20pt；倒计时锁定期间解锁提示呼吸动效（0.55 最低透明度、1.4s 往复、解锁/离窗即停）；全部色值/间距/圆角/动效经 SipTheme 令牌统一管理，尊重系统「减少动态效果」
- **统一强弹窗 Digest（v3.4）**：任意一次全屏强弹窗都把当前**全部已启用提醒项合并到同一个弹窗**一次性展示，不再逐条弹出。列表按设置页顺序完整显示每项的原有标题、说明与状态，每项带独立「启用」开关——关闭即时移出弹窗并落库到设置，不再出现在后续强弹窗、也不参与「全部完成」；「管理提醒项」可随时重新启用。文案与触发链路（检查点 → 通知 → 升级 → 静默 → 合并/公平仲裁 → 全局弹窗档期 → 全屏）不变，喝水三档快捷记录与统一完成按钮保留
- **专注优先策略（v3.0，可选开关，默认关闭）**：在保留既有提醒引擎的前提下加入「集中调度 + 分级路由」。为每条提醒提供 T0 仅记录 / T1 菜单栏角标 / T2 系统通知 / T3 全屏强弹窗四级投递通道，并引入全局注意力预算（全屏每日上限默认 3 次、全局冷却默认 60 分钟；通知每日上限默认 12 次、最小间隔默认 15 分钟），超预算自动降级为角标并记录 `focusBudget` 事件；支持按星期的定时免打扰窗口（hard 全部静默 / soft 仅屏蔽全屏，内置午间 12:00–13:30 预设）；支持限时专注会话（默认 50 分钟，到点自动结束并发送「期间 N 条提醒已静默」摘要）；内置 3 套策略预设（专注优先 / 均衡 / 严格自律），设置页新增「专注与免打扰」卡片，主面板专注按钮显示剩余分钟数
- **一键静默与自动抑制**：支持静默 2 小时 / 恢复；会议白名单、专注会话 / 专注类应用前台、空闲、午休、睡眠锁屏、达标后自动抑制
- **严格模式**（可选）：全屏提醒，10 秒倒计时解锁；喝水任务提供 `+30 ml` / `+50 ml` / `+100 ml` 三档按钮，点击即记并立即关闭全屏；支持稍后、长按 3 秒跳过、每日上限与连续跳过降级
- **悬浮倒计时卡片**（可选）：倒计时自动关闭，不抢焦点；喝水卡同样提供 `+30 ml` / `+50 ml` / `+100 ml` 三档按钮（330×256），点击即记并关闭卡片
- **设置窗口**：顶部「快速开始」3 套预设（标准办公 / 久坐防护 / 轻量提醒）一键配置；6 个 Tab（节奏/目标/提醒/健康提醒/数据/通用）全部改为预设下拉，无需手填；杯量自动按 85% 推算快捷记录值；「高级选项」采用完整可点的折叠组件（`SipDisclosureView`），默认收起、展开完整铺满；实时校验、红字提示
- **历史记录**：7/30 天切换、达标天数/平均达标率/总饮水统计、柱状图与每日列表
- **数据导出/导入**：JSON / CSV 格式，按日期合并，幂等
- **三步引导**：工作时段 → 目标与杯量（可按体重推荐）→ 提醒风格与通知权限
- **可选打赏**：收款码以本地图片展示（主面板底部小字 / 右键菜单 / 设置页通用），完全自愿，零网络请求

## 界面预览

以下截图来自真实运行中的 App（浅色模式，窗口级抓取）。

### 主面板与提醒倒计时

菜单栏点击图标即可展开主面板：饮水进度环、今日数字、各提醒事项的实时倒计时（饮水 / 护眼 / 起身等按 A/B/C 层级着色，每秒同步刷新）、暂停与静默、快捷记录与今日记录。

![饮刻主面板与提醒倒计时](docs/screenshots/popover.png)

### 设置 · 快速开始预设

顶部三套预设一键套用整套配置，其余选项全部为下拉选择，无需手动输入；「高级选项」默认折叠，界面简洁直观。

![设置窗口与快速开始预设](docs/screenshots/settings-quick-start.png)

### 设置 · 12 类健康提醒

A 级全屏强弹窗、B 级引导弹窗（含提肛运动 / 盆底肌）、C 级温和提示分层展示，每类可独立开关、设置间隔与「全屏强弹窗」提醒方式，并以状态胶囊实时展示当前方式（未启用 / 默认提醒 / 全屏强弹窗）；支持一键静默、会议与专注自动抑制。

![健康提醒分类设置](docs/screenshots/settings-wellness.png)

### 深色外观

点击主面板右上角「外观」按钮，可在跟随系统 / 明亮 / 暗黑之间即时切换，所有界面与菜单栏图标同步适配。

![深色外观主面板](docs/screenshots/popover-dark.png)

### 全屏强弹窗

居中卡片式布局：类别徽章 → 52pt 大标题 → 说明 → 96pt 倒计时与解锁进度条 → 主次按钮 → 长按跳过，强制感强但层级清晰、美观大气。

![全屏强弹窗](docs/screenshots/fullscreen-overlay.png)

### 悬浮提醒卡

轻量模式下的桌面悬浮卡：标题、缺口、一键记录与稍后，带自动关闭倒计时，不抢焦点。

![悬浮提醒卡](docs/screenshots/floating-card.png)

### 三步引导

首次启动时引导设置工作时段、目标与杯量、提醒风格，也可一键跳过使用默认值。

![初次设置引导](docs/screenshots/onboarding.png)

## 构建

### 前置条件

- macOS 13.0 Ventura 及以上（Apple Silicon arm64 与 Intel x86_64 通用二进制；不支持 Windows / Linux / iOS）
- Xcode Command Line Tools（`xcode-select --version`）或 Xcode
- Swift 5.9+

### 编译

```bash
# 克隆项目
git clone https://github.com/chenxuejian/sipmoment.git
cd sipmoment

# 编译
swift build
```

> **注意**：Command Line Tools 不支持 SwiftUI 属性包装器（`@State`、`@ObservedObject` 等），项目 UI 层为纯 AppKit 实现（NSView + NSViewController + 手动 Combine 发布），`swift build` 可直接通过。

### 运行

```bash
swift run
```

## 安装

### 从源码构建

```bash
swift build -c release
```

生成的可执行文件位于 `.build/release/SipMoment`。

### 打包为 `.app`

使用项目内置脚本打包（生成 ad-hoc 签名应用包）：

```bash
# 当前架构
bash scripts/build-app.sh release

# 通用二进制（arm64 + x86_64）
bash scripts/build-app.sh release universal
```

产物位于 `dist/SipMoment.app`，可复制到 `/Applications`：

```bash
cp -R dist/SipMoment.app /Applications/
open /Applications/SipMoment.app
```

### 零网络校验

```bash
bash scripts/assert-no-network.sh dist/SipMoment.app
```

该脚本校验六项断言：二进制未链接 CFNetwork/Network.framework、无网络符号、Info.plist 无 ATS、源码无网络 API、Domain 层只依赖 Foundation、无辅助功能/kiosk API。

## 测试

> Command Line Tools 不含 XCTest 框架，`swift test` 无法使用。项目使用轻量自写测试运行器：

```bash
swift build --disable-sandbox
.build/debug/SipMomentTests
```

当前 **474 个用例 / 43 个测试套件全部通过**：

| 套件 | 覆盖范围 | 用例数 |
|------|----------|--------|
| ShortfallGate | 缺口判定 | 9 |
| ExpectedIntakeCalculator | 期望摄入计算 | 15 |
| SnoozePlanner | 稍后提醒 | 5 |
| ReminderState | 提醒状态 | 8 |
| WorkSchedule | 工作时段 | 9 |
| LocalDate | 本地日期 | 9 |
| QuietPolicy | 勿扰策略 | 12 |
| SettingsValidator | 设置校验 | 11 |
| CheckpointGenerator | 检查点生成 | 14 |
| MergePlanner | 合并规划 | 19 |
| ReminderStateMachine | 提醒状态机 | 25 |
| MinuteOfDay | 时刻值对象 | 10 |
| IntakeEntry | 饮水记录 | 8 |
| NotificationCopy | 通知文案 | 9 |
| AppSettings | 应用设置 | 12 |
| PolicyPipeline | 策略管线（Quiet/Gate） | 11 |
| WellnessTask | 扩展任务（护眼/起身/强弹窗参数） | 11 |
| Persistence | SQLite 持久化 / 迁移 / 设置存储 | 24 |
| ExportImport | 导出、导入、备份 | 22 |
| ProgressService | 进度服务 / 提醒状态存储 | 15 |
| NotificationRequestBuilder | 通知载荷构建 / 动作 ID 往返 | 12 |
| ChannelContracts | 通道能力 / 可用性 / WakeupKey / 提示音 | 12 |
| EventBus | 异步事件总线 / 多订阅者广播 | 7 |
| MenuBarBadgeChannel | 菜单栏角标降级通道 | 9 |
| ChannelAvailability | 悬浮卡 / 全屏通道可用性与降级分支 | 13 |
| HealthReminderV2 | 12 类提醒配置 / 强弹窗限流 / 静默与专注抑制 / 向后兼容 | 14 |
| AppPaths | 标准数据目录 / 环境变量覆盖（UI 走查隔离） | 2 |
| ReminderCountdown | 各提醒事项实时倒计时推导 / 终结检查点 / 时间格式化 | 7 |
| AppearanceMode | 外观三模式 / 编解码与向后兼容 / 提肛运动任务配置与文案 | 4 |
| IdleRegression | 空闲 / 锁屏不提前终结未来检查点 | 6 |
| WaterReminderAdjustments | 跨天归零 / 全屏状态一致 / 三档快捷容量 [30,50,100] / 默认 30 分钟与 v3 配置迁移 | 17 |
| OverlayQuickAdd | 全屏三档快捷饮水 / 悬浮卡点击关窗 / 非喝水布局 / 来源检查点动作 | 7 |
| PerTaskStrongPopup | 单条提醒「全屏强弹窗」开关：模型兼容 / 持久化 / 触发路径 / 默认提醒回落 | 8 |
| StrongPopupFairness | 强弹窗全类型公平轮转 / 按任务最小间隔 / 已升级互斥 / 每日上限不循环 / 引擎单次升级 | 6 |
| AppMenu | 退出后台 ⌘Q / 收起到后台 ⌘H、⌘W / 设置 ⌘, / 终止委托不再拦截退出 | 3 |
| ThemeSwitch | 外观切换 / 主题重绘 / 设置面板隔离 | 6 |
| MergeReminder | 融合多提醒：合并窗口 / 上限 / 节流顺延 / 聚合升级 / 逐项终结 | 17 |
| FocusPolicy | 专注优先 v3.0：DND 窗口 / 预设 / 分级路由 / 注意力预算 / reducer 降级 / 专注会话与摘要 | 19 |
| ReminderBatchCenter | 统一处理提醒 v3.1：12 项列表 / 状态与可编辑字段 / 批量选择与修改 / 统一确认 / 取消二次确认 / 保存失败保留草稿 / 保存反馈 | 18 |
| StrongPopupQuota | 强弹窗每日配额 v3.2：正式环境 8 次/日（聚合弹窗按弹窗去重）/ 开发预览测试不计入配额 / 限频规则仍生效 | 8 |
| PopupSpacing | 全局弹窗档期 v3.3：单项弹窗也占档 / 档期内升级顺延 / 候选跨响应窗口保活 / 档期结束合并展示 / 缓冲期后有界 missed | 6 |
| StrongPopupDigest | 统一强弹窗 Digest v3.4：全部已启用项一次弹窗 / 原有标题说明逐字保留 / 每行独立开关与即时过滤 / 开关持久化 / 统一完成排除关闭项 / 管理提醒项入口 / 列表高度自适应 | 10 |
| ReminderStateMachine（v3.5 增补） | 提醒模式：digest 模式超窗提醒集中为一组 / individual 模式合并关闭时只升级触发项 | 2 |
| RecoveryScheduling | 调度恢复：暂停到点自动恢复 / 提前 60 秒预告排期（开/关） | 3 |

> 所有持久化测试均在 `FileManager.default.temporaryDirectory` 下的独立临时目录中运行，不触碰真实用户数据。

## 已知限制

1. **纯 AppKit UI**：UI 层为纯 AppKit 实现（非 SwiftUI），无系统级动画；所有交互、校验、实时刷新均已实现。
2. **测试运行**：Command Line Tools 不含 XCTest 框架，`swift test` 无法使用，使用轻量自写测试运行器（`.build/debug/SipMomentTests`）替代。
3. **多屏全屏模式**：严格模式支持多屏，但仅在单屏场景验证过。
4. **签名**：打包脚本使用 ad-hoc 签名（自用），未做 Developer ID 签名与公证；首次打开如被 Gatekeeper 拦截，在「系统设置 → 隐私与安全性」中点击"仍要打开"。
5. **体重推荐**：按 33 ml/kg 估算，仅为参考、非医疗建议。

## 调试

打包后的应用支持环境变量调试入口（仅用于验证 UI）：

```bash
SIPMOMENT_DEBUG_OPEN=settings   /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=popover    /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=onboarding /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=fullscreen /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=floatingcard /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=donate      /Applications/SipMoment.app/Contents/MacOS/SipMoment
SIPMOMENT_DEBUG_OPEN=batch       /Applications/SipMoment.app/Contents/MacOS/SipMoment   # v3.1 统一处理提醒强弹窗
SIPMOMENT_DEBUG_OPEN=digest      /Applications/SipMoment.app/Contents/MacOS/SipMoment   # v3.4 统一强弹窗 Digest（全量提醒项一次展示）
SIPMOMENT_DEBUG_TAB=0..5        # 配合 settings 选中指定 Tab（0 节奏/1 目标/2 提醒/3 健康提醒/4 数据/5 通用）
SIPMOMENT_DEBUG_APPEARANCE=dark # 强制深色外观验证 Design Tokens（不改系统设置）
SIPMOMENT_DEBUG_SKIP_ONBOARDING=1  # 跳过首次引导
SIPMOMENT_DEBUG_ADVANCED=1      # 默认展开设置页「高级选项」（走查用）
SIPMOMENT_DEBUG_SCROLL_TO_BOTTOM=1 # 设置页滚动到底部，便于核验长列表末尾项（走查用）
SIPMOMENT_DATA_DIR=/tmp/xxx     # 覆盖数据目录，走查时隔离真实记录
SIPMOMENT_DEV_PREVIEW=1          # 显式开发预览：强弹窗测试不计入每日 8 次上限（隔离目录 / SIPMOMENT_DEBUG_* 亦自动视为开发预览）
```

### UI 走查

```bash
bash scripts/ui-snapshot.sh          # 浅色：11 个界面启动存活检查 + 截屏
bash scripts/ui-snapshot.sh --dark   # 深色：同上（含打赏窗口）
bash scripts/ui-snapshot.sh --no-shot # 仅存活检查，不截屏
```

视觉规范与 P0/P1/P2 落地清单见 [`docs/UI-DESIGN-SPEC.md`](docs/UI-DESIGN-SPEC.md)。
界面统一由 `Sources/SipMomentKit/UI/Theme.swift`（Design Tokens）与 `Components.swift`（组件库）驱动，颜色/字号/间距/圆角/动效均走 Token，无业务裸值。

### 界面精简与可读性（v2.2）

- **快速开始预设**：设置页顶部 3 张卡片一键套用整套配置，点击即写入并保存；预设内容见 `SettingsView.swift` 的 `PresetKind.apply(to:)`。
- **零手填配置**：20 类时间/间隔/目标/杯量/提示音等输入统一为 `NSPopUpButton` 预设下拉，工作时段 07:00–22:00 每 30 分钟一档；若已有持久化值不在候选表内则自动追加，避免改变既有行为。
- **自动推算**：杯容量变化时「刻度」按 85% 自动计算；快捷加水统一为 30 / 50 / 100 ml 三档（主面板、全屏强弹窗、悬浮卡文案均为 `+30 ml` / `+50 ml` / `+100 ml`，精确补录使用主面板自定义输入）。
- **高级选项折叠**：`snoozeLimit`、`escalationDelaySeconds`、`strictDailyCap`、`floatingCardSuppressHours`、护眼/起身时长与提前预告收纳在默认收起的「高级选项」中。
- **强弹窗大字阶梯与卡片层级**：`overlayDisplay` 96pt / `overlayTitle` 52pt bold / `overlayDetail` 22pt / `overlayButton` 20pt / `overlayHint` 19pt / `overlayLongPress` 17pt / `overlayBadge` 15pt；新增居中卡片容器（760pt 宽上限、28pt 圆角、近不透明 `overlayCardFill`）、按任务类型匹配的顶部类别徽章（图标 + 文案）、解锁进度条 `OverlayProgressBar`；按钮高度 56pt、长按条 360×60。悬浮卡沿用 `floating*` 阶梯。

### 模块化与主页面倒计时（v2.4）

- **「高级选项」折叠组件**：新增 `SipDisclosureView`（箭头 + 完整标题 + 内容区 + `isHidden` 单一事实源），替代系统 `.roundedDisclosure + .toggle`，修复在 `NSStackView` 中被压缩为「高...」及展开区裁切的问题；展开卡片铺满整行。
- **模块化拆分**：
  - `Settings/`：`SettingsDefinitions.swift`（类型、预设、按钮）、`SettingsTabBuilders.swift`（控件工厂与 6 个 Tab）、`SettingsView.swift`（状态、生命周期、订阅、校验、动作）、`SettingsWindowController.swift`（窗口控制器）
  - `Overlay/`：`OverlayModels.swift`、`OverlayControls.swift`、`OverlayViews.swift`、`OverlayWindowController.swift`
  - `Popover/`：`PopoverView.swift`、`ProgressRingView.swift`、`ReminderCountdownSection.swift`
  - `Services/ReminderCountdownService.swift`：倒计时纯逻辑（供单测）
- **主页面各提醒事项实时倒计时**：`AppModel` 以 1Hz 从 `stateStore.checkpoints` 重算各启用任务的下次触发时间（忽略已终结与过期检查点、剩余秒数向上取整），经 `countdownsPublisher` 推送到 `ReminderCountdownSection`；饮水记录、设置变更、检查点状态变化均同步刷新，每秒准确递减。

### 单条提醒「全屏强弹窗」开关（v2.9）

- **逐条配置**：`TaskReminderConfig.strongPopup` 为每条提醒（12 类）的独立开关，`ReminderSettings.taskConfigs` 是唯一事实源；`strongPopupTaskIDs` 改为由 `taskConfigs` 派生的计算属性（setter 同步回写），旧版 JSON 缺少 `strongPopup` 字段时回落 `false`、仅含 `strongPopupTaskIDs` 时按旧字段恢复，不会重置整组设置。
- **触发路径**：`WellnessTask.policy` 统一读取 `isStrongPopupEnabled(for:)`（总开关 && 单条开关）；B/C 级任务（如提肛运动）开启后同样参与升级，`fullScreenCopy` 使用任务自身标题与说明，确认按钮为「已完成，继续工作」（不记录饮水量）；未开启时只投递默认系统通知 / 悬浮卡，不安排升级唤醒。
- **设置界面**：健康提醒 Tab 每条提醒两行布局——第一行展示图标、名称、层级胶囊、当前提醒方式状态胶囊（未启用 / 默认提醒 / 全屏强弹窗 / 默认提醒（总开关关））与「启用」；第二行提供提醒间隔下拉与「全屏强弹窗」开关（带 tooltip 与无障碍标签）。
- **动作来源**：全屏 / 悬浮卡动作（记录 / 完成 / 稍后 / 跳过）携带来源 `checkpointID`，多任务同时活跃时不会误操作到其他提醒的检查点。

### 强弹窗全类型公平轮转与记录即时响应（v2.10）

- **全类型强弹窗**：`FullScreenBreakView` 按 `request.taskID` 渲染全部 12 类提醒（`overlayBadge(for:)` 类别徽章 + 任务自身文案；喝水走三档容量按钮，非喝水走「已完成，继续工作」）。之前「只弹喝水」的根因在调度层而非渲染层，已修复：
  - **按任务独立最小间隔**：新增 `lastStrongPopupAtByTask: [TaskID: Date]`（`ReminderCoordinator` 从当日 `escalated` 事件按 `task_id` 恢复，`ReduceContext` 注入，`Effect.noteStrictEscalation(taskID:)` 上报来源任务）；全局 `lastStrongPopupAt` 保留为兼容兜底。喝水刚弹过不会再挡住护眼 / 起身 / 提肛。
  - **公平仲裁**：`ReminderStateMachine.escalationWinner` 在多条提醒同时到升级期限时，优先最久未弹过全屏的任务（从未弹过最早），并列按 `mergePriority` 高、再按 ID 稳定排序。
  - **已升级互斥**：已有任一 `.escalated` 状态时不再抢占（保持 `notified`，由响应窗口兜底），避免第二条提醒替换用户正在看的全屏。
  - **升级排期顺延与防风暴**：`evaluate()` 按「升级延迟 + 该任务剩余最小间隔」顺延排期，超出 10 分钟响应窗口则不排；`ReminderEngine` 记录 `escalationAttempted`（checkpoint → notifiedAt），同一次通知最多尝试升级一次，彻底消除达 `strictDailyCap` 后在过期期限上反复重排、把 `reminder_events` 写成千万行的死循环。
- **点击记录即时响应**：`AppModel.log` / `undoLast` 改用轻量 `refreshAfterIntakeChange()`（进度快照、菜单栏、历史、倒计时），不再在同步路径调用 `refreshDiagnostics()`（其 `recent(20)` 在千万行事件表上无索引全表扫描 + 临时排序，实测 3.1 秒）；诊断页打开时会自行刷新。
- **事件表索引（Schema v2）**：`Migrations.currentVersion = 2`，新增 `idx_events_occurred ON reminder_events(occurred_at_utc)`，`recent(limit:)` 变为索引反向扫描（本机实测 0.05–0.14 ms）；`PersistenceTests` 断言 `EXPLAIN QUERY PLAN` 命中索引且无 `TEMP B-TREE`。

### 退出后台与 ⌘Q（v2.11）

- **统一退出入口**：主面板底部新增「退出后台」文字按钮，与 `⌘Q`、菜单栏右键「退出后台」共用 `AppContainer.terminateApplication()` 同一条路径；「收起到后台」保留在主面板、`⌘H`、`⌘W` 与关窗行为中，两者互不混淆。
- **触发条件**：主面板按钮在面板打开时可点击；`⌘Q` 在 SipMoment 处于激活状态时生效（主面板 / 设置窗 / 引导页 / 打赏窗 / 全屏遮罩，全屏倒计时期间同样可强制退出），不注册系统级全局热键；应用仅驻留菜单栏未激活时，使用右键菜单「退出后台」或先打开主面板。
- **交互行为**：点击按钮或按 `⌘Q` 立即退出，无二次确认（数据已同步落库，与 macOS 标准退出习惯一致）；不再把 `⌘Q` 拦截成「收起到后台」。`AppDelegate.applicationShouldTerminate` 统一返回 `.terminateNow`，所有终止来源一致。
- **退出后的状态处理**：退出前幂等执行清理——取消引擎唤醒与事件总线、停止睡眠/空闲与前台监视器、关闭倒计时定时器、关闭全屏遮罩/悬浮卡/设置/引导/打赏窗口与主面板、清理已投递与待投递通知、执行 `PRAGMA wal_checkpoint(TRUNCATE)` 落盘；不修改用户设置与既有记录。进程结束后无菜单栏图标、无后台提醒；下次启动按当日 `reminder_events` 重建状态，不补发、不重复弹全屏，未响应项按响应窗口自然记为 `missed`。
- **主菜单**：`AppMenuBuilder` 抽取主菜单构建：`⌘Q` 退出饮刻、`⌘H` / `⌘W` 收起到后台、`⌘,` 设置；`AppMenuTests` 锁定快捷键与动作绑定。
- **实测验证**：隔离数据目录启动真实实例（`SIPMOMENT_DEBUG_OPEN=popover`）→ 以系统级 `CGEvent` 向其投递 `⌘Q` → 进程退出、仅保留正式实例；退出后 `sipmoment.sqlite-wal` 被截断为 0 字节（数据已并入主库），`PRAGMA integrity_check = ok`、迁移版本 `1,2` 保持完好。

### 融合多提醒与全屏聚合列表（v2.12）

- **合并规则**：`ReminderStateMachine.mergeCandidates` 收集与触发检查点同窗口（`mergeWindowMinutes`，默认 90 分钟）、同为 `notified` 状态、允许强弹窗的候选，按 `mergePriority` 降序 + 时间升序排列、`checkpointID` 去重，取前 `mergeMaxItems`（默认 3）条为一组；`MergeGroup` 升级为 N 项结构（`items` 数组），`primary` / `secondary` 保留为兼容计算属性。窗口外、非强弹窗、`.planned` 状态与 `.escalated`（正在展示）的候选均不参与合并；超量溢出项不丢弃、走独立通道。
- **聚合展示**：升级触发时组内全部检查点置为 `escalated`，只发一个聚合 `FullScreenRequest`（`mergedItems` 非空即聚合模式）；`FullScreenBreakView` 渲染聚合列表（顶部「N 项待办」摘要 + 各条目时间副文案 + 逐项完成状态），主按钮为「全部完成」，逐项回调 `onCompleteAll(ids)` → `AppModel.completeAll` 逐个终结组内检查点。
- **合并节流**：新增 `mergeMinIntervalMinutes`（默认 30 分钟，钳制 10–120），`ReminderStateMachine.mergeIntervalSeconds` / `mergeThrottleRemaining` 计算剩余间隔；`ReminderCoordinator` 记录 `lastMergedPopupAt`，`ReminderEngine.reconcileWakeups` 在合并最小间隔内把升级唤醒顺延到间隔结束（顺延时刻必须仍在响应窗口内，否则本轮不排，等响应窗口自然结束）。
- **设置界面**：健康提醒 Tab「全屏强弹窗（A 级）」组新增三个下拉——合并时间窗口（30/60/90/120 分钟）、单次最多合并（2/3/4/5 条）、合并最小间隔（15/30/45/60 分钟）；`SettingsValidator` 对应三条新校验（窗口 5–180、条数 1–10、间隔 10–120）；旧版 JSON 缺少三个新字段时回落默认值，不重置整组设置。
- **回归测试**：新增 `MergeReminderTests`（15 个用例）覆盖设置层（默认值 / Codable 往返 / 旧 JSON 兼容 / 三条校验）、reducer 层（`mergeCandidates` 窗口 / 上限 / 去重 / 开关 / 同状态判定、升级聚合与「全部完成」逐项终结）、节流层（间隔钳制 / 剩余计算 / 引擎顺延排期），全量 406 个测试通过。

### 专注优先策略（v3.0）

- **策略开关与预设**：`ReminderSettings.focusPolicy`（`FocusPolicySettings`，默认 `enabled = false`，不改变既有用户行为）；预设 `.focusFirst`（专注优先：全屏日上限 3、冷却 60 分钟、通知上限 12、间隔 15 分钟、午间 DND hard、仅饮水可全屏）、`.balanced`（均衡：4 / 45 / 16 / 15，饮水 + 起身可全屏）、`.strictSelf`（严格自律：旧严格模式 + 4 类任务全屏）；任何手动改动把预设置回 `.custom`。旧版 JSON 缺字段时逐项回落默认值。
- **分级路由**：每条任务新增 `deliveryMode`（auto / silent / badge / notification / fullScreen）与 `importance`（1–3）。`ReminderRouter.tier(for:settings:)` 计算投递层级（T0 仅记录、T1 角标、T2 通知、T3 全屏）；策略关闭时退回旧语义。
- **注意力预算**：`AttentionBudget` 记录全屏次数/最近全屏时刻与通知次数/最近通知时刻；`fullScreenDecision` 同时受 `min(strictDailyCap, fullScreenDailyCap)` 与全局冷却约束，`notificationDecision` 受通知日上限与最小间隔约束。reducer 在通知/全屏阶段预算不足时自动降级为菜单栏角标（`deliveryID` 带 `badge-` 前缀，不排升级），并记录 `focusBudget` 事件；升级阶段另叠加 soft DND 拦截（记 `scheduledDND` reason `soft`）。
- **定时免打扰**：`DNDWindow` 按星期集合 + 起止分钟定义，支持跨午夜（左闭右开）。`ScheduledDNDRule` 挂在静默链 `SilenceAll` 之后（priority 1，其余规则顺延），仅 hard 窗口且策略开启时生效，抑制原因 `.scheduledDND`。设置页提供午间 12:00–13:30 一键预设与 hard / soft 模式切换。
- **限时专注会话**：`ReminderSettings` 新增 `focusSessionStartedAt` / `focusSessionUntil`；`ReminderCoordinator.startFocusSession(minutes:)` 写入时段，`ReminderEngine` 排 `WakeupKey.focusEnd` 唤醒，到点触发 `onFocusSessionEnd` → `endFocusSession(sendSummary: true)`：统计期间 `.focusSession` 静默条数，清除持久化会话字段，若条数 > 0 发送「专注结束」摘要通知（`checkpointID = "focus-session"`，不计入通知预算）；专注会话期间 `FocusRule` 返回 `.suppress(.focusSession)`（IDE 白名单命中仍记 `.meetingWhitelist`）。
- **界面**：设置页健康提醒 Tab 新增「专注与免打扰（v3.0）」卡片：策略启用复选框、预设下拉、全屏日上限 / 冷却、通知日上限 / 间隔、默认专注时长、午间 DND 开关与模式下拉，全部带校验 key；主面板专注按钮支持限时专注，专注中显示「退出专注（剩 N 分）」。
- **测试**：新增 `FocusPolicyTests`（19 个用例），覆盖 DND 窗口（普通 / 星期 / 跨午夜）与 `ScheduledDNDRule`、三预设、路由层级与 `allowsFullScreen`、全屏/通知预算、设置默认值 / 往返 / 旧 JSON 兼容 / 校验边界、reducer T0 / 角标 / 通知降级 / 冷却降级 / 日上限降级 / soft & hard DND、引擎 `focusEnd` 唤醒与 `badge-` 不排升级；同步修复测试用 `EngineFakeClock` 线程竞态（NSLock + 到点立即唤醒），全量 427 个测试通过。

### 统一处理提醒强弹窗（v3.1）

- **定位**：一个全屏强弹窗集中展示全部 12 类提醒项（顺序与设置页健康提醒一致），支持统一确认待处理提醒与统一修改设置；**全应用同一时间仅一个实例、完全由用户手动打开**（主面板「提醒倒计时」右上角蓝字「统一处理」，或调试入口 `SIPMOMENT_DEBUG_OPEN=batch`），不按事件逐个弹窗、不打扰事件流。
- **每项展示与编辑**：图标 + 名称 + 状态（`待确认 N 条提醒` / `下次 HH:mm · 还有 N 分钟` / `今日没有更多检查点` / `未启用`；草稿启用性与基线不同时提示 `保存后启用` / `保存后停用`）+「已修改」标记；行内可编辑 启用复选框、间隔（15–240 分钟分档，非档位现有值自动补档）、投递方式（自动 / 静默 / 仅角标 / 通知 / 全屏强弹窗）、重要度（1–3 星）。修改只作用于草稿，不即时落库。
- **批量选择与批量修改**：每行独立复选框 + 表头三态「全选」；批量条 4 个下拉（状态 / 间隔 / 投递方式 / 重要度，默认「保持」）+「应用到已选（N）」。无勾选时提示「请先勾选要批量修改的提醒项」，无批量内容时提示「请先选择要批量修改的内容」，有变化时内联蓝色反馈「已批量修改 N 项：…」，无变化时提示「已选项已是该配置，无需修改」；只改已选行，越界值忽略。
- **统一确认 / 仅保存修改**：`prepareSubmission(confirmPending:)` 生成候选设置与待确认检查点（`notified` / `escalated`）。「仅保存修改」只在有改动时可用；「统一确认」在存在待处理提醒时标题显示「统一确认（N 条待处理）」，提交时先 `completeAll` 标记完成，再保存设置（若校验失败保留草稿并展示红色错误可重试）。投递方式改动同步旧字段：`fullScreen` → `strongPopup = true`，`silent/badge/notification` → `strongPopup = false`，`auto` 不动 `strongPopup`；护眼远眺 / 久坐起身同步旧 `eyeRestEnabled / eyeRestIntervalMinutes / standUpEnabled / standUpIntervalMinutes`。
- **取消与反馈**：无改动取消直接关闭并 toast「已取消修改，提醒设置保持不变」；有未保存改动时切到二次确认态（橙色提示「有 K 项修改尚未保存，确定放弃吗？」+「继续编辑 / 放弃修改」），放弃后不落库。保存成功切到已保存态：绿色内联横幅「已保存 M 项修改：…（超过 3 项截断为 等 M 项）」/「已统一确认 N 条待处理提醒」，同时主面板 toast，2.2 秒后自动关闭；失败保留草稿可重试。
- **实现**：领域层 `Domain/Reminder/ReminderBatchCenter.swift`（`ReminderBatchRow / ReminderBatchEdit / ReminderBatchSubmission / ReminderBatchCenter / ReminderBatchSession / TaskDisplayCatalog`），视图 `Features/Overlay/ReminderBatchView.swift`（`ReminderBatchOverlayView` + 私有行视图），窗口 `OverlayWindowController.presentReminderBatch / dismissReminderBatch`（`ReminderBatchWindow` 支持 Esc 关闭），容器 `AppContainer.presentReminderBatchCenter / applyReminderBatchSubmission`。设置页 `wellnessTaskOrder` / `symbol(for:)` 改为委托领域层 `TaskDisplayCatalog`，避免领域层依赖 UI。
- **测试**：新增 `ReminderBatchCenterTests`（18 个用例），覆盖列表顺序与字段读取、状态文案、间隔补档、批量只影响已选 / 忽略无效值 / 空选择与空修改提示、`describe` 与星级、逐字段变更描述、回写同步 `strongPopup` 与旧字段并通过 `SettingsValidator.validate`、自动模式不回改 `strongPopup`、单选 / 全选 / 取消全选、单行编辑与重置、仅保存 vs 统一确认、取消流程（直接取消 / 二次确认 / 继续编辑 / 放弃）、保存失败保留草稿、成功反馈、保存消息拼接与截断；全量 445 个测试通过。

### 全屏强弹窗每日配额与开发预览豁免（v3.2）

- **正式环境每日上限 8 次**：`ReminderSettings.strictDailyCap`（默认 8，本机 = 8）为每日强弹窗硬配额；达上限后 reducer 不再升级全屏（保持 `notified`、记一条 `strictDailyCap`、降级为普通通知），并按任务最小间隔 / 合并最小间隔 / 公平仲裁继续限频。
- **计数口径修正（聚合弹窗按弹窗去重）**：一次合并弹窗会为组内每个条目各写一条 `escalated` 事件（同一 `occurred_at_utc`），原 `SQLiteReminderEventRepository.strictEscalationCount` 用 `COUNT(*)` 导致 3 项聚合被算成 3 次（今日上午实际 5 次弹窗被记成 10 条、重启恢复后直接 ≥8，11:01 起全天不再弹全屏）。现改为 `COUNT(DISTINCT occurred_at_utc)` 按弹窗计数，与内存 `noteStrictEscalation` 一次弹窗 +1 对齐；`refreshCounters` 同样按时间戳去重恢复。
- **开发预览不计入上限**：`DevPreview`（`Domain/Reminder/StrongPopupQuota.swift`）在 `SIPMOMENT_DEV_PREVIEW=1`、设置 `SIPMOMENT_DATA_DIR` 或任一 `SIPMOMENT_DEBUG_*` 时激活。开发预览下：reducer 跳过 `strictDailyCap` 拦截（`ReduceContext.devPreview`）；`escalated` 事件写 `reason = "devPreview"`；`noteStrictEscalation` 不累加 `strictEscalationsToday / fullScreenPopupsToday`，但仍刷新 `lastStrongPopupAt / lastStrongPopupAtByTask`，按任务最小间隔、合并节流、全局冷却照常生效；`strictEscalationCount`、`refreshCounters`、`ReminderStateStore.stats` 均排除 `devPreview` 行。正式环境（无上述环境变量）完全不受影响。
- **触发逻辑不变**：仍走检查点 → 普通通知 → 升级延迟（`escalationDelaySeconds`）→ 静默链 → 合并 / 公平仲裁 → 全屏强弹窗；没有新增绕过路径。
- **实测（正式实例）**：覆盖安装并重启正式实例后，`strictEscalationCount` 由 10 恢复为 5（上午 5 次弹窗），预留的 3 次额度立即生效；18:00 检查点触发通知，18:01 按既有逻辑弹出合并强弹窗（water + eyeRest + standUp，聚合组只计 1 次，当日计数 5 → 6，3 条 `escalated` 事件 `reason` 为空、无 `devPreview` 标记）。
- **测试**：新增 `StrongPopupQuota` 套件（8 个用例），覆盖 `DevPreview` 环境判定（正式 / 显式开关 / 隔离目录 / 调试变量）、正式环境达上限拦截且第 8 次仍可弹、开发预览达上限仍弹且事件带 `devPreview` 标记不写 `strictDailyCap`、开发预览仍执行按任务最小间隔与合并节流、`strictEscalationCount` 聚合去重与排除 `devPreview`、`stats` 排除 `devPreview`、重启恢复 / 计数（`Coordinator` 开发模式不递增计数但刷新限频时间戳，正式模式 +1）；全量 453 个测试通过，UI 走查 11 场景存活。

### 全局弹窗档期：避免短时间重复强弹窗（v3.3）

- **问题**：v3.2 及之前，`mergeMinIntervalMinutes`（30 分钟节流）只在「合并弹窗」时计时——单项弹窗（如 20 分钟间隔的护眼）不占档，导致单项弹窗后十多分钟又弹下一次；且合并只收「已到升级期限」的候选，相近时间的提醒经常单项弹出。
- **全局弹窗档期**：`Coordinator.presentFullScreen` 改为**任何全屏弹窗（单项或合并）都记录档期时刻**，任意两次全屏强弹窗之间至少间隔「全局弹窗间隔」（`mergeMinIntervalMinutes`，默认 30 分钟，设置页可调 15/30/45/60）。档期内到期的升级由引擎 `reconcileWakeups` 顺延到档期结束，不弹也不丢。
- **档期保活**：等待档期的强弹窗候选不再被响应窗口（10 分钟）判 missed——reducer `responseWindowElapsed` 与引擎排期同步保活，候选保持 `notified` 到档期结束，在下一个档期与其他已通知候选**合并为一次聚合弹窗**展示。保活有界：档期结束 + 120 秒缓冲期内仍未升级（如被每日上限拦下），候选正常判 missed，不永久滞留。
- **设置更名**：原「合并最小间隔」更名为「全局弹窗间隔」，原「最小间隔」更名为「同任务最小间隔」（按任务 20–45 分钟，语义不变）；设置页提示文案同步更新。
- **工作专注场景**：沿用既有能力——主面板「专注 N 分钟」限时会话（期间提醒标记 `focusSession` 并在会话结束发摘要）、设置页「专注时自动抑制（专注会话 / IDE 前台）」「会议 / 演示时自动抑制」、v3.0「专注与免打扰」策略（软免打扰屏蔽全屏保留通知 / 定时免打扰 / 全局注意力预算）。
- **测试**：新增 `PopupSpacing` 套件（6 个用例），覆盖 reducer 保活（档期内强弹窗候选不 missed / 非强弹窗候选正常 missed / 档期已过正常 missed）、引擎单项弹窗占档后另一任务顺延 30 分钟弹出、等待档期候选跨响应窗口保活并在档期结束与已通知候选合并展示、每日上限拦下后缓冲期结束判 missed 不永久滞留；全量 459 个测试通过。

### 统一强弹窗 Digest：所有提醒项一次展示（v3.4）

- **目标**：把「需要提醒的事项」合并到同一个全屏强弹窗里一次性展示，不再逐条弹出打断工作；**原有提醒内容与触发逻辑完全保留**。v3.3 的「全局弹窗档期」仍是触发层约束（任意两次全屏至少间隔默认 30 分钟），v3.4 改造的是「弹窗里装什么」：档期到点后由 `Coordinator.presentFullScreen` 统一注入当前全部已启用提醒项。
- **领域层**：`Domain/Reminder/StrongPopupDigest.swift` 提供 `StrongPopupDigestItem / StrongPopupDigestContent / StrongPopupDigest`。`items(settings:contents:states:checkpoints:)` 按 `TaskDisplayCatalog.order` 顺序只收录 `taskConfigs[taskID].enabled == true` 的项；每项 `headline / detail` 直接来自 `WellnessTask.fullScreenCopy(for:context:)`，逐字沿用原全屏文案（含喝水缺口说明），`needsAction / checkpointID` 由当前 `notified / escalated` 检查点推导。另有 `visibleItems`（运行时开关即时过滤）、`summary`（`共 N 项提醒 · M 项待处理`）、`completionCheckpointIDs`（合并组 + 待处理项去重，排除已关闭项）。
- **请求注入**：`FullScreenRequest` 新增 `digestItems: [StrongPopupDigestItem]`（默认 `[]`，全部既有 init 参数保持兼容）、`isDigest`、`digestSummaryText`、`withDigestItems(_:)`。`ReminderCoordinator.strongPopupDigestItems()` 读取设置/任务/状态/检查点生成内容，`presentFullScreen` 在任何一次全屏展示前调用 `withDigestItems` 富化请求，因此**单项弹窗、合并弹窗、严格模式全屏都会展示同一份 Digest 列表**，无需新增触发路径。
- **界面**：`FullScreenBreakView` 在 Digest 模式改用可滚动的 `NSScrollView` + `DigestRowView` 列表；每行展示图标、名称、原有标题、原有说明、状态与一个独立 `NSButton(checkboxWithTitle:)`「启用」开关；顶部摘要胶囊显示 `digestSummaryText`，底部保留「全部完成 / 稍后 / 长按跳过」，喝水任务继续保留 `+30 / +50 / +100 ml` 三档快捷记录。列表高度随已启用项数量自适应（`130pt × 项数 + 间距`，上限 420pt 后转为滚动），默认 3 项可完整清晰展示不裁切；卡片放宽到 560–620pt、文字以 `.width` 对齐并锚定左右边界，避免长说明被挤成窄条。
- **独立开关与持久化**：关闭某行开关立即隐藏该行、更新摘要、显示橙色反馈「已关闭「X」，不再出现在强弹窗中；可在「管理提醒项」重新启用」，并通过 `OverlayWindowController.Action.toggleStrongPopupItem(TaskID, Bool)` 写入 `taskConfigs[taskID].enabled` → `AppModel.saveSettings` → toast。权威开关就是设置里的「启用」，`strongPopup` 旧字段不动，只决定强弹窗资格；关闭项既不出现在后续 Digest，也不再参与「全部完成」的检查点集合。「管理提醒项」按钮（`.openBatchCenter`）先关闭全屏再打开 v3.1 统一处理中心，可重新启用已关闭的提醒项。
- **调试入口**：`SIPMOMENT_DEBUG_OPEN=digest`（配合 `SIPMOMENT_DATA_DIR`/`SIPMOMENT_DEBUG_SKIP_ONBOARDING=1` 隔离真实数据）。截图见 `artifacts/walkthrough-v3.4/`。
- **测试**：新增 `StrongPopupDigest` 套件（10 个用例），覆盖目录顺序与原文保留、needsAction/checkpointID 推导、关闭项排除与重新启用恢复、`visibleItems/summary`、`completionCheckpointIDs` 去重与排除、`withDigestItems` 逐字保留触发字段、UI 一屏渲染全部项且每行独立开关且布局无歧义、列表高度自适应与 420pt 封顶、关闭行即时移除 + 派发持久化动作 + 统一完成排除、管理提醒项入口；全量 469 个测试通过，零网络校验 ALL PASS，release universal 覆盖安装并真机走查（AX 3 个独立开关 → 关闭护眼后剩 2 个，DB 确认 `eyeRest enabled=False`）。

### 强弹窗视觉重构：Apple 风格打磨（v3.5.1）

- **目标**：在不改变强提醒、必须处理核心语义（倒计时解锁、长按跳过、逐项开关、全部完成）的前提下，把强弹窗视觉对齐 apple.com 官网风格——简洁克制、排版精致、留白充分、圆角与阴影自然、字体层级清晰。
- **组件层**：`Components.swift` 新增两个可复用按钮组件。`SurfaceButton`（primary/secondary 两种样式）自绘胶囊按钮：`wantsUpdateLayer` + `updateLayer` 按悬停态取色，primary 悬停铺品牌色柔光投影（`Shadow.overlayButtonGlow`，alpha 0.25、radius 12、yOffset -2），禁用态 alpha 0.45；`TextActionButton` 无边框品牌色文字按钮，悬停铺 `overlayTextButtonHover` 浅底。两者均支持 0.12s ease-out 悬停渐变，尊重 `Motion.duration()`（reduceMotion 时直接落位）。
- **令牌层**：`Theme.swift` 新增 5 组令牌——次级按钮底色 `overlaySecondaryFill`（0xEDEDF0/0x303034）与描边 `overlaySecondaryStroke`、文字按钮悬停底 `overlayTextButtonHover`、徽章/胶囊内边距（`overlayPillPaddingV/H`、`overlayBadgePaddingV/H`、`overlayBadgeIconSize`）、徽章圆角 `Radius.overlayBadge`、入场动效时长 `Motion.overlayEntrance`（0.30s）与 `Motion.easeOut` 曲线。全部 UI 代码不再出现裸值。
- **动效层**：入场动效收敛为 0.30s ease-out 上浮 20pt（原 0.32s 上浮 16pt）；Digest 行悬停底色/描边 0.12s CABasicAnimation 渐变（`applyLayerColor(_:to:keyPath:animated:)` 显式指定 keyPath，不做猜测）；倒计时锁定期间解锁提示呼吸动效（opacity 1.0→0.55、1.4s autoreverse 无限循环，解锁或离开窗口即停，reduceMotion 跳过）。
- **Digest 行**：状态标签升级为胶囊（`statusPill`：待处理 = 品牌色浅底 + 主色文字，已启用 = 中性底 + 次要文字），仅锚定 textStack 不拉伸全宽；行悬停时底色轻微提亮（品牌色 6%/10% 叠加）+ 描边品牌色 30%/40%。
- **测试红线**：digest 行高公式 `132×项数 + 8×间距 + 8` 封顶 420 不动；按钮标题（「全部完成」「管理提醒项」「+30 ml」等）、tag、accessibilityLabel 前缀「启用 」、摘要文案格式、`hasAmbiguousLayout == false` 全部保留。
- **验证**：全量 474 个测试通过（469 基线 + v3.5 新增 RecoveryScheduling 3 个 + ReminderStateMachine 增补 2 个），零网络校验 ALL PASS，release universal 覆盖安装并真机走查（`SIPMOMENT_DEBUG_OPEN=digest` 隔离目录：3 项 Digest 列表渲染、状态胶囊、悬停高亮、倒计时锁定呼吸提示、解锁后三档 + 全部完成 + 稍后按钮区均正常）。

## 隐私

- **零网络**：应用自身不发送任何网络请求
- **零账号**：无需登录
- **零遥测**：不收集任何使用数据
- **数据位置**：所有数据存储在 `~/Library/Application Support/SipMoment/`（非沙盒，含 `sipmoment.sqlite` 与 `Backups/`）
- **导出/导入**：JSON/CSV 导出完全在本地进行，导入仅合并缺失数据

## 架构

```
SipMoment/
├── Sources/SipMomentKit/
│   ├── App/                    # AppModel, AppContainer
│   ├── Domain/                 # 核心领域逻辑（纯函数，可单测）
│   │   ├── Schedule/           # CheckpointGenerator, WorkSchedule
│   │   ├── Intake/             # ExpectedIntakeCalculator, ShortfallGate
│   │   ├── Reminder/           # ReminderStateMachine, SnoozePlanner, MergePlanner
│   │   ├── Extension/          # QuietRule, WellnessTask, ReminderChannel
│   │   ├── Settings/           # AppSettings, SettingsValidator
│   │   └── Time/               # LocalDate, MinuteOfDay
│   ├── UI/                     # Design Tokens（Theme.swift）+ 组件库（Components.swift）
│   ├── Features/               # UI 层（纯 AppKit）
│   │   ├── MenuBar/            # MenuBarController, ProgressRingRenderer
│   │   ├── Popover/            # PopoverView, ProgressRingView, ReminderCountdownSection
│   │   ├── Settings/           # SettingsView, SettingsDefinitions, SettingsTabBuilders, SettingsWindowController
│   │   ├── History/            # HistoryView
│   │   ├── Diagnostics/        # DiagnosticsView
│   │   ├── Onboarding/         # OnboardingView
│   │   ├── Donate/             # DonateWindowController（本地收款码打赏，零网络）
│   │   └── Overlay/            # OverlayWindowController, OverlayModels, OverlayControls, OverlayViews
│   ├── Services/               # ProgressService, ReminderEngine, ReminderCoordinator, ReminderCountdownService 等
│   └── Infrastructure/         # SQLite 持久化、通知、系统监控、导入导出
├── Tests/SipMomentTests/       # 轻量测试运行器 + 43 个套件（474 用例）
├── Resources/                  # Info.plist, AppIcon.icns, privacy.html, meeting_whitelist.json, donate/（收款码）
├── docs/                       # UI-DESIGN-SPEC.md（界面设计规范）, screenshots/（README 界面截图）
├── scripts/                    # build-app.sh, assert-no-network.sh, ui-snapshot.sh
├── Package.swift
└── README.md
```

## 开发

### 添加新测试

1. 在 `Tests/SipMomentTests/` 新建 `XxxTests.swift`，定义 `enum XxxTests { static var suite: TestSuite { ... } }`
2. 在 `Tests/SipMomentTests/main.swift` 注册：`runner.add(XxxTests.suite)`
3. 运行：

```bash
swift build --disable-sandbox
.build/debug/SipMomentTests
```

### 代码风格

- Swift 5.9+
- 遵循 Google Swift Style Guide
- 所有函数有类型注解
- 无 circular import

## 支持作者

如果饮刻对你有帮助，欢迎自愿扫码请作者喝杯咖啡（完全自愿，不影响任何功能）。应用内也有低调的入口：主面板底部「打赏」小字、菜单栏右键菜单「支持作者…」或设置页「通用 → 支持作者」，收款码随应用打包在本地展示，**不发起任何网络请求**。

> 收款码图上未额外标注静态姓名：可信度请以扫码后**微信 / 支付宝支付确认页**展示的官方收款方昵称与掩码信息为准（静态文字任何人都能 PS，反而不能作为核对依据）。

<p align="center">
  <img src="docs/donate/wechat.jpg" width="240" alt="微信收款码" />
  &nbsp;&nbsp;&nbsp;
  <img src="docs/donate/alipay.jpg" width="240" alt="支付宝收款码" />
</p>

## 许可

[MIT License](LICENSE) · Copyright (c) 2026 chenxuejian
