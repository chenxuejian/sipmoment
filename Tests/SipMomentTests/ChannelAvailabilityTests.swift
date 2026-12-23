import Foundation
import SipMomentKit

enum ChannelAvailabilityTests {

    @MainActor
    final class StubOverlay: OverlayPresenting {
        var showFloatingCardCalled = false
        var lastAutoDismissAfter: TimeInterval?
        var shouldShowFloatingCard = true
        var dismissFloatingCardCalled = false

        var hasFullScreenWindow = false
        var presentFullScreenCalled = false
        var lastRequest: FullScreenRequest?
        var dismissAllFullScreenCalled = false
        var dismissFullScreenCalled = false
        var lastDismissedWindowID: WindowID?

        @discardableResult
        func showFloatingCard(_ delivery: Delivery, autoDismissAfter: TimeInterval) -> Bool {
            showFloatingCardCalled = true
            lastAutoDismissAfter = autoDismissAfter
            return shouldShowFloatingCard
        }

        func dismissFloatingCard() {
            dismissFloatingCardCalled = true
        }

        @discardableResult
        func presentFullScreen(_ request: FullScreenRequest) -> WindowID {
            presentFullScreenCalled = true
            lastRequest = request
            return request.windowID
        }

        func dismissFullScreen(windowID: WindowID) {
            dismissFullScreenCalled = true
            lastDismissedWindowID = windowID
        }

        func dismissAllFullScreen() {
            dismissAllFullScreenCalled = true
        }
    }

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

    private static func makeStub() -> StubOverlay {
        MainActor.assumeIsolated { StubOverlay() }
    }

    private static func makeFloating(stub: StubOverlay,
                                     settingsProvider: @escaping () -> AppSettings = { AppSettings() }) -> FloatingCardChannel {
        MainActor.assumeIsolated {
            FloatingCardChannel(overlay: stub, settingsProvider: settingsProvider, soundPlayer: SoundPlayer())
        }
    }

    private static func makeFullScreen(stub: StubOverlay,
                                       settingsProvider: @escaping () -> AppSettings = { AppSettings() }) -> FullScreenBreakChannel {
        MainActor.assumeIsolated {
            FullScreenBreakChannel(overlay: stub, settingsProvider: settingsProvider, soundPlayer: SoundPlayer())
        }
    }

    private static func delivery(id: String = "d1",
                                 kind: DeliveryKind = .floatingCard,
                                 soundEnabled: Bool = true) -> Delivery {
        Delivery(id: id,
                 kind: kind,
                 taskID: TaskIDs.water,
                 checkpointID: "cp-1",
                 title: "该喝水了",
                 body: "喝一杯 250 ml",
                 soundEnabled: soundEnabled,
                 createdAt: Date())
    }

    private static func request(windowID: WindowID = "win-1") -> FullScreenRequest {
        FullScreenRequest(windowID: windowID,
                          checkpointID: "cp-1",
                          taskID: TaskIDs.water,
                          headline: "该喝水了",
                          detail: "喝一杯 250 ml",
                          countdownSeconds: 10,
                          unlockableAt: Date().addingTimeInterval(10),
                          confirmAmountMl: 250,
                          snoozeMinutes: 15)
    }

