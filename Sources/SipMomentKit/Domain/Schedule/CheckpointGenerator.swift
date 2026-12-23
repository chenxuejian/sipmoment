import Foundation

/// 检查点生成器（纯函数，无 `Date()`）。
///
/// 默认参数（08:30 / 12:00 / 13:30 / 18:00，间隔 60）下恰好 10 个检查点：
/// 08:30 opening, 09:30, 10:30, 11:30, 13:30 segmentStart,
/// 14:30, 15:30, 16:30, 17:30, 18:00 closing
public enum CheckpointGenerator {

    /// - Parameters:
    ///   - day: 本地日历日
    ///   - schedule: 工作时段（调用方应先 `validate()`）
    ///   - interval: 段内步进间隔（分钟），必须 > 0
    ///   - taskID: 任务标识（决定 ID 前缀）
    ///   - calendar: 本地日历
    public static func checkpoints(for day: LocalDate,
                                   schedule: WorkSchedule,
                                   interval: Int,
                                   taskID: TaskID,
                                   calendar: Calendar) -> [Checkpoint] {

        let step = max(1, interval)
        let start = day.startOfDay(in: calendar)

        func date(_ minute: Int) -> Date {
            // 工作时段在白天，startOfDay + 秒偏移是精确的。
            start.addingTimeInterval(TimeInterval(minute * 60))
        }

        func make(_ minute: Int, _ kind: Checkpoint.Kind, _ sequence: Int) -> Checkpoint {
            let hh = String(format: "%02d:%02d", minute / 60, minute % 60)
            return Checkpoint(
                id: "\(taskID)-\(day.iso)-\(hh)",
                taskID: taskID,
                localDate: day,
                at: date(minute),
                kind: kind,
                sequence: sequence
            )
        }

        // 防御：非法时段（start >= end）不生成任何检查点，避免死循环。
        guard schedule.startMinute < schedule.lunchStartMinute,
              schedule.lunchStartMinute <= schedule.afternoonStartMinute,
              schedule.afternoonStartMinute < schedule.endMinute else {
            return []
        }

        var out: [Checkpoint] = []
        var seq = 0

        // 1) 开场地
        out.append(make(schedule.startMinute, .opening, seq)); seq += 1

        // 2) 上午段内步进（严格小于午休开始；午休是硬静默区间，不产生检查点）
        var t = schedule.startMinute + step
        while t < schedule.lunchStartMinute {
            out.append(make(t, .regular, seq)); seq += 1
            t += step
        }

        // 3) 下午段起始地（午休结束）
        out.append(make(schedule.afternoonStartMinute, .segmentStart, seq)); seq += 1

        // 4) 下午段内步进（严格小于下班；下班时刻由 closing 覆盖）
        t = schedule.afternoonStartMinute + step
        while t < schedule.endMinute {
            out.append(make(t, .regular, seq)); seq += 1
            t += step
        }

        // 5) 收尾地
        out.append(make(schedule.endMinute, .closing, seq)); seq += 1

        return out.sorted { $0.at < $1.at }
    }
}
