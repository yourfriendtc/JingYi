import Foundation

/// 已从讯飞 `recognition_results.text`（Base64 + JSON）解码出的归一化识别片段。
/// 真实字段结构（ws/pgs/rg/sub_end/ls）以讯飞控制台文档与真实响应为准；M2 的 wire decoder
/// 负责把真实 JSON 映射为本类型，并生成句身份 `sentenceKey`。
/// `rg` 约定为当前英文的 `[start, end)` Character 区间。
struct XunfeiRecognitionFragment: Equatable, Sendable {
    /// 句身份：同一句的识别与翻译片段必须使用相同 key；不同句必须不同。
    /// 由 M2 wire decoder 从协议句标识/句序生成（M1 尚未验证真实字段，合成 fixture 使用 "s1"/"s2"）。
    var sentenceKey: String
    var text: String
    /// "apd"（追加）或 "rpl"（替换）。
    var pgs: String?
    /// `pgs == "rpl"` 时被替换的 Character 区间 `[start, end)`。
    var rg: [Int]?
    /// 本句识别完成（sub_end / is_final 语义）。
    var isFinal: Bool
    /// 流结束（ls）。
    var isLast: Bool

    init(
        sentenceKey: String,
        text: String,
        pgs: String? = nil,
        rg: [Int]? = nil,
        isFinal: Bool = false,
        isLast: Bool = false
    ) {
        self.sentenceKey = sentenceKey
        self.text = text
        self.pgs = pgs
        self.rg = rg
        self.isFinal = isFinal
        self.isLast = isLast
    }
}

/// 已从讯飞 `streamtrans_results.text` 解码出的归一化翻译片段。`dst` 为当前句译文快照。
struct XunfeiTranslationFragment: Equatable, Sendable {
    /// 句身份：与同句识别片段一致。新句开始后迟到的旧句译文凭旧 key 归并回旧句，绝不进入新句。
    var sentenceKey: String
    var src: String?
    var dst: String
    var isFinal: Bool

    init(sentenceKey: String, src: String? = nil, dst: String, isFinal: Bool = false) {
        self.sentenceKey = sentenceKey
        self.src = src
        self.dst = dst
        self.isFinal = isFinal
    }
}

/// `mergeRecognition` 的结果：非法 rpl 必须可被调用方识别并整帧忽略。
enum RecognitionMergeOutcome: Equatable, Sendable {
    case merged(String)
    case rejectedReplacement
}

/// 纯值类型结果合并器（docs/03 §2.4）：按句身份 `sentenceKey` 维护句子状态机。
///
/// 规则：
/// - 识别与翻译按 `sentenceKey` 合并到同一句；同一句共享稳定 caption id，下一句换新 id。
/// - 禁止按文本相同忽略 final：同文本但不同 `sentenceKey` 的两句必须各自 final。
/// - 已 final / 已关闭的句子（`closedKeys`）收到的迟到、重复片段按句身份丢弃。
/// - 新句开始后，旧句若尚未成句则转入 `draining`（等待迟到译文或对齐窗口）：
///   旧句的迟到译文按旧 key 归并回旧句，绝不进入当前新句；旧句 final 仍会在自身完成或窗口到期时发出。
/// - 非法 `rpl`（缺 rg、长度非 2、start < 0、end < start、end 越界）整帧忽略，不改变状态、不设置 final。
/// - 翻译 `dst` 视为当前句译文快照，绝不把两次 `dst` 直接拼接。
/// - `ls`（最后一句标记）只关闭该句识别流（`recognitionClosed`），不再立刻强发 final：同一帧稍后到达的
///   同句译文 final 仍可补齐中文；迟迟不到时由对齐窗口（`tick`）或显式 `finish()` 成句。
struct XunfeiResultAssembler {
    static let defaultAlignmentWindow: TimeInterval = 0.25

    let alignmentWindow: TimeInterval

    private struct SentenceState {
        let key: String
        var id: UUID? = nil
        var english: String = ""
        var chinese: String = ""
        var englishFinal: Bool = false
        var chineseFinal: Bool = false
        var englishFinalAt: Date? = nil
        var recognitionClosed: Bool = false
        var lastEmitted: CaptionSnapshot? = nil
    }

