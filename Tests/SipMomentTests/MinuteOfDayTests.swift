import Foundation
import SipMomentKit

enum MinuteOfDayTests {
    private struct Wrapper: Codable, Equatable {
        let m: MinuteOfDay
    }

    static var suite: TestSuite {
        TestSuite(name: "MinuteOfDay", cases: [
            TestCase(name: "init?(v) 合法边界 0 / 510 / 1439") {
                try expectEqual(MinuteOfDay(0)?.value, 0)
                try expectEqual(MinuteOfDay(510)?.value, 510)
                try expectEqual(MinuteOfDay(1439)?.value, 1439)
            },
            TestCase(name: "init?(v) 非法 -1 / 1440 返回 nil") {
                try expectNil(MinuteOfDay(-1), "-1 应非法")
                try expectNil(MinuteOfDay(1440), "1440 应非法")
                try expectNil(MinuteOfDay(Int.min), "Int.min 应非法")
                try expectNil(MinuteOfDay(Int.max), "Int.max 应非法")
            },
            TestCase(name: "init(clamping:) 负数钳制为 0，超界钳制为 1439") {
                try expectEqual(MinuteOfDay(clamping: -100).value, 0)
                try expectEqual(MinuteOfDay(clamping: -1).value, 0)
                try expectEqual(MinuteOfDay(clamping: 1440).value, 1439)
                try expectEqual(MinuteOfDay(clamping: 99999).value, 1439)
                try expectEqual(MinuteOfDay(clamping: 510).value, 510)
            },
            TestCase(name: "hour / minute 拆分（510 → 8:30）") {
                let m = try expectNotNil(MinuteOfDay(510))
                try expectEqual(m.hour, 8)
                try expectEqual(m.minute, 30)
                let last = try expectNotNil(MinuteOfDay(1439))
                try expectEqual(last.hour, 23)
                try expectEqual(last.minute, 59)
                let zero = try expectNotNil(MinuteOfDay(0))
                try expectEqual(zero.hour, 0)
                try expectEqual(zero.minute, 0)
            },
            TestCase(name: "hhmm 补零格式化（08:05 / 00:00 / 23:59）") {
                try expectEqual(MinuteOfDay(485)?.hhmm, "08:05")
                try expectEqual(MinuteOfDay(0)?.hhmm, "00:00")
                try expectEqual(MinuteOfDay(510)?.hhmm, "08:30")
                try expectEqual(MinuteOfDay(1439)?.hhmm, "23:59")
            },
            TestCase(name: "init?(hhmm:) 正常解析 08:30 / 23:59 / 00:00") {
                try expectEqual(MinuteOfDay(hhmm: "08:30")?.value, 510)
                try expectEqual(MinuteOfDay(hhmm: "23:59")?.value, 1439)
                try expectEqual(MinuteOfDay(hhmm: "00:00")?.value, 0)
                try expectEqual(MinuteOfDay(hhmm: "13:30")?.value, 810)
            },
            TestCase(name: "init?(hhmm:) 非法输入返回 nil（分钟段按实现不单独校验）") {
                try expectNil(MinuteOfDay(hhmm: "abc"), "非数字应非法")
                try expectNil(MinuteOfDay(hhmm: "08"), "缺少分钟段应非法")
                try expectNil(MinuteOfDay(hhmm: "24:00"), "24:00 超出范围应非法")
                try expectNil(MinuteOfDay(hhmm: ""), "空串应非法")
                try expectNil(MinuteOfDay(hhmm: "08:30:00"), "三段应非法")
                // 实现只按 h * 60 + m 计算，不单独校验分钟段范围："12:60" 会被归一化为 13:00
                try expectEqual(MinuteOfDay(hhmm: "12:60")?.value, 780, "12:60 按实现归一化为 780")
            },
            TestCase(name: "Comparable 比较") {
                let a = try expectNotNil(MinuteOfDay(510))
                let b = try expectNotNil(MinuteOfDay(810))
                let c = try expectNotNil(MinuteOfDay(510))
                try expect(a < b, "510 应小于 810")
                try expect(!(b < a), "810 不应小于 510")
                try expect(!(a < c), "相等不应小于")
                try expectEqual([b, a, c].sorted(), [a, c, b], "排序应按数值升序")
            },
            TestCase(name: "Codable roundtrip 相等") {
                let original = try expectNotNil(MinuteOfDay(510))
                let data = try JSONEncoder().encode(Wrapper(m: original))
                let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
                try expectEqual(decoded.m, original)
                let json = String(data: data, encoding: .utf8) ?? ""
                try expectEqual(json, "{\"m\":510}", "应编码为单个整数")
            },
            TestCase(name: "解码非法值 1440 抛错") {
                let data = Data("{\"m\":1440}".utf8)
                do {
                    _ = try JSONDecoder().decode(Wrapper.self, from: data)
                    throw TestError.assertionFailed("解码 1440 应抛错")
                } catch is DecodingError {
                    // 预期
                } catch let error as TestError {
                    throw error
                } catch {
                    throw TestError.assertionFailed("应为 DecodingError，实际 \(error)")
                }
            }
        ])
    }
}
