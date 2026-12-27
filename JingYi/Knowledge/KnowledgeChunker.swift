import Foundation

struct KnowledgeChunkingConfig: Equatable, Sendable {
    var targetMaxChars: Int
    var minChars: Int
    var hardMaxChars: Int
    var overlapMinChars: Int
    var overlapMaxChars: Int

    init(
        targetMaxChars: Int = 1000,
        minChars: Int = 600,
        hardMaxChars: Int = 1500,
        overlapMinChars: Int = 80,
        overlapMaxChars: Int = 120
    ) {
        self.targetMaxChars = targetMaxChars
        self.minChars = minChars
        self.hardMaxChars = hardMaxChars
        self.overlapMinChars = overlapMinChars
        self.overlapMaxChars = overlapMaxChars
    }
}

struct TextChunkDraft: Equatable, Sendable {
    let sectionTitle: String?
    let body: String
}

/// Markdown / TXT 分块纯函数（docs/04 §3.2）：
/// 按 #/## 标题分节 → 节内按空行拆段 → 合并小段到 600–1000 目标、硬上限 1500 字符 →
/// 优先按段落/句子边界切分 → 相邻块保留约 80–120 字符重叠。
enum KnowledgeChunker {

    static func chunk(
        markdown: String,
        documentTitle: String,
        config: KnowledgeChunkingConfig = KnowledgeChunkingConfig()
    ) -> [TextChunkDraft] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let sections = parseSections(normalized)
        var drafts: [TextChunkDraft] = []