    /// 最新句：接收识别与翻译更新，可发射 partial。
    private var current: SentenceState?
    /// 已开始新句、但仍在等待迟到译文/对齐窗口的旧句（旧 → 新）；只按 key 接收旧句片段，不接收新句内容。
    private var draining: [SentenceState] = []
    /// 已 final / 已关闭的句 key；迟到与重复片段按此丢弃（不比较文本）。
    private var closedKeys: Set<String> = []

    init(alignmentWindow: TimeInterval = XunfeiResultAssembler.defaultAlignmentWindow) {
        self.alignmentWindow = max(0, alignmentWindow)
    }

    /// 当前句的英文（测试/诊断用）。
    var english: String { current?.english ?? "" }
    /// 当前句的中文（测试/诊断用）。
    var chinese: String { current?.chinese ?? "" }
    /// 当前句的稳定 caption id（测试/诊断用）。
    var currentID: UUID? { current?.id }
    /// 当前句的句身份（测试/诊断用）。
    var currentSentenceKey: String? { current?.key }
    /// 正在等待迟到译文/对齐窗口的旧句数量（测试/诊断用）。
    var drainingCount: Int { draining.count }

    // MARK: - Recognition

    mutating func ingestRecognition(_ fragment: XunfeiRecognitionFragment, now: Date) -> [CaptionSnapshot] {
        let key = fragment.sentenceKey

        // 已关闭句（发过 final）：按句身份丢弃迟到/重复片段。
        if closedKeys.contains(key) {
            return []
        }

        // 已收到 ls 的当前句：识别流封闭，后续任何识别片段（迟到/重复）都忽略，但译文仍可补齐。
        if current?.key == key, current?.recognitionClosed == true {
            return []
        }

        let incoming = Self.normalizeWhitespace(fragment.text)
        let requestsReplacement = fragment.pgs?.lowercased() == "rpl"

        // 旧句（draining）的迟到识别：按 key 归并回旧句，绝不进入当前新句。
        if let index = drainingIndex(for: key) {
            if draining[index].recognitionClosed {
                return []
            }
            if requestsReplacement {
                guard Self.isValidReplacement(rg: fragment.rg, currentCharacterCount: draining[index].english.count) else {
                    return []
                }
            }
            let hasContent = requestsReplacement || !incoming.isEmpty
            if !hasContent && !fragment.isFinal && !fragment.isLast {
                return []
            }
            var sentence = draining[index]
            if hasContent {
                switch Self.mergeRecognition(
                    current: sentence.english,
                    incoming: incoming,
                    pgs: fragment.pgs,
                    rg: fragment.rg
                ) {
                case .merged(let text):
                    sentence.english = text
                case .rejectedReplacement:
                    return []
                }
            }
            let hasText = !sentence.english.isEmpty || !sentence.chinese.isEmpty
            if (fragment.isFinal || fragment.isLast), hasText, !sentence.englishFinal {
                sentence.englishFinal = true
                sentence.englishFinalAt = now
            }
            if fragment.isLast {
                sentence.recognitionClosed = true
            }
            draining[index] = sentence
            if sentence.englishFinal && sentence.chineseFinal {
                return finalizeDraining(at: index)
            }
            return []
        }

        let isKnownSentence = current?.key == key

        // 非法 rpl 整帧忽略：不合并、不切换句子、不设置 final、不触发对齐。
        if requestsReplacement {
            let targetEnglish: String
            if let active = current, active.key == key {
                targetEnglish = active.english
            } else {
                targetEnglish = ""
            }
            guard Self.isValidReplacement(rg: fragment.rg, currentCharacterCount: targetEnglish.count) else {
                return []
            }
        }

        let hasContent = requestsReplacement || !incoming.isEmpty

        // 空的无标记帧：忽略。
        if !hasContent && !fragment.isFinal && !fragment.isLast {
            return []
        }
        // 新的（未建状态的）句子的空 final：忽略，避免造出空句。
        if !hasContent && !fragment.isLast && !isKnownSentence {
            return []
        }
        // 流结束标记且没有归属到新内容：收尾所有未完成句（旧句在前）。
        if fragment.isLast && !hasContent && !isKnownSentence {
            return finish()
        }

        var events: [CaptionSnapshot] = []

        // 新句开始：旧句若不满足立刻成句条件，则转入 draining 等待迟到译文/对齐窗口，不丢旧句译文。
        if let active = current, active.key != key {
            events.append(contentsOf: retireCurrent(now: now))
        }

        var sentence: SentenceState
        if let active = current {
            sentence = active
        } else {
            sentence = SentenceState(key: key)
        }

        if hasContent {
            switch Self.mergeRecognition(
                current: sentence.english,
                incoming: incoming,
                pgs: fragment.pgs,
                rg: fragment.rg
            ) {
            case .merged(let text):
                sentence.english = text
            case .rejectedReplacement:
                // 入口已校验；防御性忽略整个片段（不设置 final）。
                return events
            }
        }

        let hasText = !sentence.english.isEmpty || !sentence.chinese.isEmpty
        if fragment.isFinal || fragment.isLast, hasText {
            if !sentence.englishFinal {
                sentence.englishFinal = true
                sentence.englishFinalAt = now
            }
        }
        if fragment.isLast {
            // ls 只表示识别流到达最后一句：若同句译文已 final 则立刻按句序成句；
            // 否则保留句子等待同帧/后续帧的译文 final（或对齐窗口 / finish()），不提前关闭句 key。
            sentence.recognitionClosed = true
            current = sentence
            if sentence.englishFinal && sentence.chineseFinal {
                events.append(contentsOf: emitOrFinalize(now: now))
            }
            return events
        }
        current = sentence
        events.append(contentsOf: emitOrFinalize(now: now))
        return events
    }

