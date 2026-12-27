import Foundation

struct ParsedAnswer: Equatable, Sendable {
    /// nil = 还没解析到有效 `<use>` 标签，UI 不显示来源标签。
    var mode: AnswerSourceMode?
    var sourceIDs: [String]
    /// 仅 finish 校验后映射得到。
    var sourceTitles: [String]
    var chinese: String
    var english: String
    /// 仅供日志/测试，不显示给使用者。
    var warning: String?

    init(
        mode: AnswerSourceMode? = nil,
        sourceIDs: [String] = [],
        sourceTitles: [String] = [],
        chinese: String = "",
        english: String = "",
        warning: String? = nil
    ) {
        self.mode = mode
        self.sourceIDs = sourceIDs
        self.sourceTitles = sourceTitles
        self.chinese = chinese
        self.english = english
        self.warning = warning
    }
}

/// 逐字符安全的回答标签解析器（docs/05 §5）。
/// 每次 `ingest` 返回完整当前正文；UI 直接替换，不累加 delta。
struct AnswerTagParser {
    private static let knownTags: [String] = [
        "<use>", "</use>", "<sources>", "</sources>", "<zh>", "</zh>", "<en>", "</en>"
    ]

    private var raw: String = ""

    init() {}

    mutating func reset() {
        raw = ""
    }

    mutating func ingest(_ delta: String) -> ParsedAnswer {
        raw += delta
        return Self.parsePartial(raw)
    }

    /// 流结束后必须调用：校验来源并在需要时降级。幂等，不修改累积的 raw。
    mutating func finish(validSourceIDs: Set<String>, titles: [String: String]) -> ParsedAnswer {
        var warnings: [String] = []
        var result = Self.parsePartial(raw)
        if let warning = result.warning, !warning.isEmpty {
            warnings.append(warning)
        }

        // 1. 过滤来源 ID：只保留本次候选里的 ID；去重保序；最多 3 个
        let normalizedValid = Set(validSourceIDs.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        })
        var filteredIDs: [String] = []
        var invalidIDs: [String] = []
        for id in result.sourceIDs {
            if normalizedValid.contains(id) {
                if !filteredIDs.contains(id) {
                    filteredIDs.append(id)
                }
            } else {
                invalidIDs.append(id)
            }
        }
        if !invalidIDs.isEmpty {
            warnings.append("忽略无效来源：\(invalidIDs.joined(separator: ","))")
        }
        if filteredIDs.count > 3 {
            filteredIDs = Array(filteredIDs.prefix(3))
            warnings.append("来源超过 3 个，已截断")
        }

        // 2. 来源策略降级
        var mode = result.mode
        switch mode {
        case .none:
            mode = .general
            filteredIDs = []
            warnings.append("未解析到有效 <use> 标签，按 general 处理")
        case .some(.general):
            filteredIDs = []
        case .some(.prepared), .some(.mixed):
            if filteredIDs.isEmpty {
                warnings.append("\(mode?.rawValue ?? "") 缺少合法来源，降级为 general")
                mode = .general
            }
        }

        result.mode = mode
        result.sourceIDs = filteredIDs

        // 3. sourceTitles 仅由合法来源映射，去重保序
        if mode == .general || filteredIDs.isEmpty {
            result.sourceTitles = []
        } else {
            var mappedTitles: [String] = []
            for id in filteredIDs {
                if let title = titles[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty,
                   !mappedTitles.contains(title) {
                    mappedTitles.append(title)
                }
            }
            result.sourceTitles = mappedTitles
        }

        // 4. 正文校验
        if result.chinese.isEmpty && result.english.isEmpty {
            // 容错：把 raw 去掉已知标签后的纯文本作为正文
            if let fallback = Self.fallbackPlainText(from: raw), !fallback.isEmpty {
                if Self.containsCJK(fallback) {
                    result.chinese = fallback
                } else {
                    result.english = fallback
                }
                result.mode = .general
                result.sourceIDs = []
                result.sourceTitles = []
                warnings.append("回答正文缺失，使用容错纯文本")
            }
        } else if result.chinese.isEmpty || result.english.isEmpty {
            warnings.append("回答缺少中文或英文")
        }

        result.warning = warnings.isEmpty ? nil : warnings.joined(separator: "; ")
        return result
    }

    // MARK: - Partial parsing

    private static func parsePartial(_ raw: String) -> ParsedAnswer {
        let text = stripOpeningFence(raw)
        var result = ParsedAnswer()
        var warnings: [String] = []

        // <use>
        result.mode = firstValidUseMode(in: text)

        // <sources>
        if let content = firstTagContent(in: text, open: "<sources>", close: "</sources>") {
            let separators = CharacterSet(charactersIn: ",，").union(.whitespacesAndNewlines)
            let tokens = content.components(separatedBy: separators)
            var ids: [String] = []
            for token in tokens {
                let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.lowercased() == "none" {
                    continue
                }
                let upper = trimmed.uppercased()
                if isPromptID(upper) {
                    ids.append(upper)
                } else {
                    warnings.append("忽略非法来源标识：\(trimmed)")
                }
            }
            result.sourceIDs = ids
        }

        // <zh>：取到最早的 </zh> 或 <en> 或末尾
        if let zhOpen = text.range(of: "<zh>") {
            let searchRange = zhOpen.upperBound..<text.endIndex
            let closeZh = text.range(of: "</zh>", range: searchRange)
            let openEn = text.range(of: "<en>", range: searchRange)
            let endIndex: String.Index
            switch (closeZh, openEn) {
            case let (close?, en?):
                endIndex = min(close.lowerBound, en.lowerBound)
            case let (close?, nil):
                endIndex = close.lowerBound
            case let (nil, en?):
                endIndex = en.lowerBound
            case (nil, nil):
                endIndex = text.endIndex
            }
            result.chinese = cleanupContent(String(text[zhOpen.upperBound..<endIndex]))
        }

        // <en>：取到 </en> 或末尾
        if let enOpen = text.range(of: "<en>") {
            let searchRange = enOpen.upperBound..<text.endIndex
            let closeEn = text.range(of: "</en>", range: searchRange)
            let endIndex = closeEn?.lowerBound ?? text.endIndex
            result.english = cleanupContent(String(text[enOpen.upperBound..<endIndex]))
        }

        if !warnings.isEmpty {
            result.warning = warnings.joined(separator: "; ")
        }
        return result
    }