    static var suite: TestSuite {
        TestSuite(name: "ChannelAvailability", cases: [
            // MARK: - FloatingCardChannel
            TestCase(name: "capabilities 包含 [.nonActivating, .actions, .sound]") {
                let channel = makeFloating(stub: makeStub())
                try MainActor.assumeIsolated {
                    try expect(channel.capabilities.contains(.nonActivating), "应包含 .nonActivating")
                    try expect(channel.capabilities.contains(.actions), "应包含 .actions")
                    try expect(channel.capabilities.contains(.sound), "应包含 .sound")
                }
            },
            TestCase(name: "availability(): floatingCardEnabled=false → .unavailable(\"悬浮卡未开启\")") {
                let stub = makeStub()
                var settings = AppSettings()
                settings.reminder.floatingCardEnabled = false
                let channel = makeFloating(stub: stub, settingsProvider: { settings })
                let availability = try expectNotNil(awaitOnMain { await channel.availability() },
                                                    "availability() 应在超时前返回")
                try expectEqual(availability, .unavailable("悬浮卡未开启"), "关闭悬浮卡时应不可用")
            },
            TestCase(name: "availability(): floatingCardEnabled=true → .available") {
                let stub = makeStub()
                var settings = AppSettings()
                settings.reminder.floatingCardEnabled = true
                let channel = makeFloating(stub: stub, settingsProvider: { settings })
                let availability = try expectNotNil(awaitOnMain { await channel.availability() },
                                                    "availability() 应在超时前返回")
                try expectEqual(availability, .available, "开启悬浮卡时应可用")
            },
            TestCase(name: "present(): showFloatingCard=true → .presented(id)、autoDismissAfter=600、soundEnabled 不崩溃") {
                let stub = makeStub()
                var settings = AppSettings()
                settings.reminder.floatingCardEnabled = true
                settings.reminder.soundName = "Glass"
                let channel = makeFloating(stub: stub, settingsProvider: { settings })
                let outcome = awaitOnMain { await channel.present(delivery(soundEnabled: true)) }
                try expectEqual(outcome, .presented("d1"), "创建成功时应返回 delivery.id")
                try MainActor.assumeIsolated {
                    try expect(stub.showFloatingCardCalled, "应调用 overlay.showFloatingCard")
                    try expectEqual(stub.lastAutoDismissAfter, 600, "autoDismissAfter 应为 600 秒")
                }
            },
            TestCase(name: "present(): showFloatingCard=false → .failed(\"悬浮卡创建失败\")") {
                let stub = makeStub()
                MainActor.assumeIsolated { stub.shouldShowFloatingCard = false }
                let channel = makeFloating(stub: stub)
                let outcome = awaitOnMain { await channel.present(delivery()) }
                try expectEqual(outcome, .failed("悬浮卡创建失败"), "创建失败时应返回失败原因")
                try MainActor.assumeIsolated {
                    try expect(stub.showFloatingCardCalled, "仍应尝试调用 overlay.showFloatingCard")
                }
            },
            TestCase(name: "dismiss() → 调用 overlay.dismissFloatingCard()") {
                let stub = makeStub()
                let channel = makeFloating(stub: stub)
                _ = try expectNotNil(awaitOnMain { await channel.dismiss("d1") },
                                     "dismiss 应在超时前返回")
                try MainActor.assumeIsolated {
                    try expect(stub.dismissFloatingCardCalled, "应调用 overlay.dismissFloatingCard()")
                }
            },

            // MARK: - FullScreenBreakChannel
            TestCase(name: "capabilities 包含 [.fullscreen, .actions]") {
                let channel = makeFullScreen(stub: makeStub())
                try MainActor.assumeIsolated {
                    try expect(channel.capabilities.contains(.fullscreen), "应包含 .fullscreen")
                    try expect(channel.capabilities.contains(.actions), "应包含 .actions")
                }
            },
            TestCase(name: "availability() 恒为 .available") {
                let channel = makeFullScreen(stub: makeStub())
                let availability = try expectNotNil(awaitOnMain { await channel.availability() },
                                                    "availability() 应在超时前返回")
                try expectEqual(availability, .available, "全屏通道应始终可用")
            },
            TestCase(name: "present(): hasFullScreenWindow=true → .suppressed(\"已有全屏窗\")") {
                let stub = makeStub()
                MainActor.assumeIsolated { stub.hasFullScreenWindow = true }
                let channel = makeFullScreen(stub: stub)
                let outcome = awaitOnMain { await channel.present(delivery(kind: .fullScreen)) }
                try expectEqual(outcome, .suppressed("已有全屏窗"), "已有全屏窗时应抑制")
            },
            TestCase(name: "present(): hasFullScreenWindow=false → .failed(\"需要 FullScreenRequest\")") {
                let stub = makeStub()
                MainActor.assumeIsolated { stub.hasFullScreenWindow = false }
                let channel = makeFullScreen(stub: stub)
                let outcome = awaitOnMain { await channel.present(delivery(kind: .fullScreen)) }
                try expectEqual(outcome, .failed("需要 FullScreenRequest"), "无全屏窗时普通 delivery 应降级失败")
            },
            TestCase(name: "presentFullScreen(): 调用 overlay.presentFullScreen、返回其 windowID，water+soundEnabled 不崩溃") {
                let stub = makeStub()
                var settings = AppSettings()
                settings.reminder.soundEnabled = true
                settings.reminder.soundName = "Glass"
                let channel = makeFullScreen(stub: stub, settingsProvider: { settings })
                let req = request(windowID: "win-42")
                let windowID = MainActor.assumeIsolated { channel.presentFullScreen(req) }
                try expectEqual(windowID, "win-42", "应返回 overlay.presentFullScreen 的 windowID")
                try MainActor.assumeIsolated {
                    try expect(stub.presentFullScreenCalled, "应调用 overlay.presentFullScreen")
                    try expectEqual(stub.lastRequest, req, "传入的 FullScreenRequest 应一致")
                }
            },
            TestCase(name: "dismissFullScreen(windowID:) → 调用 overlay.dismissFullScreen(windowID:)") {
                let stub = makeStub()
                let channel = makeFullScreen(stub: stub)
                MainActor.assumeIsolated { channel.dismissFullScreen(windowID: "win-7") }
                try MainActor.assumeIsolated {
                    try expect(stub.dismissFullScreenCalled, "应调用 overlay.dismissFullScreen(windowID:)")
                    try expectEqual(stub.lastDismissedWindowID, "win-7", "应透传 windowID")
                }
            },
            TestCase(name: "dismiss() → 调用 overlay.dismissAllFullScreen()") {
                let stub = makeStub()
                let channel = makeFullScreen(stub: stub)
                _ = try expectNotNil(awaitOnMain { await channel.dismiss("d1") },
                                     "dismiss 应在超时前返回")
                try MainActor.assumeIsolated {
                    try expect(stub.dismissAllFullScreenCalled, "应调用 overlay.dismissAllFullScreen()")
                }
            }
        ])
    }
}
