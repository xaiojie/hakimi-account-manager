import Foundation
import ServiceManagement

public enum LoginItemState: String, Sendable, Equatable {
    case enabled
    case requiresApproval
    case disabled
    case unsupported

    public var statusDescription: String {
        switch self {
        case .enabled: return "已开启开机自启"
        case .requiresApproval: return "需在「系统设置 → 登录项」中允许"
        case .disabled: return "未开启"
        case .unsupported: return "需从 .app 安装包运行后启用"
        }
    }
}

public enum LoginItemError: LocalizedError {
    case notAppBundle
    case updateFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAppBundle:
            return "当前并非从 .app 应用包启动，请先将应用拖入「应用程序」文件夹后再开启开机自启。"
        case .updateFailed(let detail):
            return "更新开机自启设置失败：\(detail)"
        }
    }
}

/// Manages macOS native Launch-at-Login registration via `SMAppService.mainApp`.
public enum LoginItemService {
    public static var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public static func currentState() -> LoginItemState {
        guard isRunningFromAppBundle else { return .unsupported }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    public static func setEnabled(_ enabled: Bool) throws -> LoginItemState {
        guard isRunningFromAppBundle else {
            throw LoginItemError.notAppBundle
        }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                    try SMAppService.mainApp.unregister()
                }
            }
            return currentState()
        } catch {
            throw LoginItemError.updateFailed(error.localizedDescription)
        }
    }
}