        for section in sections {
            let paragraphs = extractParagraphs(from: section.lines)
            guard !paragraphs.isEmpty else { continue }
            let units = paragraphs.flatMap { splitIntoUnits($0, hardMax: config.hardMaxChars) }
            let rawChunks = pack(units: units, config: config)
            let overlapped = applyOverlap(to: rawChunks, config: config)
            for body in overlapped where !body.isEmpty {
                drafts.append(TextChunkDraft(sectionTitle: section.title, body: body))
            }
        }
        return drafts
    }

    // MARK: - Sections

    private struct Section {
        var title: String?
        var lines: [String]
    }

    private static func parseSections(_ text: String) -> [Section] {
        var sections: [Section] = []
        var current = Section(title: nil, lines: [])
        let lines = text.components(separatedBy: "\n")

        for line in lines {
            if let heading = headingText(of: line) {
                if current.lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    sections.append(current)
                }
                current = Section(title: heading, lines: [])
            } else {
                current.lines.append(line)
            }
        }
        if current.lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            sections.append(current)
        }
        return sections
    }

    private static func headingText(of line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix(while: { $0 == "#" })
        guard hashes.count >= 1, hashes.count <= 6 else { return nil }
        let remainder = trimmed.dropFirst(hashes.count)
        guard remainder.hasPrefix(" ") || remainder.hasPrefix("\t") else { return nil }
        let title = cleanInline(String(remainder)).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    // MARK: - Paragraphs

    private static func extractParagraphs(from lines: [String]) -> [String] {
        var paragraphs: [String] = []
        var buffer: [String] = []

        func flush() {
            guard !buffer.isEmpty else { return }
            let cleanedLines = buffer
                .map { cleanInline($0) }
                .filter { !$0.isEmpty }
            buffer.removeAll()
            guard !cleanedLines.isEmpty else { return }
            let joined = cleanedLines.joined(separator: " ")
            if !joined.isEmpty {
                paragraphs.append(joined)
            }
        }

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                buffer.append(line)
            }
        }
        flush()
        return paragraphs
    }

    private static func cleanInline(_ line: String) -> String {
        var text = line
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "`", with: "")

        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") {
            let remainder = trimmed.drop(while: { $0 == "#" })
            if remainder.hasPrefix(" ") || remainder.hasPrefix("\t") {
                text = String(remainder.drop(while: { $0 == " " || $0 == "\t" }))
            }
        }

        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // MARK: - Sentence units

    private static func splitIntoUnits(_ paragraph: String, hardMax: Int) -> [String] {
        guard paragraph.count > hardMax else { return [paragraph] }
        var units: [String] = []
        for sentence in splitSentences(paragraph) {
            if sentence.count <= hardMax {
                units.append(sentence)
            } else {
                units.append(contentsOf: hardSplit(sentence, limit: hardMax))
            }
        }
        return units.filter { !$0.isEmpty }
    }

    private static func splitSentences(_ text: String) -> [String] {
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？"]
        let closingChars: Set<Character> = ["\"", "”", "’", ")", "）", "]", "】"]
        let characters = Array(text)
        var result: [String] = []
        var current = ""
        var index = 0

        while index < characters.count {
            let character = characters[index]
            current.append(character)
            if terminators.contains(character) {
                var next = index + 1
                while next < characters.count, terminators.contains(characters[next]) || closingChars.contains(characters[next]) {
                    current.append(characters[next])
                    next += 1
                }
                let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty {
                    result.append(sentence)
                }
                current = ""
                index = next
                continue
            }
            index += 1
        }

        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            result.append(tail)
        }
        return result
    }

    private static func hardSplit(_ text: String, limit: Int) -> [String] {
        guard limit > 0 else { return [text] }
        let characters = Array(text)
        var result: [String] = []
        var index = 0
        while index < characters.count {
            let end = min(index + limit, characters.count)
            let piece = String(characters[index..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                result.append(piece)
            }
            index = end
        }
        return result
    }

    // MARK: - Packing

    private static func pack(units: [String], config: KnowledgeChunkingConfig) -> [String] {
        var chunks: [String] = []
        var current = ""
        // 为相邻块预留 overlap 预算（含一个换行分隔符），避免打包出无法再加重叠的满额块。
        // 单个不可再分的 unit 仍可接近 hardMax，此时由 applyOverlap 按剩余预算裁剪或跳过长重叠。
        let overlapReserve = max(0, config.overlapMaxChars) + 1
        let packMaxChars = max(config.minChars, config.hardMaxChars - overlapReserve)
        let targetLimit = min(config.targetMaxChars, packMaxChars)

        for unit in units where !unit.isEmpty {
            if current.isEmpty {
                current = unit
                continue
            }
            let combinedCount = current.count + 1 + unit.count
            let canAppend: Bool
            if combinedCount <= targetLimit {
                canAppend = true
            } else if combinedCount <= packMaxChars &&
                        (current.count < config.minChars || unit.count < config.overlapMinChars) {
                canAppend = true
            } else {
                canAppend = false
            }

            if canAppend {
                current += "\n" + unit
            } else {
                chunks.append(current)
                current = unit
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    // MARK: - Overlap

    private static func applyOverlap(to chunks: [String], config: KnowledgeChunkingConfig) -> [String] {
        guard chunks.count > 1 else { return chunks }
        var result: [String] = []
        var previousBody: String?

        for body in chunks {
            var finalBody = body
            if let previousBody {
                // 剩余硬上限预算 = hardMax - 当前块 - 1 个换行分隔符；不足 overlapMin 时不加重叠。
                // maxOverlap <= remainingBudget 保证 overlap + "\n" + body 一定不超过 hardMax。
                let remainingBudget = config.hardMaxChars - body.count - 1
                if remainingBudget >= config.overlapMinChars {
                    let maxOverlap = min(config.overlapMaxChars, remainingBudget)
                    if let overlap = overlapSuffix(from: previousBody, maxChars: maxOverlap, config: config) {
                        finalBody = overlap + "\n" + body
                    }
                }
            }
            result.append(finalBody)
            previousBody = body
        }
        return result
    }

    private static func overlapSuffix(
        from text: String,
        maxChars: Int,
        config: KnowledgeChunkingConfig
    ) -> String? {
        guard config.overlapMinChars >= 0,
              config.overlapMaxChars > 0,
              maxChars >= config.overlapMinChars,
              maxChars > 0,
              !text.isEmpty else {
            return nil
        }
        let characters = Array(text)
        let maxCount = min(maxChars, characters.count)
        guard maxCount >= config.overlapMinChars, maxCount > 0 else { return nil }
        var start = characters.count - maxCount
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？"]

        // 优先从句子边界开始，保留完整尾句。
        for index in start..<characters.count {
            if index > 0, terminators.contains(characters[index - 1]) {
                var candidateStart = index
                while candidateStart < characters.count, characters[candidateStart].isWhitespace {
                    candidateStart += 1
                }
                let length = characters.count - candidateStart
                if length >= config.overlapMinChars && length <= maxCount {
                    start = candidateStart
                    break
                }
            }
        }

        while start < characters.count, characters[start].isWhitespace {
            start += 1
        }

        // 回退到原始截断时，尽量不切在英文单词中间。
        if start > 0, start < characters.count,
           characters[start].isLetter, characters[start - 1].isLetter {
            var advanced = start
            while advanced < characters.count, characters[advanced].isLetter || characters[advanced].isNumber {
                advanced += 1
            }
            if characters.count - advanced >= config.overlapMinChars {
                start = advanced
            }
        }

        while start < characters.count, characters[start].isWhitespace {
            start += 1
        }
        guard start < characters.count else { return nil }
        let overlap = String(characters[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !overlap.isEmpty,
              overlap.count >= config.overlapMinChars,
              overlap.count <= maxChars else {
            return nil
        }
        return overlap
    }
}
