import Foundation
import AppKit
import ServiceManagement

/// 登录项。**状态永远以系统查询结果为准**，不以本地布尔为准（P0-10）。
final class LaunchAtLoginService {

    enum Status: Equatable {
        case enabled
        case notRegistered
        case requiresApproval
        case notFound
        case unknown(String)

        var displayName: String {
            switch self {
            case .enabled: return "已开启"
            case .notRegistered: return "未开启"
            case .requiresApproval: return "需要你在「系统设置 → 通用 → 登录项」中允许"
            case .notFound: return "系统未找到登录项"
            case .unknown(let message): return message
            }
        }

        var isEnabled: Bool {
            if case .enabled = self { return true }
            return false
        }
    }

    /// 读取系统真实状态（macOS 13+ 的 `SMAppService.mainApp`）。
    var status: Status {
        let service = SMAppService.mainApp
        switch service.status {
        case .enabled: return .enabled
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .unknown("未知状态")
        }
    }

    var isEnabled: Bool { status.isEnabled }

    /// 注册 / 注销。返回 nil 表示成功，返回字符串是错误说明（显示在设置页 / 诊断页，不崩）。
    func setEnabled(_ enabled: Bool) -> String? {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
            }
            return nil
        } catch {
            return "登录项设置失败：\(error.localizedDescription)（从 dist/ 直接运行时系统可能拒绝注册，把 App 拖进「应用程序」文件夹后重试）"
        }
    }

    /// 打开系统设置 → 登录项（引导用）。
    func openSystemSettingsLoginItems() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
