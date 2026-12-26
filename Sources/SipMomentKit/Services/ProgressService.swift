import Foundation
import Combine

// MARK: - 进度快照

public struct TaskProgressLine: Equatable, Sendable {
    public let taskID: TaskID
    public let displayName: String
    public let done: Int
    public let total: Int
}

/// 今日进度的完整快照（UI 数据源）。所有数字都来自同一份纯函数。
public struct ProgressSnapshot: Equatable, Sendable {
    public var localDate: LocalDate
    public var goalMl: Int
    public var drankMl: Int
    public var expectedMl: Int
    public var shortfallMl: Int
    public var percent: Int
    public var achievement: Double
    public var isGoalReached: Bool
    public var overMl: Int
    public var nextCheckpoint: Checkpoint?
    public var minutesToNextCheckpoint: Int?
    public var minutesToEndOfWorkday: Int?
    public var isPaused: Bool
    public var pauseUntil: Date?
    public var entries: [IntakeEntry]
    public var stats: CheckpointStats
    public var strictModeEnabled: Bool
    public var strictDegraded: Bool
    public var taskLines: [TaskProgressLine]
    public var badgeMessage: String?
    public var undoAvailable: Bool
    public var checkpointsTotal: Int
    public var now: Date

    public static func empty(day: LocalDate) -> ProgressSnapshot {
        ProgressSnapshot(
            localDate: day,
            goalMl: 2000,
            drankMl: 0,
            expectedMl: 0,
            shortfallMl: 0,
            percent: 0,
            achievement: 0,
            isGoalReached: false,
            overMl: 0,
            nextCheckpoint: nil,
            minutesToNextCheckpoint: nil,
            minutesToEndOfWorkday: nil,
            isPaused: false,
            pauseUntil: nil,
            entries: [],
            stats: CheckpointStats(),
            strictModeEnabled: false,
            strictDegraded: false,
            taskLines: [],
            badgeMessage: nil,
            undoAvailable: false,
            checkpointsTotal: 0,
            now: Date()
        )
    }
}

// MARK: - ProgressService

/// 今日进度聚合（纯计算 + Repository 读）。UI 只读它的 `snapshot`。
/// 注意：@Published 宏在 Command Line Tools 中不可用，改用手动 Combine 发布。
@MainActor
public final class ProgressService: ObservableObject {

    private let _snapshotSubject = PassthroughSubject<ProgressSnapshot, Never>()
    public var snapshot: ProgressSnapshot {
        didSet { _snapshotSubject.send(snapshot) }
    }

    private let intake: IntakeRepository
    private let summaries: DaySummaryRepository
    private let events: ReminderEventRepository
    private let settingsStore: SettingsStore
    private let stateStore: ReminderStateStore
    private let clock: Clock
    private let calendar: Calendar
    private let tasks: [any WellnessTask]

    /// 由容器注入：当前角标提示（降级通道用）
    public var badgeMessageProvider: (() -> String?)?

    public init(intake: IntakeRepository,
         summaries: DaySummaryRepository,
         events: ReminderEventRepository,
         settingsStore: SettingsStore,
         stateStore: ReminderStateStore,
         clock: Clock,
         calendar: Calendar,
         tasks: [any WellnessTask]) {
        self.intake = intake
        self.summaries = summaries
        self.events = events
        self.settingsStore = settingsStore
        self.stateStore = stateStore
        self.clock = clock
        self.calendar = calendar
        self.tasks = tasks
        self.snapshot = ProgressSnapshot.empty(day: LocalDate(date: clock.now, calendar: calendar))
    }

    // MARK: 刷新

    /// 跨天时立即将当日进度归零并发布空快照，再从当日记录重算。
    /// 旧日期的 `intake_entries` 不会被删除，历史页数据保持完整。
    public func resetForNewDay(day: LocalDate) {
        var empty = ProgressSnapshot.empty(day: day)
        empty.goalMl = settingsStore.settings.goal.dailyGoalMl
        empty.strictModeEnabled = settingsStore.settings.strictMode
        snapshot = empty
        refresh()
    }

