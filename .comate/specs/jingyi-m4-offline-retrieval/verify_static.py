"""Static verification for JingYi M3 thinking-disabled fix + M4 offline retrieval
(KnowledgeStore, tokenizer, BM25, semantic index, hybrid RRF retriever, pipeline wiring, knowledge settings UI).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to real Xunfei or DeepSeek; does NOT use real keys.
Checks:
  1. Required files exist; v1.2 fixtures unchanged.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Import / silent / no-Speech / no-WebSocket / URLSession whitelist / secret audits.
  4. M3 thinking-disabled request encoding assertions.
  5. KnowledgeTokenizer / BM25Index / SemanticIndex / PreparedRetriever assertions.
  6. KnowledgeHit renderedText + AnswerPromptBuilder assertions.
  7. KnowledgeStore persistence / quick add / enable-disable / delete / transactional apply assertions.
  8. AnswerPipeline + retrieval / source validation integration assertions.
  9. Knowledge settings UI + runtime no-controls + RootView DEBUG routes assertions.
 10. Required test methods exist; total test method count.
"""
from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC_V12 = ROOT / "JingYi-iPad-Framework-v1.2" / "JingYi-iPad-Framework"
PASS: list[str] = []
FAIL: list[str] = []


def check(name: str, condition: bool, detail: str = "") -> None:
    if condition:
        PASS.append(name)
        print(f"PASS  {name}")
    else:
        FAIL.append(name)
        print(f"FAIL  {name}" + (f" — {detail}" if detail else ""))


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


