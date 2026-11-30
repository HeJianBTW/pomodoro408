import Foundation

public enum Subject408: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case DS
    case CO
    case OS
    case CN
    case GENERAL

    public var id: String { rawValue }

    public static let coreSubjects: [Subject408] = [.DS, .CO, .OS, .CN]

    public var isCore408: Bool {
        self != .GENERAL
    }

    public var displayNameZh: String {
        switch self {
        case .DS: return "数据结构"
        case .CO: return "计算机组成原理"
        case .OS: return "操作系统"
        case .CN: return "计算机网络"
        case .GENERAL: return "综合 / 真题 / 复盘"
        }
    }

    public var shortNameZh: String {
        switch self {
        case .DS: return "数据结构"
        case .CO: return "计组"
        case .OS: return "操作系统"
        case .CN: return "计网"
        case .GENERAL: return "综合"
        }
    }
}
