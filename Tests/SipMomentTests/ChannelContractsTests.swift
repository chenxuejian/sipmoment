import Foundation
import SipMomentKit

enum ChannelContractsTests {
    static var suite: TestSuite {
        TestSuite(name: "ChannelContracts", cases: [
            TestCase(name: "ChannelCapabilities 各位独立：rawValue 与 contains") {
                let all: [(ChannelCapabilities, Int, String)] = [
                    (.sound, 1, "sound"),
                    (.actions, 2, "actions"),
                    (.fullscreen, 4, "fullscreen"),
                    (.nonActivating, 8, "nonActivating"),
                    (.requiresAuthorization, 16, "requiresAuthorization"),
                    (.badge, 32, "badge")
                ]
                for (cap, raw, name) in all {
                    try expectEqual(cap.rawValue, raw, "\(name) 的 rawValue 应为 \(raw)")
                    try expect(cap.contains(cap), "\(name) 应包含自身")
                    for (other, _, otherName) in all where otherName != name {
                        try expect(!cap.contains(other), "\(name) 不应包含 \(otherName)")
                    }
                }
            },
            TestCase(name: "组合能力：union 后 contains 全部，交集为空") {
                let combo = ChannelCapabilities.sound
                    .union(.actions)
                    .union(.requiresAuthorization)
                try expectEqual(combo.rawValue, 1 | 2 | 16, "union 后 rawValue 应为各位或")
                try expect(combo.contains(.sound))
                try expect(combo.contains(.actions))
                try expect(combo.contains(.requiresAuthorization))
                try expect(!combo.contains(.fullscreen))
                try expect(!combo.contains(.nonActivating))
                try expect(!combo.contains(.badge))

                let disjoint = ChannelCapabilities.fullscreen.union(.badge)
                try expectEqual(combo.intersection(disjoint).rawValue, 0,
                                "两组能力交集应为空")
                try expect(!combo.contains(.fullscreen) && !combo.contains(.badge))
            },
            TestCase(name: "ChannelCapabilities rawValue 往返构造与空集合") {
                let empty = ChannelCapabilities(rawValue: 0)
                try expectEqual(empty.rawValue, 0)
                try expect(empty.isEmpty, "rawValue=0 应为空集合")

                let combined = ChannelCapabilities(rawValue: 63)
                let allBits = ChannelCapabilities.sound
                    .union(.actions)
                    .union(.fullscreen)
                    .union(.nonActivating)
                    .union(.requiresAuthorization)
                    .union(.badge)
                try expectEqual(combined, allBits, "rawValue=63 应等于全部 6 位并集")
            },
            TestCase(name: "ChannelAvailability.isAvailable：available=true，其余=false") {
                try expect(ChannelAvailability.available.isAvailable, "available 应为 true")
                try expect(!ChannelAvailability.needsAuthorization.isAvailable,
                           "needsAuthorization 应为 false")
                try expect(!ChannelAvailability.unavailable("未安装").isAvailable,
                           "unavailable 应为 false")
                try expectEqual(ChannelAvailability.available, .available)
                try expectNotEqual(ChannelAvailability.unavailable("a"),
                                   .unavailable("b"), "原因不同应不等")
            },
            TestCase(name: "DeliveryOutcome 相等性：presented/suppressed/failed 各 case 比较") {
                try expectEqual(DeliveryOutcome.presented("d1"), .presented("d1"))
                try expectNotEqual(DeliveryOutcome.presented("d1"), .presented("d2"))
                try expectEqual(DeliveryOutcome.suppressed("quiet"), .suppressed("quiet"))
                try expectNotEqual(DeliveryOutcome.suppressed("quiet"), .suppressed("busy"))
                try expectEqual(DeliveryOutcome.failed("no sound"), .failed("no sound"))
                try expectNotEqual(DeliveryOutcome.failed("a"), .failed("b"))
            },
            TestCase(name: "DeliveryOutcome 不同 case 互不相等") {
                try expectNotEqual(DeliveryOutcome.presented("x"), .suppressed("x"))
                try expectNotEqual(DeliveryOutcome.presented("x"), .failed("x"))
                try expectNotEqual(DeliveryOutcome.suppressed("x"), .failed("x"))
            },
            TestCase(name: "WakeupKey 各方法生成正确字符串") {
                try expectEqual(WakeupKey.checkpoint("x"), "cp:x", "checkpoint 前缀")
                try expectEqual(WakeupKey.snooze("x"), "snooze:x", "snooze 前缀")
                try expectEqual(WakeupKey.window("x"), "window:x", "window 前缀")
                try expectEqual(WakeupKey.escalate("x"), "escalate:x", "escalate 前缀")
                try expectEqual(WakeupKey.dayRollover, "dayRollover", "dayRollover 常量")
                try expectEqual(WakeupKey.idleTick, "idleTick", "idleTick 常量")
            },
            TestCase(name: "WakeupKey 不同前缀互不相等") {
                let keys = [
                    WakeupKey.checkpoint("same-id"),
                    WakeupKey.snooze("same-id"),
                    WakeupKey.window("same-id"),
                    WakeupKey.escalate("same-id")
                ]
                try expectEqual(Set(keys).count, 4, "同一 id 的 4 种 key 应互不相同")
                try expectNotEqual(keys[0], keys[1])
                try expectNotEqual(keys[0], keys[2])
                try expectNotEqual(keys[0], keys[3])
                try expectNotEqual(keys[1], keys[2])
                try expectNotEqual(keys[1], keys[3])
                try expectNotEqual(keys[2], keys[3])
                try expectNotEqual(WakeupKey.dayRollover, WakeupKey.idleTick)
                try expectEqual(WakeupKey.checkpoint("a"), WakeupKey.checkpoint("a"),
                                "同前缀同 id 应相等")
                try expectNotEqual(WakeupKey.checkpoint("a"), WakeupKey.checkpoint("b"))
            },
            TestCase(name: "SoundPlayer.Choice.from(name:)：Glass/Bottle/Ping/none/未知值") {
                try expectEqual(SoundPlayer.Choice.from(name: "Glass"), .glass)
                try expectEqual(SoundPlayer.Choice.from(name: "Bottle"), .bottle)
                try expectEqual(SoundPlayer.Choice.from(name: "Ping"), .ping)
                try expectEqual(SoundPlayer.Choice.from(name: "none"), .none)
                try expectEqual(SoundPlayer.Choice.from(name: "Unknown"),
                                .glass, "未知名称应回退到 .glass")
                try expectEqual(SoundPlayer.Choice.from(name: ""),
                                .glass, "空名称应回退到 .glass")
            },
            TestCase(name: "SoundPlayer.Choice.displayName 各 case 中文名") {
                try expectEqual(SoundPlayer.Choice.none.displayName, "无")
                try expectEqual(SoundPlayer.Choice.glass.displayName, "玻璃")
                try expectEqual(SoundPlayer.Choice.bottle.displayName, "水滴")
                try expectEqual(SoundPlayer.Choice.ping.displayName, "钟声")
            },
            TestCase(name: "SoundPlayer.Choice.allCases 数量 4 且 rawValue 与预设名一致") {
                let cases = SoundPlayer.Choice.allCases
                try expectEqual(cases.count, 4, "allCases 应有 4 个 case")
                try expectEqual(Set(cases.map { $0.rawValue }),
                                ["none", "Glass", "Bottle", "Ping"], "rawValue 集合")
                try expectEqual(SoundPlayer.Choice.glass.rawValue, "Glass")
                try expectEqual(SoundPlayer.Choice.bottle.rawValue, "Bottle")
                try expectEqual(SoundPlayer.Choice.ping.rawValue, "Ping")
                try expectEqual(SoundPlayer.Choice.none.rawValue, "none")
            },
            TestCase(name: "AppSettings 默认 soundName 与 SoundPlayer.Choice.from(name:) 契约一致") {
                var settings = AppSettings.default
                try expectEqual(settings.reminder.soundName, "Glass", "默认提示音名应为 Glass")
                try expectEqual(SoundPlayer.Choice.from(name: settings.reminder.soundName),
                                .glass, "默认 soundName 应映射到 .glass")
                settings.reminder.soundName = "none"
                try expectEqual(SoundPlayer.Choice.from(name: settings.reminder.soundName),
                                .none, "静音设置应映射到 .none")
            }
        ])
    }
}
