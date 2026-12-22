import Foundation

/// 0..1439 的分钟值。工作时段四时间点、间隔、稍后都用它，
/// 避免 Date 比较带来的时区歧义。
struct MinuteOfDay: Hashable, Comparable, Codable, Sendable {
    let value: Int

    init?(_ v: Int) {
        guard (0..<1440).contains(v) else { return nil }
        self.value = v
    }

    init(clamping v: Int) {
        self.value = min(1439, max(0, v))
    }

    var hour: Int { value / 60 }
    var minute: Int { value % 60 }
    var hhmm: String { String(format: "%02d:%02d", hour, minute) }

    static func < (l: MinuteOfDay, r: MinuteOfDay) -> Bool { l.value < r.value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(Int.self)
        guard (0..<1440).contains(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "MinuteOfDay 超出范围：\(raw)"
            )
        }
        self.value = raw
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

extension MinuteOfDay {
    /// "10:30" → MinuteOfDay
    init?(hhmm: String) {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        self.init(h * 60 + m)
    }
}
