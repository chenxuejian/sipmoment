import Foundation
import SipMomentKit

/// 数据目录解析：默认走 `~/Library/Application Support/SipMoment`，可用 `SIPMOMENT_DATA_DIR` 覆盖。
enum AppPathsTests {

    static var suite: TestSuite {
        TestSuite(name: "AppPaths", cases: [
            TestCase(name: "未设置 SIPMOMENT_DATA_DIR 时使用 Application Support 下的 SipMoment 目录") {
                unsetenv("SIPMOMENT_DATA_DIR")
                let paths = AppPaths.standard()
                try expect(paths.baseDirectory.path.hasSuffix("Application Support/SipMoment"),
                           "实际路径：\(paths.baseDirectory.path)")
                try expect(paths.databaseURL.lastPathComponent == "sipmoment.sqlite")
                try expect(paths.backupsDirectory.lastPathComponent == "Backups")
            },

            TestCase(name: "SIPMOMENT_DATA_DIR 覆盖标准目录（供 UI 走查隔离数据）") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sipmoment-paths-\(UUID().uuidString)", isDirectory: true)
                setenv("SIPMOMENT_DATA_DIR", tmp.path, 1)
                defer { unsetenv("SIPMOMENT_DATA_DIR") }

                let paths = AppPaths.standard()
                try expectEqual(paths.baseDirectory.path, tmp.path)
                try expectEqual(paths.databaseURL.path, tmp.appendingPathComponent("sipmoment.sqlite").path)
                try expectEqual(paths.backupsDirectory.path, tmp.appendingPathComponent("Backups").path)
            },
        ])
    }
}
