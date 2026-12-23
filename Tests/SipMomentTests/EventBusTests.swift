import Foundation
import SipMomentKit

enum EventBusTests {

    /// 线程安全收集器：供 AsyncStream 消费 Task 写入，测试线程带超时等待。
    private final class EventCollector: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var events: [AppEvent] = []
        private var finished = false

        func append(_ event: AppEvent) {
            lock.lock()
            events.append(event)
            lock.unlock()
            semaphore.signal()
        }

        func markFinished() {
            lock.lock()
            finished = true
            lock.unlock()
            semaphore.signal()
        }

        func wait(count: Int, timeout: TimeInterval = 2.0) -> Bool {
            let deadline = DispatchTime.now() + timeout
            while true {
                lock.lock()
                let current = events.count
                lock.unlock()
                if current >= count { return true }
                let remaining = deadline.uptimeNanoseconds - DispatchTime.now().uptimeNanoseconds
                if remaining == 0 || remaining > UInt64(Int.max) { return false }
                if semaphore.wait(timeout: .now() + .nanoseconds(Int(remaining))) == .timedOut {
                    return false
                }
            }
        }

        func waitUntilFinished(timeout: TimeInterval = 2.0) -> Bool {
            let deadline = DispatchTime.now() + timeout
            while true {
                lock.lock()
                let done = finished
                lock.unlock()
                if done { return true }
                let remaining = deadline.uptimeNanoseconds - DispatchTime.now().uptimeNanoseconds
                if remaining == 0 || remaining > UInt64(Int.max) { return false }
                if semaphore.wait(timeout: .now() + .nanoseconds(Int(remaining))) == .timedOut {
                    return false
                }
            }
        }