    // MARK: - Translation

    mutating func ingestTranslation(_ fragment: XunfeiTranslationFragment, now: Date) -> [CaptionSnapshot] {
        let key = fragment.sentenceKey

        // 新句开始后迟到的旧句译文：按句身份丢弃，绝不进入当前新句。
        if closedKeys.contains(key) {
            return []
        }

        let incoming = Self.normalizeWhitespace(fragment.dst)

        // 旧句（draining）的迟到译文：归并回旧句自身；就绪时发旧句 final，不进入当前新句。
        if let index = drainingIndex(for: key) {
            if incoming.isEmpty && !fragment.isFinal {
                return []
            }
            var sentence = draining[index]
            if !incoming.isEmpty {
                sentence.chinese = Self.mergeTranslation(current: sentence.chinese, incoming: incoming)
            }
            if fragment.isFinal, (!sentence.chinese.isEmpty || !sentence.english.isEmpty) {
                sentence.chineseFinal = true
            }
            draining[index] = sentence
            if sentence.englishFinal && sentence.chineseFinal {
                return finalizeDraining(at: index)
            }
            return []
        }

        let isKnownSentence = current?.key == key

        if incoming.isEmpty {
            if !fragment.isFinal {
                return []
            }
            if !isKnownSentence {
                return []
            }
        }

        var events: [CaptionSnapshot] = []

        // 不同句身份：旧句转入 draining（或立刻成句），为新句建状态。
        if let active = current, active.key != key {
            events.append(contentsOf: retireCurrent(now: now))
        }

        var sentence: SentenceState
        if let active = current {
            sentence = active
        } else {
            sentence = SentenceState(key: key)
        }

        if !incoming.isEmpty {
            sentence.chinese = Self.mergeTranslation(current: sentence.chinese, incoming: incoming)
        }

        if fragment.isFinal, (!sentence.chinese.isEmpty || !sentence.english.isEmpty) {
            sentence.chineseFinal = true
        }
        current = sentence

        if sentence.english.isEmpty && sentence.chinese.isEmpty {
            return events
        }
        events.append(contentsOf: emitOrFinalize(now: now))
        return events
    }

    // MARK: - Alignment tick / finish

    /// 识别已 final 但翻译 final 迟迟不到时，在 `alignmentWindow` 之后用当前已有译文强制 final。
    /// 同时处理转入 draining 的旧句；识别尚未 final 时绝不强制（避免半句英文与整句中文配对）。
    mutating func tick(now: Date) -> [CaptionSnapshot] {
        var events: [CaptionSnapshot] = []

        var index = 0
        while index < draining.count {
            if isReadyByWindow(draining[index], now: now) {
                events.append(contentsOf: finalizeDraining(at: index))
            } else {
                index += 1
            }
        }

        if let sentence = current,
           !(sentence.english.isEmpty && sentence.chinese.isEmpty),
           sentence.englishFinal,
           !sentence.chineseFinal,
           !sentence.english.isEmpty,
           let finalAt = sentence.englishFinalAt,
           now.timeIntervalSince(finalAt) >= alignmentWindow {
            events.append(contentsOf: flushAllDraining())
            events.append(contentsOf: finalizeCurrent())
        }
        return events
    }

