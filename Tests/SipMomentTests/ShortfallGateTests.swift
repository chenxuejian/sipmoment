import Foundation
import SipMomentKit

enum ShortfallGateTests {
    static var suite: TestSuite {
        TestSuite(name: "ShortfallGate", cases: [
            TestCase(name: "threshold - 默认目标 2000ml 应为 160") {
                let result = ShortfallGate.threshold(goalMl: 2000)
                try expectEqual(result, 160, "2000 * 0.08 = 160")
            },
            TestCase(name: "threshold - 小目标 1000ml 应为 150（floor）") {
                let result = ShortfallGate.threshold(goalMl: 1000)
                try expectEqual(result, 150, "1000 * 0.08 = 80，但 floor 是 150")
            },
            TestCase(name: "threshold - 大目标 5000ml 应为 400") {
                let result = ShortfallGate.threshold(goalMl: 5000)
                try expectEqual(result, 400, "5000 * 0.08 = 400")
            },
            TestCase(name: "threshold - 边界 1875ml 应为 150") {
                let result = ShortfallGate.threshold(goalMl: 1875)
                try expectEqual(result, 150, "1875 * 0.08 = 150，刚好等于 floor")
            },
            TestCase(name: "threshold - 边界 1876ml 应为 151") {
                let result = ShortfallGate.threshold(goalMl: 1876)
                try expectEqual(result, 151, "1876 * 0.08 = 150.08，向上取整 151")
            },
            TestCase(name: "evaluate - 缺口大于阈值应 proceed") {
                let result = ShortfallGate.evaluate(shortfallMl: 200, goalMl: 2000)
                try expect(result == .proceed, "200 >= 160 应 proceed")
            },
            TestCase(name: "evaluate - 缺口等于阈值应 proceed") {
                let result = ShortfallGate.evaluate(shortfallMl: 160, goalMl: 2000)
                try expect(result == .proceed, "160 >= 160 应 proceed（严格 ≥）")
            },
            TestCase(name: "evaluate - 缺口小于阈值应 suppressed") {
                let result = ShortfallGate.evaluate(shortfallMl: 159, goalMl: 2000)
                try expect(result == .suppressed, "159 < 160 应 suppressed")
            },
            TestCase(name: "evaluate - 零缺口应 suppressed") {
                let result = ShortfallGate.evaluate(shortfallMl: 0, goalMl: 2000)
                try expect(result == .suppressed, "0 < 160 应 suppressed")
            }
        ])
    }
}