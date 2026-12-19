import Foundation

/// macOS 对辅助功能（AX / TCC Accessibility）权限的命名和授权流程随版本变化：
/// - macOS 26 及更早：辅助功能，勾选开关或把 App 拖入列表；
/// - macOS 27.0–27.2：设备控制和数据访问，仍是列表授权；
/// - macOS 27.3 及以后：系统与 App 保护覆盖，需要点 +、选择最近请求的 App、
///   覆盖系统保护、确认警告并完成认证。
enum AccessibilityPermissionEra: Equatable, CaseIterable {
    case accessibility
    case deviceControlAndDataAccess
    case systemAndAppProtectionOverride

    static func resolve(operatingSystemVersion version: OperatingSystemVersion) -> Self {
        if version.majorVersion >= 28 {
            return .systemAndAppProtectionOverride
        }
        if version.majorVersion == 27 {
            return version.minorVersion >= 3
                ? .systemAndAppProtectionOverride
                : .deviceControlAndDataAccess
        }
        return .accessibility
    }

    static func current(processInfo: ProcessInfo = .processInfo) -> Self {
        resolve(operatingSystemVersion: processInfo.operatingSystemVersion)
    }

    func systemName(isEnglish: Bool) -> String {
        switch self {
        case .accessibility:
            return isEnglish ? "Accessibility" : "辅助功能"
        case .deviceControlAndDataAccess:
            return isEnglish ? "Device Control and Data Access" : "设备控制和数据访问"
        case .systemAndAppProtectionOverride:
            return isEnglish ? "System & App Protection Override" : "系统与 App 保护覆盖"
        }
    }

    /// 应用内用于权限行和提示的完整名称；旧版系统只显示“辅助功能”，
    /// 改名后的系统保留“辅助功能”以便老用户对应，同时给出该系统版本的当前名称。
    func displayTitle(isEnglish: Bool) -> String {
        let name = systemName(isEnglish: isEnglish)
        switch self {
        case .accessibility:
            return name
        case .deviceControlAndDataAccess, .systemAndAppProtectionOverride:
            return isEnglish ? "Accessibility (new name: \(name))" : "辅助功能（新名称：\(name)）"
        }
    }

    var usesProtectionOverrideGuide: Bool {
        self == .systemAndAppProtectionOverride
    }
}
