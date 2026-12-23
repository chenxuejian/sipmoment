import Foundation
import SipMomentKit

enum MenuBarBadgeChannelTests {

    private final class ResultBox<T>: @unchecked Sendable {
        var value: T?
        var done = false
    }

    /// 测试运行在主线程：驱动主 RunLoop 让 @MainActor Task 得以执行，避免阻塞 MainActor 造成死锁。
    private static func waitOnMain(until condition: () -> Bool, timeout: TimeInterval = 2.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        return true
    }

    private static func awaitOnMain<T>(_ body: @escaping @MainActor () async -> T,
                                       timeout: TimeInterval = 2.0) -> T? {
        let box = ResultBox<T>()
        Task { @MainActor in
            box.value = await body()
            box.done = true
        }
        guard waitOnMain(until: { box.done }, timeout: timeout) else { return nil }
        return box.value
    }

    private static func makeChannel(
        settingsProvider: @escaping () -> AppSettings = { AppSettings() }
    ) -> MenuBarBadgeChannel {
        MainActor.assumeIsolated {
            MenuBarBadgeChannel(settingsProvider: settingsProvider, soundPlayer: SoundPlayer())
        }
    }

    private static func delivery(id: String = "d1",
                                 title: String = "该喝水了",
                                 body: String = "喝一杯 250 ml",
                                 soundEnabled: Bool = true) -> Delivery {
        Delivery(id: id,
                 kind: .badge,
                 taskID: TaskIDs.water,
                 checkpointID: "cp-1",
                 title: title,
                 body: body,
                 soundEnabled: soundEnabled,
                 createdAt: Date())
    }