# ---------------------------------------------------------------- 1. required files / fixtures
REQUIRED = [
    "JingYi/AI/LLMClient.swift",
    "JingYi/AI/AnswerPromptBuilder.swift",
    "JingYi/AI/AnswerPipeline.swift",
    "JingYi/AI/AnswerTagParser.swift",
    "JingYi/Domain/KnowledgeChunk.swift",
    "JingYi/Knowledge/KnowledgeTokenizer.swift",
    "JingYi/Knowledge/BM25Index.swift",
    "JingYi/Knowledge/SemanticIndex.swift",
    "JingYi/Knowledge/PreparedRetriever.swift",
    "JingYi/Knowledge/KnowledgeStore.swift",
    "JingYi/Knowledge/KnowledgeID.swift",
    "JingYi/UI/Settings/KnowledgeBaseView.swift",
    "JingYi/UI/Settings/QuickAddQAView.swift",
    "JingYi/UI/Settings/KnowledgeRetrievalTestView.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/UI/Runtime/LiveCaptionColumn.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/App/RootView.swift",
    "JingYiTests/LLMClientTests.swift",
    "JingYiTests/AnswerPromptBuilderTests.swift",
    "JingYiTests/KnowledgeTokenizerTests.swift",
    "JingYiTests/BM25IndexTests.swift",
    "JingYiTests/SemanticIndexTests.swift",
    "JingYiTests/PreparedRetrieverTests.swift",
    "JingYiTests/KnowledgeStoreTests.swift",
    "JingYiTests/AnswerPipelineRetrievalTests.swift",
    "JingYiTests/Helpers/KnowledgeTestDoubles.swift",
    "JingYiTests/Fixtures/prepared-content.sample.json",
    "JingYiTests/Fixtures/prepared-content.half-covered.sample.json",
    "JingYiTests/Fixtures/lecture-notes.sample.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("M4 source/test files exist", not missing, repr(missing))

for rel in (
    "JingYiTests/Fixtures/prepared-content.sample.json",
    "JingYiTests/Fixtures/prepared-content.half-covered.sample.json",
    "JingYiTests/Fixtures/lecture-notes.sample.md",
):
    src = SPEC_V12 / "samples" / Path(rel).name
    dst = ROOT / rel
    same = dst.is_file() and src.is_file() and hashlib.sha256(dst.read_bytes()).hexdigest() == hashlib.sha256(src.read_bytes()).hexdigest()
    check(f"fixture still identical to v1.2 sample: {rel}", same)


# ---------------------------------------------------------------- 2. Swift structure scan
class SwiftScanError(Exception):
    pass


def skip_line_comment(text: str, i: int, line: int) -> tuple[int, int]:
    while i < len(text) and text[i] != "\n":
        i += 1
    return i, line


def skip_block_comment(text: str, i: int, line: int) -> tuple[int, int]:
    depth = 0
    while i < len(text):
        if text.startswith("/*", i):
            depth += 1
            i += 2
        elif text.startswith("*/", i):
            depth -= 1
            i += 2
            if depth == 0:
                return i, line
        else:
            if text[i] == "\n":
                line += 1
            i += 1
    raise SwiftScanError(f"unterminated block comment near line {line}")


def skip_interpolation(text: str, i: int, line: int) -> tuple[int, int]:
    depth = 1
    while i < len(text):
        c = text[i]
        if text.startswith('"""', i):
            i, line = skip_string(text, i, line, True)
        elif c == '"':
            i, line = skip_string(text, i, line, False)
        elif text.startswith("//", i):
            i, line = skip_line_comment(text, i, line)
        elif text.startswith("/*", i):
            i, line = skip_block_comment(text, i, line)
        elif c == "(":
            depth += 1
            i += 1
        elif c == ")":
            depth -= 1
            i += 1
            if depth == 0:
                return i, line
        else:
            if c == "\n":
                line += 1
            i += 1
    raise SwiftScanError("unterminated string interpolation")


def skip_string(text: str, i: int, line: int, multiline: bool) -> tuple[int, int]:
    i += 3 if multiline else 1
    while i < len(text):
        if multiline and text.startswith('"""', i):
            return i + 3, line
        if not multiline and text[i] == '"':
            return i + 1, line
        if text[i] == "\\":
            if i + 1 < len(text) and text[i + 1] == "(":
                i, line = skip_interpolation(text, i + 2, line)
                continue
            if i + 1 < len(text):
                if text[i + 1] == "\n":
                    line += 1
                i += 2
                continue
            i += 1
            continue
        if text[i] == "\n":
            line += 1
        i += 1
    raise SwiftScanError("unterminated string literal")


def scan_swift(text: str) -> list[str]:
    errors: list[str] = []
    pairs = {"}": "{", ")": "(", "]": "["}
    opens = set(pairs.values())
    stack: list[tuple[str, int]] = []
    i = 0
    line = 1
    try:
        while i < len(text):
            if text.startswith("//", i):
                i, line = skip_line_comment(text, i, line)
            elif text.startswith("/*", i):
                i, line = skip_block_comment(text, i, line)
            elif text.startswith('"""', i):
                i, line = skip_string(text, i, line, True)
            elif text[i] == '"':
                i, line = skip_string(text, i, line, False)
            elif text[i] in opens:
                stack.append((text[i], line))
                i += 1
            elif text[i] in pairs:
                expected = pairs[text[i]]
                if not stack or stack[-1][0] != expected:
                    errors.append(f"line {line}: unexpected '{text[i]}'")
                    return errors
                stack.pop()
                i += 1
            else:
                if text[i] == "\n":
                    line += 1
                i += 1
        if stack:
            errors.append("unclosed delimiters: " + ", ".join(f"{ch}@{ln}" for ch, ln in stack))
    except SwiftScanError as exc:
        errors.append(str(exc))
    return errors


swift_files = sorted(list((ROOT / "JingYi").rglob("*.swift")) + list((ROOT / "JingYiTests").rglob("*.swift")))
app_files = sorted((ROOT / "JingYi").rglob("*.swift"))
app_text = "\n".join(read(p) for p in app_files)
all_text = "\n".join(read(p) for p in swift_files)

check("Swift files discovered", len(swift_files) >= 75, f"found {len(swift_files)}")
scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "\n      ".join(scan_errors))

# ---------------------------------------------------------------- 3. audits
allowed_imports = {
    "Foundation", "CryptoKit", "SwiftUI", "XCTest", "JingYi", "AVFoundation",
    "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"
}
bad_imports: list[str] = []
for path in swift_files:
    for match in re.finditer(r"(?m)^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)", read(path)):
        if match.group(1) not in allowed_imports:
            bad_imports.append(f"{path.relative_to(ROOT)}: {match.group(1)}")