    /// 取第一个完整且合法的 `<use>…</use>`。
    private static func firstValidUseMode(in text: String) -> AnswerSourceMode? {
        var searchStart = text.startIndex
        while let openRange = text.range(of: "<use>", range: searchStart..<text.endIndex) {
            guard let closeRange = text.range(of: "</use>", range: openRange.upperBound..<text.endIndex) else {
                return nil
            }
            let inner = text[openRange.upperBound..<closeRange.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if let mode = AnswerSourceMode(rawValue: inner) {
                return mode
            }
            searchStart = closeRange.upperBound
        }
        return nil
    }

    private static func firstTagContent(in text: String, open: String, close: String) -> String? {
        guard let openRange = text.range(of: open) else { return nil }
        guard let closeRange = text.range(of: close, range: openRange.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[openRange.upperBound..<closeRange.lowerBound])
    }

    private static func isPromptID(_ token: String) -> Bool {
        guard token.hasPrefix("P") else { return false }
        let digits = token.dropFirst()
        guard !digits.isEmpty else { return false }
        return digits.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    // MARK: - Fence / content cleanup

    /// 如果 raw 以 ``` 围栏开头，跳过围栏行；围栏还没换行时先不把任何内容当正文。
    private static func stripOpeningFence(_ raw: String) -> String {
        let leadingTrimmed = raw.drop(while: { $0.isWhitespace })
        guard leadingTrimmed.hasPrefix("```") else { return raw }
        guard let newlineIndex = leadingTrimmed.firstIndex(where: { $0 == "\n" || $0 == "\r" }) else {
            return ""
        }
        var next = leadingTrimmed.index(after: newlineIndex)
        if leadingTrimmed[newlineIndex] == "\r",
           next < leadingTrimmed.endIndex,
           leadingTrimmed[next] == "\n" {
            next = leadingTrimmed.index(after: next)
        }
        return String(leadingTrimmed[next...])
    }

    private static func cleanupContent(_ input: String) -> String {
        var text = input
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        text = removeHeadingMarkers(text)
        text = text.replacingOccurrences(of: "**", with: "")
        text = stripTrailingFence(text)
        text = stripTrailingPartialTags(text)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text
    }

    /// 轻微清理：仅去掉行首 `# `（含多级 # 后接空格）。
    private static func removeHeadingMarkers(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let cleaned = lines.map { line -> String in
            guard line.hasPrefix("#") else { return line }
            let hashes = line.prefix(while: { $0 == "#" })
            let remainder = line.dropFirst(hashes.count)
            if remainder.hasPrefix(" ") {
                return String(remainder.drop(while: { $0 == " " }))
            }
            return line
        }
        return cleaned.joined(separator: "\n")
    }

    /// 去掉正文末尾恰好是 ``` 的围栏行（模型偶尔把整体输出包在代码块里）。
    private static func stripTrailingFence(_ input: String) -> String {
        var text = input
        while true {
            let lines = text.components(separatedBy: "\n")
            guard !lines.isEmpty else { break }
            let last = lines[lines.count - 1]
            let trimmedLast = last.trimmingCharacters(in: .whitespaces)
            let shouldDrop = trimmedLast == "```" || (trimmedLast.isEmpty && lines.count > 1)
            guard shouldDrop else { break }
            let next = lines.dropLast().joined(separator: "\n")
            guard next != text else { break }
            text = next
        }
        return text
    }

    /// 只剥离尾部「恰好是已知标签严格前缀」的片段（如 `<`、`</z`、`</en`），区分大小写。
    private static func stripTrailingPartialTags(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            var matchedLength = 0
            for tag in knownTags {
                let characters = Array(tag)
                guard characters.count > 1 else { continue }
                for length in 1..<characters.count {
                    let prefix = String(characters[0..<length])
                    if text.hasSuffix(prefix) {
                        matchedLength = max(matchedLength, length)
                    }
                }
            }
            guard matchedLength > 0 else { break }
            text.removeLast(matchedLength)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    // MARK: - Fallback

    private static func fallbackPlainText(from raw: String) -> String? {
        var text = stripOpeningFence(raw)
        text = removeTagBlocks(text, open: "<use>", close: "</use>")
        text = removeTagBlocks(text, open: "<sources>", close: "</sources>")
        for tag in knownTags {
            text = text.replacingOccurrences(of: tag, with: "")
        }
        let cleaned = cleanupContent(text)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func removeTagBlocks(_ text: String, open: String, close: String) -> String {
        var result = text
        while let openRange = result.range(of: open),
              let closeRange = result.range(of: close, range: openRange.upperBound..<result.endIndex) {
            result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
        }
        return result
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x303F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
                return true
            default:
                return false
            }
        }
    }
}
