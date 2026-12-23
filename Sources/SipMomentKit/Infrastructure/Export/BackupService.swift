import Foundation

/// 每日 `VACUUM INTO` 快照，保留最近 3 份。本地、无网络。
public final class BackupService {

    public static let keepCount = 3

    private let database: Database
    private let paths: AppPaths
    private let calendar: Calendar

    public init(database: Database, paths: AppPaths, calendar: Calendar) {
        self.database = database
        self.paths = paths
        self.calendar = calendar
    }

    public func backupURL(for date: LocalDate) -> URL {
        paths.backupsDirectory.appendingPathComponent("sipmoment-\(date.iso.replacingOccurrences(of: "-", with: "")).sqlite")
    }

    /// 当天还没备份过才做。
    @discardableResult
    public func backupIfNeeded(today: LocalDate) -> URL? {
        let url = backupURL(for: today)
        if FileManager.default.fileExists(atPath: url.path) { return nil }
        do {
            try FileManager.default.createDirectory(at: paths.backupsDirectory, withIntermediateDirectories: true)
            try database.vacuumInto(path: url.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            prune(keep: BackupService.keepCount)
            return url
        } catch {
            AppLog(category: "backup").event("backupFailed")
            return nil
        }
    }

    public func listBackups() -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: paths.backupsDirectory,
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items
            .filter { $0.lastPathComponent.hasPrefix("sipmoment-") && $0.pathExtension == "sqlite" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public func prune(keep: Int) {
        let items = listBackups()
        guard items.count > keep else { return }
        for url in items.dropFirst(keep) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func latestBackup() -> URL? {
        listBackups().first
    }

    public var latestBackupDate: Date? {
        guard let url = latestBackup() else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 把最新备份反拷回数据库路径（损坏恢复用，调用前需保证数据库已关闭）。
    public static func restoreLatestBackup(paths: AppPaths) -> Bool {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: paths.backupsDirectory,
                                                      includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) else { return false }
        let candidates = items
            .filter { $0.lastPathComponent.hasPrefix("sipmoment-") && $0.pathExtension == "sqlite" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        guard let latest = candidates.first else { return false }
        do {
            if fm.fileExists(atPath: paths.databaseURL.path) {
                try fm.removeItem(at: paths.databaseURL)
            }
            try fm.copyItem(at: latest, to: paths.databaseURL)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.databaseURL.path)
            return true
        } catch {
            return false
        }
    }
}