    /// 流结束（ls / header.status == 2）：按句序收尾所有未完成句（旧句在前），有英文才发 final，不重复 final。
    mutating func finish() -> [CaptionSnapshot] {
        var events: [CaptionSnapshot] = []
        events.append(contentsOf: flushAllDraining())
        events.append(contentsOf: finalizeCurrent())
        return events
    }

    /// 会话重置：清空当前句、draining 与已关闭句集合（重连后句 key 可复用）。
    mutating func reset() {
        current = nil
        draining.removeAll()
        closedKeys.removeAll()
    }

    // MARK: - Merge rules

    /// `rpl` 的 `rg` 必须为 `[start, end]` 两元素，且 `0 <= start <= end <= 当前 Character 数`。
    static func isValidReplacement(rg: [Int]?, currentCharacterCount: Int) -> Bool {
        guard let rg, rg.count == 2 else { return false }
        let start = rg[0]
        let end = rg[1]
        return start >= 0 && end >= start && end <= currentCharacterCount
    }

    /// 识别合并：rpl + 合法 rg 替换区间；全量快照替换；旧快照忽略；否则增量追加（必要时补空格）。
    /// 非法 rpl 返回 `.rejectedReplacement`，调用方必须整帧忽略。
    static func mergeRecognition(
        current: String,
        incoming: String,
        pgs: String?,
        rg: [Int]?
    ) -> RecognitionMergeOutcome {
        if pgs?.lowercased() == "rpl" {
            let characters = Array(current)
            guard let rg, isValidReplacement(rg: rg, currentCharacterCount: characters.count) else {
                return .rejectedReplacement
            }
            let start = rg[0]
            let end = rg[1]
            let prefix = String(characters[0..<start])
            let suffix = String(characters[end...])
            return .merged(normalizeWhitespace(prefix + incoming + suffix))
        }

        if incoming.isEmpty {
            return .merged(current)
        }
        if current.isEmpty {
            return .merged(incoming)
        }
        if incoming == current {
            return .merged(current)
        }
        if incoming.hasPrefix(current) {
            // 每次全量重发的识别结果
            return .merged(incoming)
        }
        if current.hasPrefix(incoming) {
            // 过时的较短快照
            return .merged(current)
        }
        return .merged(normalizeWhitespace(appendWithSpace(current, incoming)))
    }

    /// 翻译合并：`dst` 视为当前句译文快照，绝不把两次 `dst` 直接拼接。
    static func mergeTranslation(current: String, incoming: String) -> String {
        if incoming.isEmpty {
            return current
        }
        if current.isEmpty {
            return incoming
        }
        if incoming == current {
            return current
        }
        if incoming.hasPrefix(current) {
            return incoming
        }
        if current.hasPrefix(incoming) {
            return current
        }
        // 新的校正快照：替换而非拼接
        return incoming
    }

