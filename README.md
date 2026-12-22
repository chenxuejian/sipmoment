# SipMoment 饮刻

一款 macOS 菜单栏饮水提醒应用。零网络、零账号、零遥测——所有数据只存在本地。

## 功能

- **菜单栏进度环**：实时显示今日饮水进度与百分比
- **Popover 面板**：记录饮水、查看倒计时、快捷按钮
- **智能提醒**：7 状态提醒机��（planned → preNotice → notified → escalated → snoozed → completed/skipped/missed）
- **进度门控**：缺口 < max(150 ml, 8% × 目标) 时不提醒
- **午休静默**：午休期间不生成检查点，进度保持上午段累计
- **稍后提醒**：自定义稍后时间与次数上限
- **数据导出/导入**：JSON / CSV 格式，按日期合并，幂等
- **严格模式**（可选）：全屏提醒 10 秒，可按长按退出
- **护眼 / 起身提醒**（P1，默认关闭）

## 构建

### 前置条件

- macOS 13+
- Xcode Command Line Tools（`xcode-select --version`）
- Swift 5.9+

### 编译

```bash
# 克隆项目
git clone https://github.com/chenxuejian/sipmoment.git
cd sipmoment

# 编译
swift build
```

> **注意**：Command Line Tools 不支持 SwiftUI 属性包装器（`@State`、`@ObservedObject` 等），项目已将 UI 层转换为纯 AppKit 实现以确保 `swift build` 通过。完整 SwiftUI 版本需要使用 Xcode IDE 编译。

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
bash scripts/build-app.sh release
```

产物位于 `dist/SipMoment.app`。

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

测试覆盖以下核心模块：

| 模块 | 测试数 |
|------|--------|
| CheckpointGenerator | 12 |
| ExpectedIntakeCalculator | 10 |
| ShortfallGate | 10 |
| ReminderStateMachine | 7 |
| SnoozePlanner | 6 |
| MergePlanner | 12 |

## 已知限制

1. **Command Line Tools 不支持 SwiftUI**：UI 层已转换为纯 AppKit（NSView + NSViewController），所有 SwiftUI 宏（`@State`、`@ObservedObject`、`@Published`、`@FocusState`）已替换为手动 Combine 发布。`swift build` 可以编译通过，但部分 SwiftUI 动画和响应式行为未实现。

2. **Popover 面板**：原始 SwiftUI 版本已替换为纯 AppKit stub 实现。进度环、快捷按钮、自定义输入等功能以静态 UI 呈现。

3. **设置窗口**：原始 SwiftUI TabView 已替换为 NSTabView + NSTabViewItem，各标签页内容为 stub。

4. **引导向导**：原始 SwiftUI 三步引导已替换为纯 AppKit 占位视图。

5. **悬浮卡 / 全屏严格模式**：原始 SwiftUI 视图已替换为纯 AppKit NSView。倒计时逻辑和动作按钮功能正常，但视觉样式简化。

6. **测试运行**：Command Line Tools 不含 XCTest 框架，`swift test` 无法使用。项目使用轻量自写测试运行器（`.build/debug/SipMomentTests`）替代。

7. **多屏全屏模式**：全屏严格模式支持多屏，但仅测试了单屏场景。

## 隐私

- **零网络**：应用自身不发送任何网络请求
- **零账号**：无需登录
- **零遥测**：不收集任何使用数据
- **数据位置**：所有数据存储在 `~/Library/Containers/com.sipmoment.SipMoment/Data/Library/Application Support/`
- **导出/导入**：JSON/CSV 导出完全在本地进行，导入仅合并缺失数据

## 架构

```
SipMoment/
├── Sources/SipMomentKit/
│   ├── App/                    # AppModel, AppContainer
│   ├── Domain/                 # 核心领域逻辑
│   │   ├── Schedule/           # CheckpointGenerator
│   │   ├── Intake/             # ExpectedIntakeCalculator, ShortfallGate
│   │   └── Reminder/           # ReminderStateMachine, SnoozePlanner, MergePlanner
│   ├── Features/               # UI 层
│   │   ├── MenuBar/            # MenuBarController, PopoverController
│   │   ├── Popover/            # PopoverView (AppKit)
│   │   ├── Settings/           # SettingsView (AppKit)
│   │   ├── History/            # HistoryView (AppKit)
│   │   ├── Diagnostics/        # DiagnosticsView (AppKit)
│   │   ├── Onboarding/         # OnboardingView (AppKit)
│   │   └── Overlay/            # OverlayWindowController, OverlayViews (AppKit)
│   ├── Services/               # 持久化、通知、后台服务
│   └── Infrastructure/         # 数据库、文件存储
├── Tests/SipMomentTests/       # 单元测试
├── Package.swift
└── README.md
```

## 开发

### 添加新测试

```bash
swift test
```

### 代码风格

- Swift 5.9+
- 遵循 Google Swift Style Guide
- 所有函数有类型注解
- 无 circular import

## 许可

MIT License
