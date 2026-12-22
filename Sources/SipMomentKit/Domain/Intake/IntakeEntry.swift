import Foundation

enum EntrySource: String, Codable, Sendable, CaseIterable {
    case quickAdd
    case custom
    case notificationAction
    case overlay
    case importSource = "import"
    case widget

    var displayName: String {
        switch self {
        case .quickAdd: return "快捷记录"
        case .custom: return "自定义"
        case .notificationAction: return "通知动作"
        case .overlay: return "全屏确认"
        case .importSource: return "导入"
        case .widget: return "小组件"
        }
    }
}

/// P2-02 预留：P0 恒为 `.water`。
enum BeverageType: String, Codable, Sendable, CaseIterable {
    case water
    case tea
    case coffee
    case sugary
    case other

    var displayName: String {
        switch self {
        case .water: return "水"
        case .tea: return "茶"
        case .coffee: return "咖啡"
        case .sugary: return "含糖饮料"
        case .other: return "其他"
        }
    }
}

/// 一条饮水记录。
struct IntakeEntry: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let occurredAtUTC: Date
    /// 写入时确定的本地日历日，永不改写（时区变化也不重算）。
    let localDate: LocalDate
    let amountMl: Int
    let source: EntrySource
    let createdAtUTC: Date
    /// 撤销 = 软删除（保证导入幂等：撤销过的 id 仍在库里，重导入不会复活）。
    var deletedAtUTC: Date?
    // ↓ P2 预留：P0 恒为默认值，不写 UI，但建表时就存在。
    var beverageType: BeverageType = .water
    var hydrationFactor: Double = 1.0
    var externalID: String? = nil

    init(id: String = UUID().uuidString.lowercased(),
         occurredAtUTC: Date,
         localDate: LocalDate,
         amountMl: Int,
         source: EntrySource,
         createdAtUTC: Date,
         deletedAtUTC: Date? = nil,
         beverageType: BeverageType = .water,
         hydrationFactor: Double = 1.0,
         externalID: String? = nil) {
        self.id = id
        self.occurredAtUTC = occurredAtUTC
        self.localDate = localDate
        self.amountMl = amountMl
        self.source = source
        self.createdAtUTC = createdAtUTC
        self.deletedAtUTC = deletedAtUTC
        self.beverageType = beverageType
        self.hydrationFactor = hydrationFactor
        self.externalID = externalID
    }

    var isDeleted: Bool { deletedAtUTC != nil }

    /// 记录合法性：1...2000（P0-02 自定义输入范围）。
    static func isValidAmount(_ ml: Int) -> Bool {
        (1...2000).contains(ml)
    }

    static func make(amountMl: Int, at date: Date, calendar: Calendar, source: EntrySource) -> IntakeEntry {
        IntakeEntry(
            occurredAtUTC: date,
            localDate: LocalDate(date: date, calendar: calendar),
            amountMl: amountMl,
            source: source,
            createdAtUTC: date
        )
    }
}