check("imports limited to Apple frameworks (+ @testable import JingYi)", not bad_imports, repr(bad_imports))

forbidden_audio = [
    "AVSpeechSynthesizer", "AVAudioPlayer", "AVAudioPlayerNode", "AVAudioOutputNode",
    "outputNode", "mainMixerNode", "AVAudioFile", "AVAudioRecorder",
    "AudioServicesPlaySystemSound", "AVSpeechUtterance",
]
found_audio = [symbol for symbol in forbidden_audio if re.search(rf"\b{re.escape(symbol)}\b", app_text)]
check("silent audit: no playback/TTS/output/recorder symbols in app sources", not found_audio, repr(found_audio))

network_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSession" in read(p)]
websocket_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSessionWebSocketTask" in read(p)]
check(
    "no Speech / old V1 engine; URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and "URLSession.shared" not in all_text,
    repr(network_files),
)
av_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import AVFoundation" in read(p)]
check(
    "AVFoundation only imported by Audio capture files",
    set(av_import_files) <= {"JingYi/Audio/AudioCaptureService.swift", "JingYi/Audio/MicrophonePermission.swift"},
    repr(av_import_files),
)
secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, all_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in sources/tests", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. thinking disabled
llm_file = read(ROOT / "JingYi/AI/LLMClient.swift")
llm_tests_file = read(ROOT / "JingYiTests/LLMClientTests.swift")
check(
    "LLMRequestBuilder sends thinking disabled only for deepseek-flash / deepseek-v4-pro",
    all(token in llm_file for token in (
        "struct LLMThinkingConfig: Encodable, Equatable, Sendable",
        "let thinking: LLMThinkingConfig?",
        "case thinking",
        'static let thinkingDisabledModels: Set<String> = ["deepseek-flash", "deepseek-v4-pro"]',
        'static let disabledThinking = LLMThinkingConfig(type: "disabled")',
        "static func thinkingConfig(for model: String) -> LLMThinkingConfig?",
        "thinking: thinkingConfig(for: configuration.model)",
    ))
    and all(token in llm_tests_file for token in (
        "func testRequestBuilderSendsThinkingDisabledOnlyForDeepSeekModels() throws",
        'XCTAssertEqual(thinking["type"] as? String, "disabled")',
        'XCTAssertNil(json["thinking"]',
        'XCTAssertFalse(json.keys.contains("thinking")',
    )),
)

# ---------------------------------------------------------------- 5. tokenizer / BM25 / semantic / retriever
tokenizer_file = read(ROOT / "JingYi/Knowledge/KnowledgeTokenizer.swift")
check(
    "KnowledgeTokenizer: NLTokenizer word tokens, normalization, stopwords, plural/possessive, CJK bigrams",
    all(token in tokenizer_file for token in (
        "import NaturalLanguage",
        "enum KnowledgeTokenizer",
        "static let stopwords: Set<String>",
        "static func normalize(_ text: String) -> String",
        "static func tokens(_ text: String) -> [String]",
        "NLTokenizer(unit: .word)",
        "tokenizer.tokens(for: normalized.startIndex..<normalized.endIndex)",
        "static func normalizeEnglishToken(_ token: String) -> String",
        "static func containsCJK(_ text: String) -> Bool",
        "characters[index...index + 1]",
        "precomposedStringWithCanonicalMapping",
        "lowercased()",
    )),
)

bm25_file = read(ROOT / "JingYi/Knowledge/BM25Index.swift")
check(
    "BM25Index: field weights, k1/b, idf formula, top 12, deterministic tie-break",
    all(token in bm25_file for token in (
        "struct BM25Index: Sendable",
        "struct BM25FieldWeights: Equatable, Sendable",
        "var question: Double = 3.0",
        "var aliases: Double = 2.5",
        "var keywords: Double = 2.0",
        "var title: Double = 1.5",
        "var body: Double = 1.0",
        "static let `default` = BM25FieldWeights()",
        "static let weights = BM25FieldWeights.default",
        "static let k1 = 1.5",
        "static let b = 0.75",
        "static let maxResults = 12",
        "log(1.0 + (Double(documentCount) - Double(df) + 0.5) / (Double(df) + 0.5))",
        "tf + Self.k1 * (1.0 - Self.b + Self.b * documentLength / averageLength)",
        "if lhs.score != rhs.score {",
        "return lhs.chunkID < rhs.chunkID",
        "Array(hits.prefix(capped))",
    )),
)