    static var suite: TestSuite {
        TestSuite(name: "MenuBarBadgeChannel", cases: [
            TestCase(name: "availability() 恒为 .available") {
                let channel = makeChannel()
                let availability = try expectNotNil(awaitOnMain { await channel.availability() },
                                                    "availability() 应在超时前返回")
                try expectEqual(availability, .available, "菜单栏角标通道应始终可用")
            },
            TestCase(name: "初始 onBadge 未触发、lastBadgeMessage 为 nil") {
                let channel = makeChannel()
                try MainActor.assumeIsolated {
                    var calls = 0
                    channel.onBadge = { _ in calls += 1 }
                    try expectEqual(calls, 0, "初始未投递时 onBadge 不应触发")
                    try expectNil(channel.lastBadgeMessage, "初始 lastBadgeMessage 应为 nil")
                }
            },
            TestCase(name: "present 一条 Delivery 后 badge 为 1，onBadge(1)，lastBadgeMessage 为标题与正文") {
                let channel = makeChannel()
                var badges: [Int] = []
                MainActor.assumeIsolated {
                    channel.onBadge = { badges.append($0) }
                }
                let outcome = awaitOnMain { await channel.present(delivery()) }
                try expectEqual(outcome, .presented("d1"), "present 应成功")

                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1], "onBadge 应依次收到 [1]")
                    try expectEqual(channel.lastBadgeMessage, "该喝水了 — 喝一杯 250 ml",
                                    "lastBadgeMessage 应为 'title — body'")
                }
            },
            TestCase(name: "连续 present 两条 → onBadge 依次 1、2（递增）") {
                let channel = makeChannel()
                var badges: [Int] = []
                MainActor.assumeIsolated {
                    channel.onBadge = { badges.append($0) }
                }
                _ = awaitOnMain { await channel.present(delivery(id: "d1", title: "第一条", body: "内容一")) }
                _ = awaitOnMain { await channel.present(delivery(id: "d2", title: "第二条", body: "内容二")) }

                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1, 2], "角标数应递增")
                    try expectEqual(channel.lastBadgeMessage, "第二条 — 内容二", "应保留最近一条文案")
                }
            },
            TestCase(name: "dismiss 调用 clearBadge → onBadge(0)、lastBadgeMessage=nil、角标归零") {
                let channel = makeChannel()
                var badges: [Int] = []
                MainActor.assumeIsolated {
                    channel.onBadge = { badges.append($0) }
                }
                _ = awaitOnMain { await channel.present(delivery()) }
                _ = try expectNotNil(awaitOnMain { await channel.dismiss("d1") },
                                     "dismiss 应在超时前返回")

                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1, 0], "dismiss 应触发 onBadge(0)")
                    try expectNil(channel.lastBadgeMessage, "dismiss 后文案应清空")
                }
                // 再次 present 应重新从 1 开始，证明角标计数已归零
                _ = awaitOnMain { await channel.present(delivery(id: "d2")) }
                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1, 0, 1], "清零后再次 present 应从 1 开始")
                }
            },
            TestCase(name: "clearBadge 直接调用也清零") {
                let channel = makeChannel()
                var badges: [Int] = []
                MainActor.assumeIsolated {
                    channel.onBadge = { badges.append($0) }
                }
                _ = awaitOnMain { await channel.present(delivery(id: "d1")) }
                _ = awaitOnMain { await channel.present(delivery(id: "d2")) }
                MainActor.assumeIsolated { channel.clearBadge() }

                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1, 2, 0], "clearBadge 应触发 onBadge(0)")
                    try expectNil(channel.lastBadgeMessage, "clearBadge 后文案应清空")
                }
                _ = awaitOnMain { await channel.present(delivery(id: "d3")) }
                try MainActor.assumeIsolated {
                    try expectEqual(badges, [1, 2, 0, 1], "clearBadge 后计数应归零")
                }
            },
            TestCase(name: "present 返回值为 .presented(delivery.id)") {
                let channel = makeChannel()
                let outcome = awaitOnMain { await channel.present(delivery(id: "delivery-42")) }
                try expectEqual(outcome, .presented("delivery-42"), "应返回投递成功的 delivery.id")
            },
            TestCase(name: "soundEnabled 控制按 settingsProvider().reminder.soundName 播放，不崩溃") {
                var soundNameReads = 0
                let channel = makeChannel {
                    soundNameReads += 1
                    var settings = AppSettings()
                    settings.reminder.soundName = "Glass"
                    return settings
                }
                let enabledOutcome = awaitOnMain {
                    await channel.present(delivery(id: "sound-on", soundEnabled: true))
                }
                try expectEqual(enabledOutcome, .presented("sound-on"), "开启声音时应正常投递")
                try expectEqual(soundNameReads, 1, "开启声音时应读取 soundName 一次用于播放")

                let disabledOutcome = awaitOnMain {
                    await channel.present(delivery(id: "sound-off", soundEnabled: false))
                }
                try expectEqual(disabledOutcome, .presented("sound-off"), "关闭声音时应正常投递")
                try expectEqual(soundNameReads, 1, "关闭声音时不应读取 soundName / 播放")

                for soundName in ["none", "Ping", "Bottle"] {
                    let other = makeChannel {
                        var settings = AppSettings()
                        settings.reminder.soundName = soundName
                        return settings
                    }
                    let outcome = awaitOnMain {
                        await other.present(delivery(id: "sound-\(soundName)", soundEnabled: true))
                    }
                    try expectEqual(outcome, .presented("sound-\(soundName)"),
                                    "soundName=\(soundName) 时不应崩溃")
                }
            },
            TestCase(name: "lastBadgeMessage 格式精确为 '\\(title) — \\(body)'") {
                let channel = makeChannel()
                let d = delivery(title: "饮水提醒", body: "已过去 45 分钟，喝 250 ml")
                _ = awaitOnMain { await channel.present(d) }
                try MainActor.assumeIsolated {
                    try expectEqual(channel.lastBadgeMessage, "饮水提醒 — 已过去 45 分钟，喝 250 ml",
                                    "文案格式必须为 title + 空格 + 破折号 + 空格 + body")
                }
            }
        ])
    }
}
