import Foundation

public enum CustomTaskResolver {
    public static let defaultPresetTasks: [String] = [
        "VibeCoding",
        "408 OS",
        "数据结构",
        "计网",
        "计组"
    ]

    public static func inferSubject(for taskName: String) -> Subject408 {
        let trimmed = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .GENERAL }

        let asciiTokens = extractAsciiTokens(from: trimmed)

        if trimmed.contains("数据结构") || asciiTokens.contains("DS") {
            return .DS
        }
        if trimmed.contains("计组") || trimmed.contains("组成原理") || asciiTokens.contains("CO") {
            return .CO
        }
        if trimmed.contains("操作系统") || asciiTokens.contains("OS") {
            return .OS
        }
        if trimmed.contains("计网") || trimmed.contains("计算机网络") || asciiTokens.contains("CN") {
            return .CN
        }
        return .GENERAL
    }

    public static func displayName(topicTag: String?, subject: Subject408) -> String {
        if let tag = topicTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            return tag
        }
        return subject.shortNameZh
    }

    private static func extractAsciiTokens(from text: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isAsciiAlphaNum = (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
            if isAsciiAlphaNum {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.insert(current.uppercased())
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.insert(current.uppercased())
        }
        return tokens
    }
}