semantic_file = read(ROOT / "JingYi/Knowledge/SemanticIndex.swift")
check(
    "SemanticIndex: NLEmbedding sentence embedding, disabled fallback, cosine, 0.15 threshold, top 12",
    all(token in semantic_file for token in (
        "import NaturalLanguage",
        "protocol SemanticEmbedder: Sendable",
        "struct NLSentenceEmbedder: SemanticEmbedder",
        "NLEmbedding.sentenceEmbedding(for: .english)",
        "struct DisabledSemanticEmbedder: SemanticEmbedder",
        "struct SemanticIndex: Sendable",
        "static let maxResults = 12",
        "static let minimumSimilarity = 0.15",
        "static func embeddingText(for chunk: KnowledgeChunk) -> String",
        "static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double",
        "if score > Self.minimumSimilarity",
        "return lhs.chunkID < rhs.chunkID",
        "dot / (sqrt(normA) * sqrt(normB))",
    )),
)

retriever_file = read(ROOT / "JingYi/Knowledge/PreparedRetriever.swift")
check(
    "PreparedRetriever: RRF, top 8, 1500/6000 budget, promptID P1..P8, stable reproducible ordering",
    all(token in retriever_file for token in (
        "struct PreparedRetriever: Sendable",
        "static let topK = 8",
        "static let maxTotalChars = 6000",
        "static let maxCandidateChars = 1500",
        "static let rrfK = 60.0",
        "static let lexicalLimit = 12",
        "static let semanticLimit = 12",
        "static func rrfScore(lexicalRank: Int?, semanticRank: Int?) -> Double",
        "1.0 / (rrfK + Double(lexicalRank))",
        "1.0 / (rrfK + Double(semanticRank))",
        "AnswerPromptBuilder.renderedCandidateText(for: candidate.chunk, promptID: promptID)",
        "AnswerPromptBuilder.truncateWithMarker(block, limit: Self.maxCandidateChars)",
        "let promptID = \"P\\(selected.count + 1)\"",
        "if usedChars + addition <= Self.maxTotalChars {",
        "return lhs.chunk.id < rhs.chunk.id",
        "promptID: item.promptID",
        "renderedText: item.renderedText",
        "retrieve(query: String, semanticQuery: String? = nil)",
    )),
)

# ---------------------------------------------------------------- 6. KnowledgeHit / prompt builder
chunk_file = read(ROOT / "JingYi/Domain/KnowledgeChunk.swift")
builder_file = read(ROOT / "JingYi/AI/AnswerPromptBuilder.swift")
check(
    "KnowledgeHit carries optional renderedText; AnswerPromptBuilder uses it with defensive truncation",
    all(token in chunk_file for token in (
        "let renderedText: String?",
        "renderedText: String? = nil",
    ))
    and all(token in builder_file for token in (
        "static func renderedCandidateText(for chunk: KnowledgeChunk, promptID: String) -> String",
        "static func truncateWithMarker(_ text: String, limit: Int) -> String",
        "if let renderedText = hit.renderedText {",
        "candidate = RenderedCandidate(",
        "substantiveRanges: renderedText.isEmpty ? [Range<Int>]() : [0..<renderedText.count]",
    )),
)