    static func normalizeWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func appendWithSpace(_ current: String, _ addition: String) -> String {
        guard let last = current.last, let first = addition.first else {
            return current + addition
        }
        if last.isWhitespace || first.isWhitespace {
            return current + addition
        }
        let noSpaceBefore: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "%", "’", "”"]
        let noSpaceAfter: Set<Character> = ["(", "[", "{", "“", "‘"]
        if noSpaceBefore.contains(first) || noSpaceAfter.contains(last) {
            return current + addition
        }
        return current + " " + addition
    }

    // MARK: - Draining / emission

    private func drainingIndex(for key: String) -> Int? {
        draining.firstIndex(where: { $0.key == key })
    }

    /// 新句开始：旧句有英文时标记英文结束；若译文已完成或窗口已到则立刻成句，否则转入 draining 等待迟到译文。
    /// 只有中文/空的旧句不产出 final，直接关闭。
    private mutating func retireCurrent(now: Date) -> [CaptionSnapshot] {
        guard let sentence = current else { return [] }
        current = nil
        guard !sentence.english.isEmpty else {
            closedKeys.insert(sentence.key)
            return []
        }
        var updated = sentence
        if !updated.englishFinal {
            updated.englishFinal = true
            if updated.englishFinalAt == nil {
                updated.englishFinalAt = now
            }
        }
        let windowElapsed: Bool
        if let finalAt = updated.englishFinalAt {
            windowElapsed = now.timeIntervalSince(finalAt) >= alignmentWindow
        } else {
            windowElapsed = false
        }
        if updated.chineseFinal || windowElapsed {
            // 所有发 final 的路径：先按句序 flush 更老的 draining 句，再发当前句，保证 final 顺序。
            var events = flushAllDraining()
            closedKeys.insert(updated.key)
            let id = updated.id ?? UUID()
            events.append(CaptionSnapshot(id: id, english: updated.english, chinese: updated.chinese, isFinal: true))
            return events
        }
        draining.append(updated)
        return []
    }

    private func isReadyByWindow(_ sentence: SentenceState, now: Date) -> Bool {
        if sentence.englishFinal && sentence.chineseFinal {
            return true
        }
        guard sentence.englishFinal, let finalAt = sentence.englishFinalAt else {
            return false
        }
        return now.timeIntervalSince(finalAt) >= alignmentWindow
    }

    private mutating func finalizeDraining(at index: Int) -> [CaptionSnapshot] {
        // 先 flush 比目标更老的 draining 句（0..<index），再发目标句，保持句序。
        let older = Array(draining.prefix(index))
        let target = draining[index]
        draining.removeFirst(index + 1)
        var events: [CaptionSnapshot] = []
        for sentence in older + [target] {
            closedKeys.insert(sentence.key)
            guard !sentence.english.isEmpty else { continue }
            let id = sentence.id ?? UUID()
            events.append(CaptionSnapshot(id: id, english: sentence.english, chinese: sentence.chinese, isFinal: true))
        }
        return events
    }

    private mutating func flushAllDraining() -> [CaptionSnapshot] {
        let pending = draining
        draining.removeAll()
        var events: [CaptionSnapshot] = []
        for sentence in pending {
            closedKeys.insert(sentence.key)
            guard !sentence.english.isEmpty else { continue }
            let id = sentence.id ?? UUID()
            events.append(CaptionSnapshot(id: id, english: sentence.english, chinese: sentence.chinese, isFinal: true))
        }
        return events
    }

    private mutating func emitOrFinalize(now: Date) -> [CaptionSnapshot] {
        guard let sentence = current, !(sentence.english.isEmpty && sentence.chinese.isEmpty) else {
            return []
        }

        if sentence.englishFinal && sentence.chineseFinal {
            var events = flushAllDraining()
            events.append(contentsOf: finalizeCurrent())
            return events
        }

        if sentence.englishFinal, !sentence.chineseFinal,
           let finalAt = sentence.englishFinalAt,
           !sentence.english.isEmpty,
           now.timeIntervalSince(finalAt) >= alignmentWindow {
            var events = flushAllDraining()
            events.append(contentsOf: finalizeCurrent())
            return events
        }

        return emitPartialIfChanged()
    }

    private mutating func emitPartialIfChanged() -> [CaptionSnapshot] {
        guard var sentence = current, !(sentence.english.isEmpty && sentence.chinese.isEmpty) else {
            return []
        }
        if sentence.id == nil {
            sentence.id = UUID()
        }
        guard let id = sentence.id else { return [] }

        let snapshot = CaptionSnapshot(id: id, english: sentence.english, chinese: sentence.chinese, isFinal: false)
        if let last = sentence.lastEmitted, last == snapshot {
            return []
        }
        sentence.lastEmitted = snapshot
        current = sentence
        return [snapshot]
    }

    /// 关闭当前句：有英文内容时发出一次 final；无论是否有英文都标记该句 key 已关闭。
    private mutating func finalizeCurrent() -> [CaptionSnapshot] {
        guard let sentence = current else { return [] }
        current = nil
        closedKeys.insert(sentence.key)
        guard !sentence.english.isEmpty else {
            return []
        }
        let id = sentence.id ?? UUID()
        return [CaptionSnapshot(id: id, english: sentence.english, chinese: sentence.chinese, isFinal: true)]
    }
}
