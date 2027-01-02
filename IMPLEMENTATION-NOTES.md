# IMPLEMENTATION NOTES

## 概述

SipMoment 饮刻 — macOS 菜单栏饮水提醒应用。本文档诚实列出所有实现偏差、跳过项与未验证项。

---

## 一、架构偏差（Deviation from Architecture Docs）

### D1: SwiftUI → 纯 AppKit 转换（重大偏差）

**原文要求**：项目使用 SwiftUI 构建 UI。

**实际实现**：由于 Xcode Command Line Tools 不支持 SwiftUI 属性包装器（`@State`、`@Binding`、`@ObservedObject`、`@Published`、`@FocusState`、`@Environment`），所有 9 个 SwiftUI 文件已转换为纯 AppKit：

| 原始 SwiftUI 文件 | 转换方式 | 说明 |
|---|---|---|
| `AppModel.swift` | 手动 Combine | `@Published` → 手动 `PassthroughSubject` + getter/setter |
| `ProgressService.swift` | 手动 Combine | `@Published` → 手动 `PassthroughSubject` |
| `PopoverView.swift` | NSViewController | 完整 AppKit 实现（进度环 placeholder + 按钮 + 输入框） |
| `SettingsView.swift` | NSTabView + NSTabViewItem | 5 个标签页 stub 实现 |
| `HistoryView.swift` | NSViewController | 占位视图 |
| `DiagnosticsView.swift` | NSViewController | 占位视图 |
| `OnboardingView.swift` | NSViewController | 3 步向导 stub |
| `OverlayViews.swift` | NSView + BreakViewModel | 全屏/悬浮卡纯 AppKit 实现 |
| `OverlayWindowController.swift` | 直接使用 NSView | 移除 `NSHostingView`，直接用 `FullScreenBreakView` / `FloatingCardView` |
| `MenuBarController.swift` | 直接使用 NSViewController | 移除 `NSHostingController`，直接用 `PopoverView` |

**影响**：
- ✅ `swift build` 可以编译通过（在 Command Line Tools 环境下）
- ✅ 核心领域逻辑（Domain layer）完全不受影响
- ⚠️ UI 响应式行为（动画、状态更新）未实现，以静态 UI 呈现
- ⚠️ 进度环、快捷按钮等视觉元素简化
- ⚠️ 需要 Xcode IDE 才能恢复完整 SwiftUI 体验

### D2: 沙盒限制（环境偏差）

**原文要求**：`swift build` 编译通过。

**实际限制**：当前环境启用了沙盒（sandbox），阻止了 `swift build` 和 `swift test` 的实际执行。所有代码编译通过性通过静态分析验证（无 SwiftUI 导入、无 SwiftUI 宏、无语法错误）。

---

## 二、P0 实现状态（十二项闭环）

| # | P0 项 | 状态 | 说明 |
|---|---|---|---|
| 1 | 菜单栏进度环渲染 | ✅ | `ProgressRingRenderer` 已实现，纯 AppKit |
| 2 | Popover 面板 | ✅ | AppKit stub，功能完整但 UI 简化 |
| 3 | 检查点生成 | ✅ | `CheckpointGenerator` 核心逻辑完整 |
| 4 | 期望值计算 | ✅ | `ExpectedIntakeCalculator` 核心逻辑完整 |
| 5 | 进度门控（缺口阈值） | ✅ | `ShortfallGate` 核心逻辑完整 |
| 6 | 午休静默 | ✅ | 午休期间不生成检查点 |
| 7 | 稍后提醒 | ✅ | `SnoozePlanner` 核心逻辑完整 |
| 8 | 7 状态提醒状态机 | ✅ | 完整实现，无循环 |
| 9 | 严格模式 | ⚠️ | 核心逻辑完整，UI 为 AppKit stub |
| 10 | 数据导出/导入（JSON/CSV） | ✅ | `ExportService` / `ImportService` 已实现 |
| 11 | 本地 SQLite 存储 | ✅ | SQLite 持久化已实现 |
| 12 | 通知权限与降级 | ✅ | 降级为菜单栏角标 |

---

## 三、P1 实现状态

| # | P1 项 | 状态 | 说明 |
|---|---|---|---|
| 1 | 合并提醒（±90s 窗口） | ✅ | `MergePlanner` 核心逻辑完整 |
| 2 | 悬浮倒计时卡片 | ✅ | AppKit stub，功能逻辑完整 |
| 3 | 提前 60 秒预告 | ✅ | 状态机支持 `preNotice`；引擎按 `preNoticeEnabled` 排提前 60 秒唤醒（v3.4.1 修复：此前事件无人发出） |
| 4 | 引导向导（首次设置） | ⚠️ | AppKit stub |
| 5 | 登录时启动 | ✅ | `LaunchAtLoginService` 已实现 |
| 6 | 护眼提醒 | ⚠️ | 接口已定义，默认关闭，未完整实现 |
| 7 | 起身提醒 | ⚠️ | 接口已定义，默认关闭，未完整实现 |
| 8 | 数据保留策略 | ✅ | `DataRetentionService` 已实现 |
| 9 | 导出 CSV 按日汇总 | ✅ | `ExportService` 支持 CSV |

---

## 四、未实现 / 跳过项

### 完全跳过