# ---------------------------------------------------------------- 7. KnowledgeStore / KnowledgeID
store_file = read(ROOT / "JingYi/Knowledge/KnowledgeStore.swift")
knowledge_id_file = read(ROOT / "JingYi/Knowledge/KnowledgeID.swift")
check(
    "KnowledgeStore: @MainActor @Observable persistence to Application Support/JingYi/knowledge/documents.json",
    all(token in store_file for token in (
        "@MainActor",
        "@Observable",
        "final class KnowledgeStore",
        "static let quickAddStableID = \"quick-add\"",
        "static let quickAddTitle = \"我的问答\"",
        "static let snapshotFileName = \"documents.json\"",
        "appendingPathComponent(\"JingYi\", isDirectory: true)",
        "appendingPathComponent(\"knowledge\", isDirectory: true)",
        "options: .atomic",
        "private struct PersistedKnowledge: Codable",
        "url.startAccessingSecurityScopedResource()",
        "url.stopAccessingSecurityScopedResource()",
        "throw KnowledgeStoreError.duplicateDocument(title: existing.title)",
        "func importFile(",
        "replaceExisting: Bool = false",
    )),
)
check(
    "KnowledgeStore: quick add QA validation, aliases parsing, quick chunk ID",
    all(token in store_file for token in (
        "func quickAddQA(",
        'throw KnowledgeStoreError.invalidQuickAdd(reason: "问题不能为空")',
        'throw KnowledgeStoreError.invalidQuickAdd(reason: "中文答案和 English answer 至少填写一个")',
        "KnowledgeID.quickChunkID(uuid: UUID().uuidString)",
        "static func parseAliases(_ text: String) -> [String]",
        "CharacterSet(charactersIn: \",，\\n\\r\")",
        "documentTitle: document.title",
        "itemTitle: nil",
    ))
    and all(token in knowledge_id_file for token in (
        "static let quickNamespace = \"quick\"",
        "static func quickChunkID(uuid: String) -> String",
        "\"\\(quickNamespace)-\\(encodeComponent(uuid.lowercased()))\"",
    )),
)
check(
    "KnowledgeStore: enable/disable/delete/deleteAll, counts/status, transactional apply",
    all(token in store_file for token in (
        "func setEnabled(_ enabled: Bool, forDocumentID id: UUID) throws",
        "func deleteDocument(id: UUID) throws",
        "func deleteAll() throws",
        "var enabledQACount: Int",
        "var enabledNoteCount: Int",
        "func chunkCount(forDocumentID id: UUID) -> Int",
        "var indexStatusText: String",
        '"索引完成"',
        '"语义索引不可用，使用关键词检索"',
        "private func apply(documents newDocuments: [PreparedDocument], chunks newChunks: [KnowledgeChunk]) throws",
        "let newRetriever = PreparedRetriever(",
        "try persist(documents: newDocuments, chunks: newChunks, knowledgeVersion: newVersion)",
        "writeEmbeddingCache(",
        "self.documents = newDocuments",
        "self.chunks = newChunks",
        "self.retriever = newRetriever",
        "private static func enabledChunks(",
    ))
    and store_file.index("try persist(documents: newDocuments, chunks: newChunks, knowledgeVersion: newVersion)") < store_file.index("self.documents = newDocuments"),
)
check(
    "KnowledgeStore: retrieve + pipeline candidates query (english + chinese, semanticQuery english)",
    all(token in store_file for token in (
        "func retrieve(query: String) -> [KnowledgeHit]",
        "func candidates(for job: AnswerJob) -> [KnowledgeHit]",
        ".joined(separator: \"\\n\")",
        "retriever.retrieve(query: query, semanticQuery: english)",
    )),
)

# ---------------------------------------------------------------- 8. pipeline integration
pipeline_file = read(ROOT / "JingYi/AI/AnswerPipeline.swift")
check(
    "AnswerPipeline: retrieves candidates before prompt/LLM and validates sources via parser.finish",
    all(token in pipeline_file for token in (
        "let candidates = candidatesProvider(job)",
        "AnswerPromptBuilder.build(AnswerPromptInput(",
        "let validSourceIDs = Set(candidates.map(\\.promptID))",
        "titles[hit.promptID] = title",
        "let final = parser.finish(validSourceIDs: validSourceIDs, titles: titles)",
        "answers[index].mode = parsed.mode",
        "answers[index].sourceTitles = parsed.sourceTitles",
    ))
    and pipeline_file.index("let candidates = candidatesProvider(job)") < pipeline_file.index("client.streamEvents(messages: messages)"),
)
parser_file = read(ROOT / "JingYi/AI/AnswerTagParser.swift")
check(
    "AnswerTagParser.finish downgrades prepared/mixed without valid sources and clears titles",
    all(token in parser_file for token in (
        "mutating func finish(validSourceIDs: Set<String>, titles: [String: String]) -> ParsedAnswer",
        "if filteredIDs.isEmpty {",
        "mode = .general",
        "result.sourceTitles = []",
        "if mode == .general || filteredIDs.isEmpty {",
        "case .some(.general):",
        "filteredIDs = []",
    )),
)

