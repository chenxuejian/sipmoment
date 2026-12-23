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

let success = runner.run()
exit(success ? 0 : 1)