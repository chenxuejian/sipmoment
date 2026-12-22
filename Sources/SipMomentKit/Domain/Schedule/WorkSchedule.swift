import Foundation

// MARK: - 校验结果

enum ScheduleField: String, Codable, Sendable, CaseIterable {
    case start
    case lunchStart
    case afternoonStart
    case end
    case interval
}

/// P0-03：四时间点必须严格递增（start < lunchStart < afternoonStart < end）。
struct ScheduleValidation: Equatable, Sendable {
    var errors: [ScheduleField: String]

    init(errors: [ScheduleField: String] = [:]) {
        self.errors = errors
    }

    var isValid: Bool { errors.isEmpty }

    static let ok = ScheduleValidation()
}

// MARK: - WorkSchedule

/// 一天 = [start, lunchStart] ∪ [afternoonStart, end]。午休是硬静默区间。
struct WorkSchedule: Codable, Equatable, Sendable {
    var startMinute: Int          // 510  (08:30)
    var lunchStartMinute: Int     // 720  (12:00)
    var afternoonStartMinute: Int // 810  (13:30)
    var endMinute: Int            // 1080 (18:00)
    var intervalMinutes: Int      // 60   (15...240)

    init(startMinute: Int = 510,
         lunchStartMinute: Int = 720,
         afternoonStartMinute: Int = 810,
         endMinute: Int = 1080,
         intervalMinutes: Int = 60) {
        self.startMinute = startMinute
        self.lunchStartMinute = lunchStartMinute
        self.afternoonStartMinute = afternoonStartMinute
        self.endMinute = endMinute
        self.intervalMinutes = intervalMinutes
    }

    static let `default` = WorkSchedule()

    /// 两个活跃工作段。
    var segments: [(from: Int, to: Int)] {
        [(startMinute, lunchStartMinute), (afternoonStartMinute, endMinute)]
    }

    /// 总活跃分钟数（默认 480）。
    var totalActiveMinutes: Int {
        segments.reduce(0) { $0 + max(0, $1.to - $1.from) }
    }

    var startHHmm: String { MinuteOfDay(clamping: startMinute).hhmm }
    var lunchStartHHmm: String { MinuteOfDay(clamping: lunchStartMinute).hhmm }
    var afternoonStartHHmm: String { MinuteOfDay(clamping: afternoonStartMinute).hhmm }
    var endHHmm: String { MinuteOfDay(clamping: endMinute).hhmm }

    /// P0-03 / P0-11：不满足时返回错误字典，UI 据此高亮字段。
    func validate() -> ScheduleValidation {
        var errors: [ScheduleField: String] = [:]

        for (field, value) in [(ScheduleField.start, startMinute),
                               (.lunchStart, lunchStartMinute),
                               (.afternoonStart, afternoonStartMinute),
                               (.end, endMinute)] where !(0..<1440).contains(value) {
            errors[field] = "时间必须在 00:00 到 23:59 之间"
        }

        if errors.isEmpty {
            if startMinute >= lunchStartMinute {
                errors[.start] = "上午开始必须早于午休开始"
            }
            if lunchStartMinute >= afternoonStartMinute {
                errors[.lunchStart] = "午休开始必须早于下午开始"
            }
            if afternoonStartMinute >= endMinute {
                errors[.afternoonStart] = "下午开始必须早于下班"
            }
        }

        if !(15...240).contains(intervalMinutes) {
            errors[.interval] = "饮水间隔必须在 15–240 分钟之间"
        }

        return ScheduleValidation(errors: errors)
    }

    /// 午休区间 [lunchStart, afternoonStart)
    func isLunch(minute: Int) -> Bool {
        minute >= lunchStartMinute && minute < afternoonStartMinute
    }
}