# ---------------------------------------------------------------- 9. UI / RootView
base_view = read(ROOT / "JingYi/UI/Settings/KnowledgeBaseView.swift")
quick_view = read(ROOT / "JingYi/UI/Settings/QuickAddQAView.swift")
test_view = read(ROOT / "JingYi/UI/Settings/KnowledgeRetrievalTestView.swift")
check(
    "KnowledgeBaseView: status, import/add/test buttons, document list toggle/delete, clear confirm, privacy footer",
    all(token in base_view for token in (
        "import SwiftUI",
        "import UniformTypeIdentifiers",
        "struct KnowledgeBaseView: View",
        "let store: KnowledgeStore",
        "已启用 \\(store.enabledQACount) 条问答 · \\(store.enabledNoteCount) 段笔记",
        "store.indexStatusText",
        'Button("导入文件")',
        'Button("添加问答")',
        'Button("测试检索")',
        ".fileImporter(",
        "allowsMultipleSelection: false",
        'Toggle("启用"',
        'Button("删除", role: .destructive)',
        'Button("清空知识库", role: .destructive)',
        "清空后所有回答会标为「AI 综合回答」",
        "备课资料保存在本机",
        "top 8",
        "QuickAddQAView(store: store)",
        "KnowledgeRetrievalTestView(store: store)",
        "覆盖已有文档？",
        "store.importFile(at: url, replaceExisting: replaceExisting)",
        "store.deleteAll()",
        "store.setEnabled(",
        "store.deleteDocument(",
        "store.chunkCount(forDocumentID:",
    )),
)
check(
    "QuickAddQAView: required fields and save/cancel",
    all(token in quick_view for token in (
        "struct QuickAddQAView: View",
        'Section("问题")',
        'Section("别名（选填，逗号或换行分隔）")',
        'Section("中文标准答案")',
        'Section("English answer")',
        'Button("保存")',
        'Button("取消")',
        "store.quickAddQA(",
        "dismiss()",
    )),
)
check(
    "KnowledgeRetrievalTestView: same retriever, no LLM, top 5 title/scores/summary, empty message",
    all(token in test_view for token in (
        "struct KnowledgeRetrievalTestView: View",
        "let store: KnowledgeStore",
        'TextField("输入问题文本"',
        'Button("检索")',
        "store.retrieve(query: query)",
        "候选数量：\\(hits.count)",
        "Array(hits.prefix(5))",
        "hit.chunk.itemTitle ?? hit.chunk.documentTitle",
        "hit.lexicalScore",
        "hit.semanticScore",
        "hit.fusedScore",
        "prefix(120)",
        "没有找到可能相关的备课内容，将使用 AI 综合回答",
    ))
    and "LLMClient" not in test_view
    and "URLSession" not in test_view,
)

runtime_files = [
    read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift"),
    read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift"),
    read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift"),
]
forbidden_runtime_ui = ["Button", "TextField", "SecureField", "NavigationStack", "TabView", "Slider(", "Stepper(", "Toggle(", "Link(", "Menu", "toolbar"]
column_text = runtime_files[1] + "\n" + runtime_files[2]
found_runtime_ui = [token for token in forbidden_runtime_ui if token in column_text]
check("runtime columns still have no interactive controls", not found_runtime_ui, repr(found_runtime_ui))
stage_forbidden_ui = [token for token in forbidden_runtime_ui if token != "Button"]
found_stage_ui = [token for token in stage_forbidden_ui if token in runtime_files[0]]
check(
    "runtime stage only exposes visible exit subtitle button",
    not found_stage_ui and 'Button("退出字幕")' in runtime_files[0],
    repr(found_stage_ui),
)