    public func refresh() {
        let settings = settingsStore.settings
        let now = clock.now
        let today = LocalDate(date: now, calendar: calendar)
        let goal = settings.goal.dailyGoalMl

        let entries = (try? intake.entries(on: today)) ?? []
        let drank = entries.reduce(0) { $0 + $1.amountMl }
        let expected = ExpectedIntakeCalculator.expected(at: now, goalMl: goal,
                                                         schedule: settings.schedule, calendar: calendar)
        let shortfall = ExpectedIntakeCalculator.shortfall(expectedMl: expected, drankMl: drank)
        let achievement = ExpectedIntakeCalculator.achievement(drankMl: drank, goalMl: goal)
        let percent = Int((min(achievement, 1.0) * 100).rounded())
        let isGoalReached = ExpectedIntakeCalculator.isGoalReached(drankMl: drank, goalMl: goal)

        // 状态仓尚未跨天时，禁止把昨日检查点与次数带入今日快照
        let isSameDay = stateStore.currentDay == today
        let checkpoints = isSameDay ? stateStore.checkpoints : []
        let next = checkpoints
            .filter { $0.taskID == TaskIDs.water && $0.at > now && !stateStore.state(of: $0.id).isTerminal }
            .min { $0.at < $1.at }

        let minute = calendar.minuteOfDay(of: now)
        let endMinute = settings.schedule.endMinute
        let minutesToEnd: Int? = minute < endMinute ? (endMinute - minute) : nil

        var lines: [TaskProgressLine] = []
        for task in tasks where task.id != TaskIDs.water {
            let stats = stateStore.stats(for: task.id)
            if stats.total > 0 {
                lines.append(TaskProgressLine(taskID: task.id,
                                              displayName: task.displayName,
                                              done: stats.completed,
                                              total: stats.total))
            }
        }

        snapshot = ProgressSnapshot(
            localDate: today,
            goalMl: goal,
            drankMl: drank,
            expectedMl: expected,
            shortfallMl: shortfall,
            percent: percent,
            achievement: achievement,
            isGoalReached: isGoalReached,
            overMl: max(0, drank - goal),
            nextCheckpoint: next,
            minutesToNextCheckpoint: next.map { max(0, Int($0.at.timeIntervalSince(now) / 60)) },
            minutesToEndOfWorkday: minutesToEnd,
            isPaused: settings.isPaused(at: now),
            pauseUntil: settings.pause.pauseUntil,
            entries: entries,
            stats: isSameDay ? stateStore.stats(for: TaskIDs.water) : CheckpointStats(),
            strictModeEnabled: settings.strictMode,
            strictDegraded: settings.isStrictDegraded(at: now),
            taskLines: lines,
            badgeMessage: badgeMessageProvider?(),
            undoAvailable: !entries.isEmpty,
            checkpointsTotal: checkpoints.filter { $0.taskID == TaskIDs.water }.count,
            now: now
        )
    }

    // MARK: 菜单栏快照

    public func menuBarSnapshot(badgeCount: Int) -> MenuBarSnapshot {
        let s = snapshot
        let progress = s.goalMl > 0 ? min(1.0, Double(s.drankMl) / Double(s.goalMl)) : 0
        var label = "饮刻：已喝 \(s.drankMl) 毫升，目标 \(s.goalMl) 毫升"
        if s.isGoalReached {
            label += "，今日达标"
        } else {
            label += "，还差 \(s.shortfallMl) 毫升"
        }
        if s.isPaused { label += "，已暂停" }
        return MenuBarSnapshot(
            drankMl: s.drankMl,
            goalMl: s.goalMl,
            percent: Int((progress * 100).rounded()),
            isPaused: s.isPaused,
            isGoalReached: s.isGoalReached,
            badgeCount: badgeCount,
            accessibilityLabel: label
        )
    }

    // MARK: 历史

    /// 最近 n 天（含今天），缺失的日期补零行。
    public func summaries(lastDays n: Int) -> [DaySummary] {
        let today = LocalDate(date: clock.now, calendar: calendar)
        let start = today.adding(days: -(n - 1), in: calendar)
        let existing = (try? summaries.summaries(from: start, to: today)) ?? []
        let map = Dictionary(uniqueKeysWithValues: existing.map { ($0.localDate, $0) })
        let goal = settingsStore.settings.goal.dailyGoalMl

        var out: [DaySummary] = []
        var cursor = start
        while cursor <= today {
            if let found = map[cursor] {
                out.append(found)
            } else {
                out.append(DaySummary(localDate: cursor, goalMl: goal))
            }
            cursor = cursor.nextDay(in: calendar)
        }
        return out
    }

    // MARK: 日汇总物化

    /// 重算并落库某日的 `day_summaries`（写入时算，读取时只做索引区间扫描）。
    public func recomputeSummary(for date: LocalDate) {
        let settings = settingsStore.settings
        let goal = settings.goal.dailyGoalMl
        let entries = (try? intake.allEntries(from: date, to: date)) ?? []
        let today = LocalDate(date: clock.now, calendar: calendar)

        let stats: CheckpointStats
        if date == today {
            stats = stateStore.stats(for: TaskIDs.water)
        } else if let records = try? events.events(on: date) {
            stats = ReminderStateStore.stats(fromEvents: records)
        } else {
            stats = CheckpointStats()
        }

        let existing = try? summaries.summary(on: date)
        let summary = DaySummaryBuilder.build(
            date: date,
            goalMl: existing?.goalMl ?? goal,
            entries: entries,
            stats: stats,
            now: clock.now
        )
        try? summaries.upsert(summary)
    }
}