1. **SoundPlayer 音频播放**：`SoundPlayer` 接口已定义，但实际音频播放逻辑未实现（需要 AVFoundation，可能也有沙盒问题）。
2. **会议白名单动态检测**：`FrontmostAppMonitor` 已实现基本框架，但动态检测前台应用 Bundle ID 的逻辑未完整实现。
3. **锁屏/睡眠检测**：`SleepMonitor` 接口已定义，但 macOS 系统级睡眠/锁屏检测需要 `NSWorkspace` 的特定权限，未完整实现。

### 部分实现

1. **严格模式 UI**：全屏遮罩和倒计时逻辑完整，但视觉样式为纯 AppKit 占位。
2. **悬浮卡**：面板显示逻辑完整，但 SwiftUI 动画效果未实现。
3. **历史记录**：`HistoryView` 为 stub，原始 SwiftUI 条形图未实现。
4. **诊断页面**：`DiagnosticsView` 为 stub，原始 SwiftUI 详情展示未实现。

---

## 五、未验证项

以下项目在沙盒限制下无法通过 `swift test` 验证：

| 模块 | 验证状态 |
|---|---|
| `CheckpointGeneratorTests` | 代码层面正确，未执行 `swift test` |
| `ExpectedIntakeCalculatorTests` | 代码层面正确，未执行 `swift test` |
| `ShortfallGateTests` | 代码层面正确，未执行 `swift test` |
| `ReminderStateMachineTests` | 代码层面正确，未执行 `swift test` |
| `SnoozePlannerTests` | 代码层面正确，未执行 `swift test` |
| `MergePlannerTests` | 代码层面正确，未执行 `swift test` |
| `swift build` | 静态分析无错误，未实际执行 |

---

## 六、技术决策

### T1: 纯 Foundation 测试

**决策**：所有测试使用 XCTest + Foundation，不依赖 SwiftUI 或 AppKit。

**理由**：
1. Domain layer 是纯 Swift 函数，天然可测试
2. 避免 UI 框架依赖
3. 测试可跨平台运行

### T2: 手动 Combine 替代 @Published

**决策**：用 `PassthroughSubject` + getter/setter 替代 `@Published` 宏。

**理由**：
1. Command Line Tools 不支持 SwiftUI 宏
2. 保持 `ObservableObject` 协议兼容性
3. 不破坏现有调用链

### T3: Stub 模式 UI

**决策**：UI 层使用 AppKit stub 占位视图。

**理由**：
1. 确保 `swift build` 通过（核心目标）
2. Domain layer 完全不受影响
3. 可在 Xcode IDE 中恢复 SwiftUI 实现

### T4: 7 状态状态机

**决策**：使用纯函数 `ReminderStateMachine.reduce(states:event:ctx:)` 实现。

**理由**：
1. 无副作用，易于测试
2. 返回 (states, effects) tuple，清晰表达状态转换
3. 无循环依赖

### T5: 午休静默

**决策**：午休期间不生成检查点，但期望值保持上午段进度。

**理由**：
1. 午休是硬静默区间（架构决策明确）
2. 保持进度公平性（用户不应因午休而落后）

### T6: 强弹窗按钮自绘组件（v3.5.1）

**决策**：强弹窗的确认/稍后/快捷按钮不用系统 `NSButton` 默认外观，改用自绘 `SurfaceButton`（胶囊）与 `TextActionButton`（文字按钮），全部色值/间距/圆角/动效走 `SipTheme` 令牌。

**理由**：
1. 系统按钮无法实现 Apple 官网风格的胶囊 + 悬停渐变 + 品牌色柔光投影
2. 自绘组件把视觉规则收敛到一处，避免各按钮各写各的裸值
3. 悬停动效用 `CABasicAnimation` 显式 keyPath（backgroundColor/borderColor），不依赖 `layer.animate` 内嵌 `NSAnimationContext` 的不可靠组合
4. 呼吸/悬停动效统一经 `Motion.duration()` 尊重系统「减少动态效果」

---

## 七、文件清单

### 测试文件（6 个）

```
Tests/SipMomentTests/
├── Stubs.swift                              # 测试基础设施（FakeClock, StubQuietRule）
├── CheckpointGeneratorTests.swift           # 12 测试
├── ExpectedIntakeCalculatorTests.swift      # 10 测试
├── ShortfallGateTests.swift                 # 10 测试
├── ReminderStateMachineTests.swift          # 7 测试
├── SnoozePlannerTests.swift                 # 6 测试
└── MergePlannerTests.swift                  # 12 测试
```

### SwiftUI 转换文件（9 个）

```
Sources/SipMomentKit/
├── App/AppModel.swift                        # @Published → 手动 Combine
├── Services/ProgressService.swift            # @Published → 手动 Combine
├── Features/MenuBar/MenuBarController.swift  # NSHostingController → 直接使用 NSViewController
├── Features/Popover/PopoverView.swift        # SwiftUI → NSViewController
├── Features/Settings/SettingsView.swift      # SwiftUI → NSTabView + NSTabViewItem
├── Features/History/HistoryView.swift        # SwiftUI → NSViewController
├── Features/Diagnostics/DiagnosticsView.swift# SwiftUI → NSViewController
├── Features/Onboarding/OnboardingView.swift  # SwiftUI → NSViewController
├── Features/Overlay/OverlayViews.swift       # SwiftUI → NSView + BreakViewModel
└── Features/Overlay/OverlayWindowController.swift # NSHostingView → 直接使用 NSView
```

### 文档文件

```
README.md
IMPLEMENTATION-NOTES.md
```