root_file = read(ROOT / "JingYi/App/RootView.swift")
check(
    "RootView: AppModel-driven root + DEBUG knowledge/display/demo routes + demo KnowledgeStore injection",
    all(token in root_file for token in (
        "@State private var model: AppModel",
        "AppModel()",
        "SetupFlowView(model: model)",
        "SettingsHomeView(model: model)",
        "SubtitleStageView(",
        "AppScenePhase(phase)",
        "@State private var displaySettings: DisplaySettingsStore",
        "@State private var knowledgeStore: KnowledgeStore",
        "DisplaySettingsStore()",
        "KnowledgeStore()",
        "candidatesProvider: { job in knowledge.candidates(for: job) }",
        'ProcessInfo.processInfo.arguments.contains("-showDemoStage")',
        'ProcessInfo.processInfo.arguments.contains("-showKnowledgeBase")',
        "KnowledgeBaseView(store: knowledgeStore)",
        'ProcessInfo.processInfo.arguments.contains("-showDisplaySettings")',
        "DisplaySettingsView(store: displaySettings)",
        "AutoSessionCoordinator(",
        "MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true)",
        "MockLLMClient()",
        "isDemo: true",
        "SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)",
        "#if DEBUG",
        "#else",
    ))
    and 'Text("静译")' not in root_file
    and root_file.index("MockLLMClient()") < root_file.index("#else")
    and root_file.index("-showKnowledgeBase") < root_file.index("#else")
    and root_file.index("-showDisplaySettings") < root_file.index("#else"),
)

# ---------------------------------------------------------------- 10. tests presence / counts
REQUIRED_TESTS = {
    "JingYiTests/LLMClientTests.swift": [
        "testRequestBuilderNormalizesURLAndSetsHeadersAndBody",
        "testRequestBuilderSendsThinkingDisabledOnlyForDeepSeekModels",
    ],
    "JingYiTests/AnswerPromptBuilderTests.swift": [
        "testRenderedTextFromRetrieverIsUsedAndStillDefensivelyTruncated",
    ],
    "JingYiTests/KnowledgeTokenizerTests.swift": [
        "testNormalizeLowercasesCollapsesWhitespaceAndPrecomposes",
        "testNormalizeEnglishTokenHandlesCasePossessiveAndPlurals",
        "testTokensFilterStopwordsAndQuestionWords",
        "testTokensHandleCasePluralsAndMixedInput",
        "testChineseAndMixedTextProduceCJKTokensWithoutCrashing",
        "testContainsCJK",
        "testEmptyAndWhitespaceInputsReturnNoTokens",
    ],
    "JingYiTests/BM25IndexTests.swift": [
        "testExactQuestionRanksFirst",
        "testAliasAndKeywordBoostRanking",
        "testQuestionFieldWeightHigherThanBody",
        "testChineseQueryMatchesChineseAnswer",
        "testReturnsAtMostTwelveAndExcludesZeroScores",
        "testDeterministicTieBreakByChunkID",
        "testEmptyIndexAndEmptyQueryReturnEmpty",
    ],
    "JingYiTests/SemanticIndexTests.swift": [
        "testCosineSimilarityKnownVectorsAndEdgeCases",
        "testDisabledEmbedderProducesUnavailableIndexAndNoResults",
        "testFakeEmbedderRanksByCosineAndAppliesThreshold",
        "testSkipsChunksWhoseEmbeddingFails",
        "testEmbeddingTextForQAAndNote",
        "testNLSentenceEmbedderEmptyTextIsNil",
    ],
    "JingYiTests/PreparedRetrieverTests.swift": [
        "testSampleQueryReturnsBioQ12",
        "testAliasQueryAlsoReturnsBioQ12",
        "testHalfCoveredFixtureQueryReturnsHalfQ1",
        "testRRFScoreFormula",
        "testSemanticOnlyHitIsIncludedViaRRF",
        "testHybridRRFOrdersBothRankedChunkFirst",
        "testSemanticUnavailableFallsBackToBM25",
        "testTopKLimitsToEightAndAssignsSequentialPromptIDs",
        "testCandidateBudgetAndTruncation",
        "testFirstHugeCandidateIsStillKept",
        "testResultsAreReproducibleAcrossRepeatedCalls",
        "testEmptyKnowledgeBaseAndEmptyQueryReturnEmpty",
    ],
    "JingYiTests/KnowledgeStoreTests.swift": [
        "testImportSampleJSONPersistsDocumentsAndChunks",
        "testImportMarkdownAndTextFiles",
        "testImportUnsupportedFileTypeFailsWithoutMutatingStore",
        "testDuplicateStableIDRequiresConfirmationAndReplacesWhenConfirmed",
        "testHalfCoveredFixtureImportsAndIsRetrievable",
        "testQuickAddQAAppendsToInternalDocumentAndPersists",
        "testQuickAddValidation",
        "testParseAliasesSplitsByCommasChineseCommasAndNewlinesAndDeduplicates",
        "testDisableDocumentExcludesFromRetrievalAndReenableRestores",
        "testSetEnabledForUnknownDocumentIsIdempotent",
        "testDeleteDocumentRemovesChunksAndPersists",
        "testDeleteAllClearsEverythingAndPersists",
        "testIndexStatusReflectsSemanticAvailability",
        "testCorruptPersistenceFileFallsBackToEmptyStore",
        "testDefaultDirectoryPathAndSnapshotFileName",
    ],
    "JingYiTests/AnswerPipelineRetrievalTests.swift": [
        "testPreparedAnswerUsesRetrievedBioQ12AndSourceTitle",
        "testMixedAnswerFromHalfCoveredFixture",
        "testGeneralAnswerWhenKnowledgeBaseIsEmpty",
        "testInvalidSourceDowngradesToGeneralWithoutTitles",
        "testPreparedWithNoneSourceDowngradesToGeneral",
        "testDisabledDocumentDowngradesClaimedPreparedToGeneral",
        "testStatementJobAlsoRetrievesCandidates",
        "testQuickAddedQAIsRetrievableByPipeline",
        "testMockLLMClientAutomaticModeWithRetrievedCandidates",
    ],
}
missing_tests: list[str] = []
for rel, methods in REQUIRED_TESTS.items():
    text = read(ROOT / rel)
    for method in methods:
        if not re.search(rf"\bfunc\s+{re.escape(method)}\s*\(", text):
            missing_tests.append(f"{rel}: {method}")
