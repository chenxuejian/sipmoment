import Foundation

// 轻量测试运行器（替代 XCTest，Command Line Tools 无 XCTest 框架）
// 测试套件定义见各测试文件，这里只负责运行

let runner = TestRunner()

// 注册测试套件（由工程师填充）
runner.add(CheckpointGeneratorTests.suite)
runner.add(MergePlannerTests.suite)
runner.add(ExpectedIntakeCalculatorTests.suite)
runner.add(ShortfallGateTests.suite)
runner.add(SnoozePlannerTests.suite)
runner.add(ReminderStateTests.suite)
runner.add(WorkScheduleTests.suite)
runner.add(LocalDateTests.suite)
runner.add(QuietPolicyTests.suite)
runner.add(SettingsValidatorTests.suite)
runner.add(ReminderStateMachineTests.suite)

runner.add(MinuteOfDayTests.suite)
runner.add(IntakeEntryTests.suite)
runner.add(NotificationCopyTests.suite)
runner.add(AppSettingsTests.suite)
runner.add(PolicyPipelineTests.suite)
runner.add(WellnessTaskTests.suite)
runner.add(PersistenceTests.suite)
runner.add(ExportImportTests.suite)
runner.add(ProgressServiceTests.suite)
runner.add(NotificationRequestBuilderTests.suite)
runner.add(ChannelContractsTests.suite)
runner.add(EventBusTests.suite)
runner.add(MenuBarBadgeChannelTests.suite)
runner.add(ChannelAvailabilityTests.suite)
runner.add(HealthReminderV2Tests.suite)
runner.add(AppPathsTests.suite)
runner.add(ReminderCountdownTests.suite)
runner.add(AppearanceModeTests.suite)
runner.add(IdleRegressionTests.suite)
runner.add(WaterReminderAdjustmentsTests.suite)
runner.add(OverlayQuickAddTests.suite)
runner.add(PerTaskStrongPopupTests.suite)
runner.add(StrongPopupFairnessTests.suite)
runner.add(AppMenuTests.suite)
runner.add(ThemeSwitchTests.suite)
runner.add(MergeReminderTests.suite)

let success = runner.run()
exit(success ? 0 : 1)