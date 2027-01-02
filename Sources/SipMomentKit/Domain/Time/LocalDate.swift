import Foundation

// MARK: - LocalDate

/// 本地日历日。所有「今天 / 昨天 / 归档」都以它为准，绝不用 UTC 日或固定时区偏移。
/// DST 安全：所有日期换算都走 `Calendar`，不做 `TimeInterval` 的「加一天」。
public struct LocalDate: Hashable, Codable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 1970
        self.month = c.month ?? 1
        self.day = c.day ?? 1
    }

    /// 解析 "YYYY-MM-DD"。非法输入返回 nil。
    public init?(iso: String) {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...9999).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        self.year = y
        self.month = m
        self.day = d
    }

    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// 当日 00:00:00（本地时区）。用 Calendar 构造，DST 切换日不会偏移。
    public func startOfDay(in cal: Calendar) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        if let d = cal.date(from: comps) { return d }
        // 极端兜底（理论上不可达）：用 UTC 构造一个合法时刻，避免崩溃。
        return Date(timeIntervalSince1970: TimeInterval((year - 1970) * 365) * 86400)
    }

    /// 用 `calendar.date(byAdding: .day)` 加减天数（一天不总是 86400 秒）。
    public func adding(days: Int, in cal: Calendar) -> LocalDate {
        let base = startOfDay(in: cal)
        if let d = cal.date(byAdding: .day, value: days, to: base) {
            return LocalDate(date: d, calendar: cal)
        }
        return LocalDate(date: base.addingTimeInterval(TimeInterval(days) * 86400), calendar: cal)
    }

    public func nextDay(in cal: Calendar) -> LocalDate { adding(days: 1, in: cal) }
    public func previousDay(in cal: Calendar) -> LocalDate { adding(days: -1, in: cal) }

    /// 1 = 周日 … 7 = 周六（Gregorian，与 `Calendar.component(.weekday)` 一致）。
    public func weekday(in cal: Calendar) -> Int {
        cal.component(.weekday, from: startOfDay(in: cal))
    }

    public static func today(in cal: Calendar, now: Date) -> LocalDate {
        LocalDate(date: now, calendar: cal)
    }

    public static func < (l: LocalDate, r: LocalDate) -> Bool {
        if l.year != r.year { return l.year < r.year }
        if l.month != r.month { return l.month < r.month }
        return l.day < r.day
    }
}

// MARK: - Calendar 辅助

extension Calendar {
    /// 某时刻在本地日历日的分钟数（0...1439）。
    public func minuteOfDay(of date: Date) -> Int {
        let c = dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// 某日 + 分钟数 → 绝对时刻。
    /// 工作时段在白天（08:30–18:00），用 `startOfDay + 秒偏移` 精确；
    /// 若未来支持跨凌晨的轮班，这里要改成 `date(bySettingHour:...)`。
    public func date(on day: LocalDate, minuteOfDay minute: Int) -> Date {
        day.startOfDay(in: self).addingTimeInterval(TimeInterval(minute * 60))
    }

    /// 当前使用的日历（Gregorian + 当前时区）。
    public static var sipMoment: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone.current
        return c
    }
}

// MARK: - ISO8601 时间串

/// 存储与导出统一使用「不带小数秒的 ISO8601 UTC 字符串」，
/// 保证同一列内字符串比较与时间比较等价。
enum ISODate {
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        if let d = formatter.date(from: string) { return d }
        // 容错：带小数秒的输入
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f2.date(from: string)
    }
}
