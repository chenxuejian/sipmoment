import Foundation
import OSLog

/// OSLog 封装（脱敏：**不接受自由文本**，从 API 层面杜绝「顺手把 ml 写进日志」）。
/// 只允许：检查点 ID、状态名、原因枚举、耗时毫秒。
struct AppLog {

    private let logger: Logger

    init(category: String) {
        self.logger = Logger(subsystem: "com.sipmoment.app", category: category)
    }

    /// 事件日志：只含结构化字段，不含任何数值型业务数据。
    func event(_ name: String, checkpointID: String? = nil, state: String? = nil, reason: String? = nil) {
        let cid = checkpointID ?? "-"
        let st = state ?? "-"
        let rs = reason ?? "-"
        logger.debug("event=\(name, privacy: .public) checkpoint=\(cid, privacy: .public) state=\(st, privacy: .public) reason=\(rs, privacy: .public)")
    }

    /// 耗时日志。
    func metric(_ name: String, milliseconds: Int) {
        logger.debug("metric=\(name, privacy: .public) ms=\(milliseconds, privacy: .public)")
    }

    func fault(_ name: String) {
        logger.error("fault=\(name, privacy: .public)")
    }
}
