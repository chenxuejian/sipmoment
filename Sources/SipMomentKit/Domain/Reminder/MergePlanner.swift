import Foundation

/// 合并候选：一个即将投递的检查点 + 它当前的状态。
struct MergeCandidate: Equatable, Sendable {
    let checkpoint: Checkpoint
    let state: ReminderState
    let mergePriority: Int

    init(checkpoint: Checkpoint, state: ReminderState, mergePriority: Int) {
        self.checkpoint = checkpoint
        self.state = state
        self.mergePriority = mergePriority
    }
}

/// 合并结果：主任务 + 可选次任务（最多 2 项）。
struct MergeGroup: Equatable, Sendable {
    let primary: Checkpoint
    let secondary: Checkpoint?

    init(primary: Checkpoint, secondary: Checkpoint? = nil) {
        self.primary = primary
        self.secondary = secondary
    }
}

/// 合并规则（PRD 7.4(6)）：±90 秒窗口、最多 2 项、仅同状态、`Escalated` 永不合并。
enum MergePlanner {

    static let defaultWindowSeconds = 90
    static let defaultMaxItems = 2

    static func planMerges(_ candidates: [MergeCandidate],
                           windowSeconds: Int = defaultWindowSeconds,
                           maxItems: Int = defaultMaxItems) -> [MergeGroup] {

        // 1) 排除 escalated（严格模式升级不与普通通知绑定）
        let eligible = candidates.filter {
            if case .escalated = $0.state { return false }
            return true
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

            // 4) 第 limit 项及以后：不进本组通知，各自走独立通道
            if let first = chosen.first {
                groups.append(MergeGroup(primary: first.checkpoint,
                                         secondary: chosen.count > 1 ? chosen[1].checkpoint : nil))
            }
            for rest in bucket where !chosen.contains(where: { $0.checkpoint.id == rest.checkpoint.id }) {
                groups.append(MergeGroup(primary: rest.checkpoint, secondary: nil))
            }

            index = next
        }

        return groups.sorted { $0.primary.at < $1.primary.at }
    }
}