        func snapshot() -> [AppEvent] {
            lock.lock()
            defer { lock.unlock() }
            return events
        }
    }

    private static func tag(_ event: AppEvent) -> String {
        switch event {
        case .reminder(let reminder): return "reminder:\(reminder.debugName)"
        case .intakeChanged: return "intakeChanged"
        case .settingsChanged: return "settingsChanged"
        case .progressChanged: return "progressChanged"
        }
    }

    private static func subscribe(_ bus: EventBus, _ collector: EventCollector) -> Task<Void, Never> {
        let stream = bus.stream()
        return Task {
            for await event in stream {
                collector.append(event)
            }
            collector.markFinished()
        }
    }

    static var suite: TestSuite {
        TestSuite(name: "EventBus", cases: [
            TestCase(name: "单订阅者收到 publish 的 .intakeChanged 事件") {
                let bus = EventBus()
                let collector = EventCollector()
                let task = subscribe(bus, collector)
                defer { task.cancel() }

                bus.publish(.intakeChanged)
                try expect(collector.wait(count: 1), "订阅者应在超时前收到 1 条事件")
                let events = collector.snapshot()
                try expectEqual(events.count, 1, "应恰好收到 1 条事件")
                if case .intakeChanged = events[0] {
                    // 命中预期
                } else {
                    throw TestError.assertionFailed("期望 .intakeChanged，实际 \(tag(events[0]))")
                }
            },
            TestCase(name: "多订阅者均收到同一条广播事件") {
                let bus = EventBus()
                let first = EventCollector()
                let second = EventCollector()
                let third = EventCollector()
                let t1 = subscribe(bus, first)
                let t2 = subscribe(bus, second)
                let t3 = subscribe(bus, third)
                defer { t1.cancel(); t2.cancel(); t3.cancel() }

                bus.publish(.settingsChanged)
                try expect(first.wait(count: 1), "订阅者 1 未收到事件")
                try expect(second.wait(count: 1), "订阅者 2 未收到事件")
                try expect(third.wait(count: 1), "订阅者 3 未收到事件")
                try expectEqual(first.snapshot().map(tag), ["settingsChanged"], "订阅者 1 事件不符")
                try expectEqual(second.snapshot().map(tag), ["settingsChanged"], "订阅者 2 事件不符")
                try expectEqual(third.snapshot().map(tag), ["settingsChanged"], "订阅者 3 事件不符")
            },
            TestCase(name: "连续 publish 的事件按 FIFO 顺序到达") {
                let bus = EventBus()
                let collector = EventCollector()
                let task = subscribe(bus, collector)
                defer { task.cancel() }

                let expected = ["settingsChanged", "intakeChanged", "progressChanged", "settingsChanged"]
                for name in expected {
                    switch name {
                    case "settingsChanged": bus.publish(.settingsChanged)
                    case "intakeChanged": bus.publish(.intakeChanged)
                    case "progressChanged": bus.publish(.progressChanged)
                    default: break
                    }
                }
                try expect(collector.wait(count: expected.count), "应在超时前收到全部 \(expected.count) 条事件")
                try expectEqual(collector.snapshot().map(tag), expected, "事件顺序应与 publish 顺序一致")
            },
            TestCase(name: "各类 AppEvent case（含 .reminder 关联值）均正确传递") {
                let bus = EventBus()
                let collector = EventCollector()
                let task = subscribe(bus, collector)
                defer { task.cancel() }

                bus.publish(.reminder(.sleep))
                bus.publish(.intakeChanged)
                bus.publish(.settingsChanged)
                bus.publish(.progressChanged)

                try expect(collector.wait(count: 4), "应在超时前收到 4 条事件")
                let events = collector.snapshot()
                try expectEqual(events.map(tag),
                                ["reminder:sleep", "intakeChanged", "settingsChanged", "progressChanged"],
                                "各 case 标签应一一对应")
                if case .reminder(.sleep) = events[0] {
                    // 关联值正确传递
                } else {
                    throw TestError.assertionFailed(".reminder(.sleep) 关联值未正确传递")
                }
            },
            TestCase(name: "取消一个订阅者后，其 continuation 移除且不影响其他订阅者") {
                let bus = EventBus()
                let cancelled = EventCollector()
                let active = EventCollector()
                let t1 = subscribe(bus, cancelled)
                let t2 = subscribe(bus, active)
                defer { t1.cancel(); t2.cancel() }

                t1.cancel()
                try expect(cancelled.waitUntilFinished(), "被取消的订阅者应在超时前结束 stream")
                try expectEqual(cancelled.snapshot().count, 0, "取消时不应已收到事件")

                bus.publish(.intakeChanged)
                try expect(active.wait(count: 1), "剩余订阅者仍应收到事件")
                try expectEqual(cancelled.snapshot().count, 0, "已结束的订阅者不应再收到事件")
                try expectEqual(active.snapshot().map(tag), ["intakeChanged"], "活跃订阅者事件不符")
            },
            TestCase(name: "无订阅者时 publish 不崩溃，且后续订阅仍可正常工作") {
                let bus = EventBus()
                bus.publish(.intakeChanged)
                bus.publish(.settingsChanged)

                let collector = EventCollector()
                let task = subscribe(bus, collector)
                defer { task.cancel() }

                bus.publish(.progressChanged)
                try expect(collector.wait(count: 1), "后续订阅者应收到新发布的事件")
                try expectEqual(collector.snapshot().map(tag), ["progressChanged"], "不应收到订阅前的历史事件")
            },
            TestCase(name: "连续发布 100 条事件不丢序、不丢失") {
                let bus = EventBus()
                let collector = EventCollector()
                let task = subscribe(bus, collector)
                defer { task.cancel() }

                let total = 100
                for i in 0..<total {
                    bus.publish(.reminder(.skip(checkpointID: "cp-\(i)")))
                }
                try expect(collector.wait(count: total, timeout: 5.0), "应在超时前收到全部 \(total) 条事件")
                let events = collector.snapshot()
                try expectEqual(events.count, total, "事件总数应为 \(total)")
                for (i, event) in events.enumerated() {
                    guard case .reminder(.skip(let checkpointID)) = event else {
                        throw TestError.assertionFailed("第 \(i) 条事件类型不符：\(tag(event))")
                    }
                    try expectEqual(checkpointID, "cp-\(i)", "第 \(i) 条事件顺序不符")
                }
            }
        ])
    }
}
