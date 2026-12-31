import Foundation

/// 开发 / 测试预览环境识别。
///
/// 正式环境（正常启动、无任何调试环境变量）下：
/// - 全屏强弹窗每日最多展示 `strictDailyCap` 次（默认 8 次），达上限后降级为普通通知；
/// - 每次强弹窗（合并弹窗按一次计）写入 `escalated` 事件并计入当日次数。
///
/// 开发阶段（以下任一条件命中）下：
/// - 强弹窗测试不计入每日配额：不受日上限拦截，写入的 `escalated` 事件以
///   `reason = "devPreview"` 标记，计数 / 重启恢复 / 日汇总均排除这些记录；
/// - 其余触发与限频逻辑保持不变：仍按检查点 → 通知 → 升级延迟 → 静默链 → 合并 /
///   公平仲裁 / 按任务最小间隔 / 合并最小间隔展示。
///
/// 判定规则（`isActive(in:)`，纯函数便于单测）：
/// - `SIPMOMENT_DEV_PREVIEW=1`：显式开启开发预览；
/// - 设置了 `SIPMOMENT_DATA_DIR`：走查 / 回归脚本的隔离数据目录；
/// - 任一 `SIPMOMENT_DEBUG_*` 环境变量：既有调试入口（popover / settings / fullscreen / batch …）。
public enum DevPreview {

    /// 显式开发预览开关（值非空且不是 `0` / `false` 即生效）。
    public static let environmentKey = "SIPMOMENT_DEV_PREVIEW"

    /// 开发预览强弹窗写入 `reminder_events.reason` 的标记；计数 / 恢复 / 日汇总据此排除。
    public static let escalatedEventReason = "devPreview"

    public static func isActive(in environment: [String: String]) -> Bool {
        if let flag = environment[environmentKey]?.lowercased().trimmingCharacters(in: .whitespaces),
           !flag.isEmpty, flag != "0", flag != "false" {
            return true
        }
        if let dir = environment["SIPMOMENT_DATA_DIR"], !dir.isEmpty {
            return true
        }
        return environment.keys.contains { $0.hasPrefix("SIPMOMENT_DEBUG_") }
    }

    /// 当前进程是否处于开发 / 测试预览环境。
    public static var current: Bool {
        isActive(in: ProcessInfo.processInfo.environment)
    }

    /// `escalated` 事件是否来自开发预览（不计入正式额度）。
    public static func isDevPreviewEscalation(reason: String?) -> Bool {
        reason == escalatedEventReason
    }
}
