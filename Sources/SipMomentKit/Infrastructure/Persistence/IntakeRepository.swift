import Foundation

// MARK: - 协议

public protocol IntakeRepository: AnyObject {
    func append(_ entry: IntakeEntry) throws
    func entries(on date: LocalDate) throws -> [IntakeEntry]
    func todayTotal(on date: LocalDate) throws -> Int
    func lastEntry(on date: LocalDate) throws -> IntakeEntry?
    func softDelete(id: String, at: Date) throws
    func exists(id: String) throws -> Bool
    func allEntries(from: LocalDate?, to: LocalDate?) throws -> [IntakeEntry]
    func count() throws -> Int
    func deleteAll() throws
    func deleteEntries(olderThan date: LocalDate) throws -> Int
    func distinctDates() throws -> [LocalDate]
}

// MARK: - SQLite 实现

public final class SQLiteIntakeRepository: IntakeRepository {

    private let db: Database

    public init(database: Database) {
        self.db = database
    }

    private static let columns = """
    id, occurred_at_utc, local_date, amount_ml, source, created_at_utc, updated_at_utc,
    deleted_at_utc, beverage_type, hydration_factor, external_id
    """

    public func append(_ entry: IntakeEntry) throws {
        try db.run("""
        INSERT INTO intake_entries (\(Self.columns))
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """, [
            .text(entry.id),
            .text(ISODate.string(from: entry.occurredAtUTC)),
            .text(entry.localDate.iso),
            .int(entry.amountMl),
            .text(entry.source.rawValue),
            .text(ISODate.string(from: entry.createdAtUTC)),
            .text(ISODate.string(from: entry.createdAtUTC)),
            .opt(entry.deletedAtUTC),
            .text(entry.beverageType.rawValue),
            .double(entry.hydrationFactor),
            .opt(entry.externalID)
        ])
    }

    public func entries(on date: LocalDate) throws -> [IntakeEntry] {
        let rows = try db.query("""
        SELECT \(Self.columns) FROM intake_entries
        WHERE local_date = ? AND deleted_at_utc IS NULL
        ORDER BY occurred_at_utc DESC, rowid DESC;
        """, [.text(date.iso)])
        return rows.compactMap(Self.mapRow)
    }

    public func todayTotal(on date: LocalDate) throws -> Int {
        let rows = try db.query("""
        SELECT COALESCE(SUM(amount_ml), 0) AS total FROM intake_entries
        WHERE local_date = ? AND deleted_at_utc IS NULL;
        """, [.text(date.iso)])
        return rows.first?.int("total") ?? 0
    }

    public func lastEntry(on date: LocalDate) throws -> IntakeEntry? {
        let rows = try db.query("""
        SELECT \(Self.columns) FROM intake_entries
        WHERE local_date = ? AND deleted_at_utc IS NULL
        ORDER BY occurred_at_utc DESC, rowid DESC LIMIT 1;
        """, [.text(date.iso)])
        return rows.compactMap(Self.mapRow).first
    }

    public func softDelete(id: String, at: Date) throws {
        try db.run("""
        UPDATE intake_entries SET deleted_at_utc = ?, updated_at_utc = ?
        WHERE id = ? AND deleted_at_utc IS NULL;
        """, [.text(ISODate.string(from: at)), .text(ISODate.string(from: at)), .text(id)])
    }

    public func exists(id: String) throws -> Bool {
        let rows = try db.query("SELECT 1 AS hit FROM intake_entries WHERE id = ? LIMIT 1;", [.text(id)])
        return !rows.isEmpty
    }

    public func allEntries(from: LocalDate?, to: LocalDate?) throws -> [IntakeEntry] {
        var sql = "SELECT \(Self.columns) FROM intake_entries WHERE 1 = 1"
        var binds: [SQLValue] = []
        if let from = from {
            sql += " AND local_date >= ?"
            binds.append(.text(from.iso))
        }
        if let to = to {
            sql += " AND local_date <= ?"
            binds.append(.text(to.iso))
        }
        sql += " ORDER BY local_date ASC, occurred_at_utc ASC, rowid ASC;"
        return try db.query(sql, binds).compactMap(Self.mapRow)
    }

    public func count() throws -> Int {
        try db.query("SELECT COUNT(*) AS c FROM intake_entries WHERE deleted_at_utc IS NULL;")
            .first?.int("c") ?? 0
    }

    public func deleteAll() throws {
        try db.run("DELETE FROM intake_entries;")
    }

    public func deleteEntries(olderThan date: LocalDate) throws -> Int {
        let before = try db.query("SELECT COUNT(*) AS c FROM intake_entries WHERE local_date < ?;", [.text(date.iso)])
            .first?.int("c") ?? 0
        try db.run("DELETE FROM intake_entries WHERE local_date < ?;", [.text(date.iso)])
        return before
    }

    public func distinctDates() throws -> [LocalDate] {
        try db.query("SELECT DISTINCT local_date FROM intake_entries ORDER BY local_date ASC;")
            .compactMap { $0.string("local_date") }
            .compactMap { LocalDate(iso: $0) }
    }

    // MARK: 行映射

    static func mapRow(_ row: Row) -> IntakeEntry? {
        guard let id = row.string("id"),
              let occurred = row.date("occurred_at_utc"),
              let dateString = row.string("local_date"),
              let localDate = LocalDate(iso: dateString),
              let amount = row.int("amount_ml"),
              let createdAt = row.date("created_at_utc") else { return nil }

        let source = EntrySource(rawValue: row.string("source") ?? "quickAdd") ?? .quickAdd
        let beverage = BeverageType(rawValue: row.string("beverage_type") ?? "water") ?? .water

        return IntakeEntry(
            id: id,
            occurredAtUTC: occurred,
            localDate: localDate,
            amountMl: amount,
            source: source,
            createdAtUTC: createdAt,
            deletedAtUTC: row.date("deleted_at_utc"),
            beverageType: beverage,
            hydrationFactor: row.double("hydration_factor") ?? 1.0,
            externalID: row.string("external_id")
        )
    }
}
