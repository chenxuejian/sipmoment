import Foundation

/// 合并候选：一个即将投递的检查点 + 它当前的状态。
public struct MergeCandidate: Equatable, Sendable {
    public let checkpoint: Checkpoint
    public let state: ReminderState
    public let mergePriority: Int

    public init(checkpoint: Checkpoint, state: ReminderState, mergePriority: Int) {
        self.checkpoint = checkpoint
        self.state = state
        self.mergePriority = mergePriority
    }
}

/// 合并结果：一组同时展示的检查点（按优先级降序、时间升序排列）。
///
/// v2.12 起支持 N 项合并：`items` 保存组内全部检查点，`primary` 为优先级最高者
/// （用于主按钮文案与主任务归属），`secondary` 为次项（兼容旧字段）。
public struct MergeGroup: Equatable, Sendable {
    public let items: [Checkpoint]

    /// 优先级最高的检查点（并列时时间最早者）。
    public var primary: Checkpoint { items[0] }

    /// 次项（兼容旧字段；单项组为 nil）。
    public var secondary: Checkpoint? { items.count > 1 ? items[1] : nil }

    public init(items: [Checkpoint]) {
        self.items = items
    }

    /// 旧版兼容构造：primary + 可选 secondary。
    public init(primary: Checkpoint, secondary: Checkpoint? = nil) {
        var list = [primary]
        if let secondary { list.append(secondary) }
        self.items = list
    }
}

/// 合并规则（v2.12 融合提醒）：
///
/// - **时间窗口**：候选检查点的 `at` 相差 ≤ `windowSeconds` 才可合并（默认 90 秒，
///   生产路径由 `ReminderSettings.mergeWindowMinutes` 换算为秒）。
/// - **优先级保留**：组内按 `mergePriority` 降序、`at` 升序排列，最高者为主任务。
/// - **去重**：同一 `checkpointID` 只保留一次（防御性；正常链路不会产生重复）。
/// - **仅同状态**：`state.mergeKind` 不同的候选不合并，且不同状态会中断贪心分组。
/// - **`Escalated` 永不合并**：正在全屏展示的提醒不参与合并。
/// - **超量降级**：组内超过 `maxItems` 的部分不丢弃，各自单独成组（走独立通道）。
public enum MergePlanner {

    public static let defaultWindowSeconds = 90
    public static let defaultMaxItems = 2

    public static func planMerges(_ candidates: [MergeCandidate],
                                  windowSeconds: Int = defaultWindowSeconds,
                                  maxItems: Int = defaultMaxItems) -> [MergeGroup] {

        // 1) 排除 escalated（严格模式升级不与普通通知绑定）+ checkpointID 去重
        var seenIDs = Set<String>()
        let eligible = candidates.filter {
            if case .escalated = $0.state { return false }
            return seenIDs.insert($0.checkpoint.id).inserted
        }.sorted {
            if $0.checkpoint.at != $1.checkpoint.at { return $0.checkpoint.at < $1.checkpoint.at }
            if $0.mergePriority != $1.mergePriority { return $0.mergePriority > $1.mergePriority }
            return $0.checkpoint.id < $1.checkpoint.id
        }

        let window = TimeInterval(max(0, windowSeconds))
        let limit = max(1, maxItems)

        var groups: [MergeGroup] = []
        var index = 0

        while index < eligible.count {
            let anchor = eligible[index]
            // 2) 贪心分组：|Δat| ≤ window 且 state 相同
            var bucket: [MergeCandidate] = [anchor]
            var next = index + 1
            while next < eligible.count {
                let candidate = eligible[next]
                let delta = abs(candidate.checkpoint.at.timeIntervalSince(anchor.checkpoint.at))
                let sameState = candidate.state.mergeKind == anchor.state.mergeKind
                if delta <= window && sameState {
                    bucket.append(candidate)
                    next += 1
                } else {
                    break
                }
            }

            // 3) 组内按 mergePriority 排序，取前 limit 个
            let sortedBucket = bucket.sorted {
                if $0.mergePriority != $1.mergePriority { return $0.mergePriority > $1.mergePriority }
                return $0.checkpoint.at < $1.checkpoint.at
            }
            let chosen = Array(sortedBucket.prefix(limit))

            // 4) 第 limit 项及以后：不进本组，各自单独成组（不丢弃，走独立通道）
            if !chosen.isEmpty {
                groups.append(MergeGroup(items: chosen.map(\.checkpoint)))
            }
            for rest in bucket where !chosen.contains(where: { $0.checkpoint.id == rest.checkpoint.id }) {
                groups.append(MergeGroup(items: [rest.checkpoint]))
            }

            index = next
        }

        return groups.sorted { $0.primary.at < $1.primary.at }
    }

    // MARK: - 聚合摘要文案（v2.12）

    /// 聚合列表顶部摘要：「N 项待办」；单项时返回「1 项待办」。
    public static func summaryText(for group: MergeGroup) -> String {
        "\(group.items.count) 项待办"
    }

    /// 聚合列表副文案：列出组内检查点时间（HH:mm），如「10:00 · 10:05 · 10:10」。
    public static func subtitle(for group: MergeGroup, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return group.items.map { formatter.string(from: $0.at) }.joined(separator: " · ")
    }
}