import Foundation

// MARK: - 轻量测试运行器（替代 XCTest，Command Line Tools 无 XCTest 框架）

enum TestResult {
    case passed
    case failed(String)
}

struct TestCase {
    let name: String
    let run: () throws -> Void
}

struct TestSuite {
    let name: String
    let cases: [TestCase]
}

final class TestRunner {
    private var suites: [TestSuite] = []
    private var passedCount = 0
    private var failedCount = 0
    private var failures: [(suite: String, case: String, message: String)] = []

    func add(_ suite: TestSuite) {
        suites.append(suite)
    }

    func run() -> Bool {
        print("========================================")
        print(" SipMoment 域逻辑测试（轻量运行器）")
        print("========================================")
        print("")

        // 可选过滤：SIP_TEST_FILTER=MergeReminder 只跑名称包含该子串的套件（本地调试用）
        let filter = ProcessInfo.processInfo.environment["SIP_TEST_FILTER"]
        for suite in suites {
            if let filter = filter, !filter.isEmpty, !suite.name.localizedCaseInsensitiveContains(filter) {
                continue
            }
            print("▶ \(suite.name)")
            for testCase in suite.cases {
                do {
                    try testCase.run()
                    passedCount += 1
                    print("  ✓ \(testCase.name)")
                } catch {
                    failedCount += 1
                    let message = "\(error)"
                    failures.append((suite.name, testCase.name, message))
                    print("  ✗ \(testCase.name)")
                    print("    → \(message)")
                }
            }
            print("")
        }

        print("========================================")
        print(" 结果：\(passedCount) 通过 / \(failedCount) 失败")
        print("========================================")

        if !failures.isEmpty {
            print("")
            print("失败详情：")
            for (suite, name, message) in failures {
                print("  [\(suite)] \(name)")
                print("    \(message)")
            }
        }

        return failedCount == 0
    }
}

// MARK: - 断言

enum TestError: Error, CustomStringConvertible {
    case assertionFailed(String)

    var description: String {
        switch self {
        case .assertionFailed(let message): return message
        }
    }
}

func expect(_ condition: Bool, _ message: String = "断言失败") throws {
    if !condition {
        throw TestError.assertionFailed(message)
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "值不相等") throws {
    if actual != expected {
        throw TestError.assertionFailed("\(message)：期望 \(expected)，实际 \(actual)")
    }
}

func expectNotEqual<T: Equatable>(_ actual: T, _ unexpected: T, _ message: String = "值不应相等") throws {
    if actual == unexpected {
        throw TestError.assertionFailed("\(message)：两者都等于 \(unexpected)")
    }
}

func expectNil<T>(_ value: T?, _ message: String = "应为 nil") throws {
    if value != nil {
        throw TestError.assertionFailed("\(message)：实际 \(value!)")
    }
}

func expectNotNil<T>(_ value: T?, _ message: String = "不应为 nil") throws -> T {
    guard let unwrapped = value else {
        throw TestError.assertionFailed(message)
    }
    return unwrapped
}