check("M4 required test methods exist", not missing_tests, repr(missing_tests))

total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes M4 tests", total_test_methods >= 450, f"count={total_test_methods}")

retriever_tests = read(ROOT / "JingYiTests/PreparedRetrieverTests.swift")
check(
    "retriever tests cover bio-q12 / half-q1 / RRF / budget / reproducibility",
    all(token in retriever_tests for token in (
        "prepared-content.sample",
        "prepared-content.half-covered.sample",
        "json/biology-midterm-sample/bio-q12",
        "json/half-covered-sample/half-q1",
        "PreparedRetriever.rrfScore",
        "PreparedRetriever.maxTotalChars",
        "PreparedRetriever.truncationMarker",
        "testResultsAreReproducibleAcrossRepeatedCalls",
    )),
)
store_tests = read(ROOT / "JingYiTests/KnowledgeStoreTests.swift")
check(
    "store tests cover persistence / duplicate replace / quick add / disable / delete / corrupt file",
    all(token in store_tests for token in (
        "documents.json",
        "duplicateDocument",
        "replaceExisting: true",
        "quickAddQA",
        "setEnabled(false",
        "deleteDocument",
        "deleteAll",
        "not-json{{{",
        "JingYi",
        "knowledge",
    )),
)
pipeline_tests = read(ROOT / "JingYiTests/AnswerPipelineRetrievalTests.swift")
check(
    "pipeline retrieval tests cover prepared/mixed/general/invalid source/disabled/statement/quick add/Mock",
    all(token in pipeline_tests for token in (
        "prepared-content.sample",
        "prepared-content.half-covered.sample",
        "备课资料 · Mitosis vs. meiosis",
        "备课资料 + AI 补充 · ATP and cellular respiration",
        "AI 综合回答",
        "P99",
        "setEnabled(false",
        "TASK: STATEMENT",
        "我的问答",
        "#if DEBUG",
        "MockLLMClient(",
    )),
)

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL M4 OFFLINE RETRIEVAL STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
