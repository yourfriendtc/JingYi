"""Static verification for JingYi M3 offline pipeline (queue/pipeline, LLMClient, aggregator wiring, AIAnswerColumn, mock demo).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to real Xunfei or DeepSeek; does NOT use real keys.
Checks:
  1. Required files exist; superseded M2 temporary stage model files removed.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Import / silent / no-Speech / no-WebSocket / URLSession whitelist / secret audits.
  4. LLMClient assertions (config defaults, request builder, SSE decode, error mapping, retry flags).
  5. MockLLMClient strictly #if DEBUG gated with prepared/mixed/general outputs + chunked streaming.
  6. AnswerJobQueue + AnswerPresentation assertions.
  7. AnswerPipeline assertions (single worker, retry once same id, cancel/pause, prompt/parser usage).
  8. AutoSessionCoordinator assertions (sync caption path, aggregator wiring, suspend/resume).
  9. UI assertions (LiveCaptionColumn / AIAnswerColumn / SubtitleStageView / RootView).
 10. Required test methods exist; total test method count.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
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


# ---------------------------------------------------------------- 1. required files
REQUIRED = [
    "JingYi/AI/LLMClient.swift",
    "JingYi/AI/MockLLMClient.swift",
    "JingYi/AI/AnswerJobQueue.swift",
    "JingYi/AI/AnswerPipeline.swift",
    "JingYi/Domain/AnswerPresentation.swift",
    "JingYi/Session/AutoSessionCoordinator.swift",
    "JingYi/UI/Runtime/LiveCaptionColumn.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/App/RootView.swift",
    "JingYiTests/AnswerJobQueueTests.swift",
    "JingYiTests/LLMClientTests.swift",
    "JingYiTests/AnswerPipelineTests.swift",
    "JingYiTests/MockLLMClientTests.swift",
    "JingYiTests/AnswerPresentationTests.swift",
    "JingYiTests/AutoSessionCoordinatorTests.swift",
    "JingYiTests/Helpers/LLMTestDoubles.swift",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("M3 source/test files exist", not missing, repr(missing))

REMOVED = [
    "JingYi/UI/Runtime/SubtitleStageModel.swift",
    "JingYiTests/SubtitleStageModelTests.swift",
]
still_present = [rel for rel in REMOVED if (ROOT / rel).exists()]
check("superseded temporary stage model files removed", not still_present, repr(still_present))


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

check("Swift files discovered", len(swift_files) >= 60, f"found {len(swift_files)}")
scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "\n      ".join(scan_errors))

# ---------------------------------------------------------------- 3. audits
allowed_imports = {"Foundation", "CryptoKit", "SwiftUI", "XCTest", "JingYi", "AVFoundation", "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"}
bad_imports: list[str] = []
for path in swift_files:
    for match in re.finditer(r"(?m)^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)", read(path)):
        if match.group(1) not in allowed_imports:
            bad_imports.append(f"{path.relative_to(ROOT)}: {match.group(1)}")
check("imports limited to Apple frameworks (+ @testable import JingYi)", not bad_imports, repr(bad_imports))

forbidden_audio = [
    "AVSpeechSynthesizer",
    "AVAudioPlayer",
    "AVAudioPlayerNode",
    "AVAudioOutputNode",
    "outputNode",
    "mainMixerNode",
    "AVAudioFile",
    "AVAudioRecorder",
    "AudioServicesPlaySystemSound",
    "AVSpeechUtterance",
]
found_audio = [symbol for symbol in forbidden_audio if re.search(rf"\b{re.escape(symbol)}\b", app_text)]
check("silent audit: no playback/TTS/output/recorder symbols in app sources", not found_audio, repr(found_audio))

network_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSession" in read(p)]
websocket_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSessionWebSocketTask" in read(p)]
check(
    "no Speech / old V1 engine; URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"},
    repr(network_files),
)

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, all_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in sources/tests", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. LLMClient assertions
llm_file = read(ROOT / "JingYi/AI/LLMClient.swift")
check(
    "LLMClient protocol shape + OpenAI-compatible client",
    "protocol LLMClient: AnyObject" in llm_file
    and "func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>" in llm_file
    and "final class OpenAICompatibleLLMClient: LLMClient" in llm_file
    and "session.bytes(for: request)" in llm_file
    and "consumeLines(from: bytes" in llm_file
    and "for try await byte in bytes" in llm_file
    and "bytes.lines" not in llm_file,
)
check(
    "LLMConfiguration defaults + redactedDescription without apiKey",
    all(token in llm_file for token in (
        'static let defaultBaseURL = "https://api.deepseek.com"',
        'static let defaultModel = "deepseek-flash"',
        'static let proModel = "deepseek-v4-pro"',
        "temperature: Double = 0.2",
        "maxTokens: Int = 800",
        "allowInsecureHTTP: Bool = false",
        'var redactedDescription: String',
        '"\\(model) @ \\(baseURL)"',
    ))
    and "redactedDescription" in llm_file
    and "apiKey" not in llm_file.split("var redactedDescription: String")[1].split("}")[0],
)
check(
    "LLMRequestBuilder: POST /chat/completions + headers + body + timeouts",
    all(token in llm_file for token in (
        "enum LLMRequestBuilder",
        "static let requestTimeout: TimeInterval = 60",
        "static let resourceTimeout: TimeInterval = 600",
        "static let maxErrorBodyBytes = 65_536",
        "LLMURLNormalizer.chatCompletionsURL(",
        'request.httpMethod = "POST"',
        '"Bearer \\(configuration.apiKey)"',
        '"Content-Type"',
        '"application/json"',
        '"Accept"',
        '"text/event-stream"',
        "stream: true",
        'case maxTokens = "max_tokens"',
        "request.httpBody = try JSONEncoder().encode(body)",
    )),
)
check(
    "LLMRequestBuilder sends thinking disabled only for deepseek-flash / deepseek-v4-pro",
    all(token in llm_file for token in (
        "struct LLMThinkingConfig: Encodable, Equatable, Sendable",
        "let thinking: LLMThinkingConfig?",
        "case thinking",
        'static let thinkingDisabledModels: Set<String> = ["deepseek-flash", "deepseek-v4-pro"]',
        "static let disabledThinking = LLMThinkingConfig(type: \"disabled\")",
        "static func thinkingConfig(for model: String) -> LLMThinkingConfig?",
        "thinking: thinkingConfig(for: configuration.model)",
    )),
)
check(
    "LLMClientError mapping + retry/pause flags + Chinese messages without server body",
    all(token in llm_file for token in (
        "enum LLMClientError: Error, Equatable, LocalizedError",
        "case 401, 403:",
        "return .authentication",
        "case 402:",
        "return .insufficientBalance",
        "case 404:",
        "return .notFound",
        "case 429:",
        "return .rateLimited",
        "500...599:",
        "var isRetryable: Bool",
        "case .rateLimited, .server, .transport:",
        "var isConfigurationPause: Bool",
        "case .authentication, .insufficientBalance, .notFound, .configuration:",
        'return "AI 服务鉴权失败，请检查设置"',
        'return "AI 服务余额不足"',
        'return "AI 地址或模型不存在"',
        'return "AI 返回了空回答"',
        "static func mapHTTPStatus(_ status: Int) -> LLMClientError",
        "static func mapTransportError(_ error: Error) -> LLMClientError",
        "static func mapConfigurationError(_ error: LLMConfigurationError) -> LLMClientError",
        "case .cancelled:",
    )),
)
check(
    "LLMClient streams SSE via SSEDecoder, caps error body, discards server error text",
    all(token in llm_file for token in (
        "var decoder = SSEDecoder(contentType: contentType)",
        'decoder.consume(line + "\\n")',
        "decoder.finish()",
        "LLMClientError.mapHTTPStatus(http.statusCode)",
        "if collected.count >= LLMRequestBuilder.maxErrorBodyBytes { break }",
        'continuation.finish(throwing: LLMClientError.streamError("AI 服务返回错误"))',
        "continuation.onTermination = { _ in",
        "task.cancel()",
    )),
)

# ---------------------------------------------------------------- 5. MockLLMClient assertions
mock_file = read(ROOT / "JingYi/AI/MockLLMClient.swift")
mock_body = mock_file.replace("#if DEBUG", "", 1).rsplit("#endif", 1)[0]
check(
    "MockLLMClient strictly #if DEBUG gated",
    mock_file.lstrip().startswith("#if DEBUG")
    and mock_file.rstrip().endswith("#endif")
    and mock_file.count("final class MockLLMClient") == 1
    and "final class MockLLMClient" in mock_body,
)
check(
    "MockLLMClient covers prepared/mixed/general tags + chunked streaming + request recording",
    all(token in mock_file for token in (
        "final class MockLLMClient: LLMClient",
        "static func scriptedAnswer(for messages: [ChatMessage]) -> String",
        "static func targetEnglish(in userMessage: String) -> String",
        "let target = targetEnglish(in: user).lowercased()",
        "<use>prepared</use>",
        "<use>mixed</use>",
        "<use>general</use>",
        "<sources>P1</sources>",
        "<sources>none</sources>",
        "<zh>",
        "<en>",
        "static func chunked(_ text: String, size: Int) -> [String]",
        "recordedRequests.append(messages)",
        "chunkSize: Int = 5",
        "chunkDelay: TimeInterval = 0.04",
        "sleep: @escaping @Sendable (TimeInterval) async -> Void",
        "continuation.onTermination = { _ in",
    )),
)

# ---------------------------------------------------------------- 6. Queue / presentation assertions
queue_file = read(ROOT / "JingYi/AI/AnswerJobQueue.swift")
check(
    "AnswerJobQueue: question priority, FIFO, statement cap 2, removeAll/removePendingStatements",
    all(token in queue_file for token in (
        "struct AnswerJob: Sendable, Equatable",
        "struct AnswerJobQueue: Sendable",
        "static let maxPendingStatements = 2",
        "mutating func enqueue(_ job: AnswerJob) -> [AnswerJob]",
        "guard job.kind == .statement else { return [] }",
        "pending.filter({ $0.kind == .statement }).count > Self.maxPendingStatements",
        "pending.firstIndex(where: { $0.kind == .question })",
        "mutating func dequeue() -> AnswerJob?",
        "mutating func removeAll() -> [AnswerJob]",
        "mutating func removePendingStatements() -> [AnswerJob]",
        "pending.removeAll { $0.kind == .statement }",
    )),
)

presentation_file = read(ROOT / "JingYi/Domain/AnswerPresentation.swift")
check(
    "AnswerPresentation: labels / source title / paused suffix disabled / error / completed+failed-only visibility",
    all(token in presentation_file for token in (
        'static let pausedSuffix = "（已暂停）"',
        'static let preparedLabel = "备课资料"',
        'static let mixedLabel = "备课资料 + AI 补充"',
        'static let generalLabel = "AI 综合回答"',
        'static let sourceTitleSeparator = " · "',
        "static func sourceLabel(mode: AnswerSourceMode?, sourceTitles: [String]) -> String?",
        "case .none:",
        "return nil",
        "case .some(.general):",
        "return generalLabel",
        "static func pausedSuffix(for answer: AIAnswer) -> String?",
        "return nil",
        "static func errorText(for answer: AIAnswer) -> String?",
        "guard answer.status == .failed,",
        "static func isVisible(_ answer: AIAnswer) -> Bool",
        "case .completed:",
        "case .failed:",
        "case .queued, .streaming, .cancelled:",
        "return false",
    )),
)

# ---------------------------------------------------------------- 7. AnswerPipeline assertions
pipeline_file = read(ROOT / "JingYi/AI/AnswerPipeline.swift")
check(
    "AnswerPipeline: @MainActor @Observable single worker + bounded answers",
    all(token in pipeline_file for token in (
        "@MainActor",
        "@Observable",
        "final class AnswerPipeline",
        "static let maxStoredAnswers = 50",
        "static let visibleAnswerLimit = 1",
        "guard workerTask == nil, !queue.pending.isEmpty else { return }",
        "workerGeneration &+= 1",
        "private(set) var runningJobID: UUID?",
        "private(set) var pausedErrorMessage: String?",
        "var pendingJobCount: Int { queue.pendingCount }",
        "var isWorking: Bool { workerTask != nil }",
        "var visibleAnswers: [AIAnswer]",
        "Array(answers.filter(AnswerPresentation.isVisible).suffix(Self.visibleAnswerLimit))",
    )),
)
check(
    "AnswerPipeline: sync enqueue + prompt/parser + finish validation + failure mapping",
    all(token in pipeline_file for token in (
        "func enqueue(_ job: AnswerJob)",
        "status: .queued",
        "for droppedJob in dropped {",
        "markCancelled(droppedJob.id)",
        "startWorkerIfNeeded()",
        "AnswerPromptBuilder.build(AnswerPromptInput(",
        "client.streamEvents(messages: messages)",
        "var parser = AnswerTagParser()",
        "let parsed = parser.ingest(delta)",
        "let final = parser.finish(validSourceIDs: validSourceIDs, titles: titles)",
        "throw LLMClientError.emptyResponse",
        "applyFinal(sanitized, to: job.id)",
        "answers[index].sourceTitles = parsed.sourceTitles",
        "if let mode = parsed.mode {",
    )),
)
check(
    "AnswerPipeline: retry once reusing same id with body cleared and no retry notice; auth pause; cancel keeps body hidden",
    all(token in pipeline_file for token in (
        "llmError.isRetryable && attempt == 0",
        "// 重试过程不显示“失败/重试”提示，也不展示半成品；清空后重试同一答案 id。",
        "clearBody(job.id)",
        "await sleep(retryDelay + jitter)",
        "llmError.isConfigurationPause",
        "pausedErrorMessage = llmError.userMessage",
        "queue.removePendingStatements()",
        "func cancelAllForSuspend()",
        "workerTask?.cancel()",
        "markCancelled(runningID)",
        "func reset()",
        "func resumeAfterConfigurationFix()",
    ))
    and "retryNoticeMessage" not in pipeline_file
    and "markFailed(job.id, message: Self.retryNoticeMessage)" not in pipeline_file,
)
check("AnswerPipeline never mutates captions", "var captions" not in pipeline_file and "captions[" not in pipeline_file)

# ---------------------------------------------------------------- 8. AutoSessionCoordinator assertions
coord_file = read(ROOT / "JingYi/Session/AutoSessionCoordinator.swift")
check(
    "AutoSessionCoordinator: @MainActor @Observable with aggregator + pipeline wiring",
    all(token in coord_file for token in (
        "@MainActor",
        "@Observable",
        "final class AutoSessionCoordinator",
        "let pipeline: AnswerPipeline",
        "ParagraphAggregator(policy: policy, scheduler: resolvedScheduler)",
        "self.aggregator.onProposal = { [weak self] proposal in",
        "pipeline.enqueue(job)",
        "var visibleCaptions: [CaptionSegment]",
        "Array(captions.suffix(3))",
        "var visibleAnswers: [AIAnswer]",
        "let isDemo: Bool",
        "maxStoredCaptions = 50",
        "guard !captions[index].isFinal else { return }",
        '正在恢复字幕连接…',
        '正在聆听…',
    )),
)
ingest_start = coord_file.find("private func ingest(_ snapshot: CaptionSnapshot)")
ingest_end = coord_file.find("/// ParagraphAggregator 回调")
ingest_block = coord_file[ingest_start:ingest_end] if ingest_start != -1 and ingest_end != -1 else ""
check(
    "coordinator caption path is synchronous (no await AI)",
    bool(ingest_block) and "await" not in ingest_block and "pipeline.enqueue(job)" in coord_file,
)
check(
    "coordinator lifecycle: start/suspend/resume/reset with R5 cancel-and-keep semantics",
    all(token in coord_file for token in (
        "func start() async",
        "guard !isRunning else { return }",
        "func stop() async",
        "func suspendForBackground() async",
        "aggregator.suspend()",
        "pipeline.cancelAllForSuspend()",
        "await engine.finish()",
        "func resumeIfNeeded() async",
        "await engine.connect()",
        "func resetSession()",
        "startEventLoopIfNeeded()",
    )),
)

# ---------------------------------------------------------------- 9. UI assertions
caption_file = read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift")
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
view_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
root_file = read(ROOT / "JingYi/App/RootView.swift")
forbidden_ui = ["Button", "TextField", "SecureField", "NavigationStack", "TabView", "Slider(", "Stepper(", "Toggle(", "Link(", "Menu", "toolbar"]
column_text = caption_file + "\n" + answer_file
found_ui = [token for token in forbidden_ui if token in column_text]
check("runtime columns have no interactive controls", not found_ui, repr(found_ui))
stage_forbidden_ui = [token for token in forbidden_ui if token != "Button"]
found_stage_ui = [token for token in stage_forbidden_ui if token in view_file]
check(
    "runtime stage only exposes visible exit subtitle button",
    not found_stage_ui and 'Button("退出字幕")' in view_file,
    repr(found_stage_ui),
)
check(
    "LiveCaptionColumn: last 3 captions, shared styles, wrap, no truncation, auto-scroll",
    all(token in caption_file for token in (
        "struct LiveCaptionColumn: View",
        "let captions: [CaptionSegment]",
        "let scale: Double",
        "DisplayStyle.font(for: .englishCaption, scale: scale)",
        "DisplayStyle.font(for: .chineseCaption, scale: scale)",
        "DisplayStyle.olderCaptionOpacity",
        ".scrollDisabled(true)",
        ".fixedSize(horizontal: false, vertical: true)",
        ".onChange(of: scale)",
        'proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)',
    ))
    and "lineLimit" not in caption_file
    and caption_file.count("fixedSize(horizontal: false, vertical: true)") >= 3,
)
check(
    "AIAnswerColumn: latest visible completed/failed only, failed error line only, shared scale, wrap, progress auto-scroll with manual guard",
    all(token in answer_file for token in (
        "struct AIAnswerColumn: View",
        "let answers: [AIAnswer]",
        "let scale: Double",
        "var readProgress: AnswerReadProgress? = nil",
        "private var latestAnswer: AIAnswer?",
        "answers.last(where: AnswerPresentation.isVisible)",
        "ScrollView(.vertical, showsIndicators: true)",
        "answerCard(answer)",
        ".id(answer.id)",
        "AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles)",
        "AnswerPresentation.errorText(for: answer)",
        "if let error = AnswerPresentation.errorText(for: answer) {",
        "AnswerPresentation.usableBody(answer.chinese)",
        "AnswerPresentation.usableBody(answer.english)",
        "AnswerSegmenter.sentences(text)",
        "DisplayStyle.font(for: .label, scale: scale)",
        "DisplayStyle.font(for: .status, scale: scale)",
        "DisplayStyle.font(for: .chineseAnswer, scale: scale)",
        "DisplayStyle.font(for: .englishAnswer, scale: scale)",
        "ScrollViewReader",
        "AnswerAutoScrollPlan.action(",
        "proxy.scrollTo(\"answer-en-\\(index)\", anchor: .center)",
        "DragGesture(minimumDistance: 8)",
    ))
    and "pausedSuffix" not in answer_file
    and "firstPerson" not in answer_file
    and ".scrollDisabled" not in answer_file
    and "answer-bottom-anchor" not in answer_file
    and "lineLimit" not in answer_file
    and answer_file.count("fixedSize(horizontal: false, vertical: true)") >= 4,
)
check(
    "SubtitleStageView: StageLayout 45/55 layout, iPhone stacked compact mode with safe area, shared fontScale, demo label, hidden system UI",
    all(token in view_file for token in (
        "let coordinator: AutoSessionCoordinator",
        "let displaySettings: DisplaySettingsStore",
        "let scale = displaySettings.fontScale",
        "GeometryReader",
        "import UIKit",
        "UIDevice.current.userInterfaceIdiom == .phone",
        "geometry.safeAreaInsets",
        "StageLayout.axis(",
        "HStack(alignment: .top, spacing: 0)",
        "VStack(alignment: .leading, spacing: 0)",
        "LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)",
        "AIAnswerColumn(",
        "readProgress: coordinator.answerReadProgress",
        "StageLayout.captionExtent(total: Double(contentWidth))",
        "StageLayout.captionExtent(total: Double(contentHeight))",
        'Text("演示模式")',
        ".statusBarHidden(true)",
        ".persistentSystemOverlays(.hidden)",
        "await coordinator.start()",
    ))
    and all(token not in view_file for token in ("size: 30", "size: 32", "size: 26", "size: 25")),
)
check(
    "RootView: AppModel-driven root + DEBUG mock demo coordinator only",
    all(token in root_file for token in (
        "@State private var model: AppModel",
        "AppModel()",
        "SetupFlowView(model: model)",
        "SettingsHomeView(model: model)",
        "SubtitleStageView(",
        "AppScenePhase(phase)",
        "-showDemoStage",
        "-showKnowledgeBase",
        "-showDisplaySettings",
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
    and root_file.index("-showDisplaySettings") < root_file.index("#else"),
)

# ---------------------------------------------------------------- 10. tests presence / counts
REQUIRED_TESTS = {
    "JingYiTests/AnswerJobQueueTests.swift": [
        "testQuestionJumpsAheadOfStatements",
        "testFIFOWithinSameKind",
        "testPendingStatementsKeepOnlyTwoNewestAndReturnDroppedOldest",
        "testQuestionIsNeverDroppedWhenPendingOverflows",
        "testDequeueReturnsNilWhenEmpty",
        "testRemoveAllReturnsEveryPendingJob",
        "testRemovePendingStatementsKeepsQuestions",
    ],
    "JingYiTests/LLMClientTests.swift": [
        "testRequestBuilderNormalizesURLAndSetsHeadersAndBody",
        "testRequestBuilderSendsThinkingDisabledOnlyForDeepSeekModels",
        "testRequestBuilderRejectsEmptyAndInsecureHTTPBaseURL",
        "testConfigurationDefaultsAndRedactedDescriptionHidesAPIKey",
        "testHTTPStatusMappingMatrix",
        "testRetryableAndConfigurationPauseFlags",
        "testUserMessagesAreChineseNonEmptyAndDoNotLeak",
        "testTransportErrorMapping",
        "testConfigurationErrorMappingIsNonRetryableAndPauses",
        "testStreamingSSEWithStubProtocol",
        "testStubProtocolHTTP401MapsToAuthenticationWithoutLeakingBody",
        "testStubProtocolHTTP429MapsToRateLimitedRetryable",
        "testStubProtocolNonStreamingJSONFallback",
        "testStubProtocolSSEErrorFrameMapsToStreamError",
        "testStubProtocolEOFWithoutDoneCompletesWithBody",
        "testStubProtocolTransportFailureMapsToRetryableTransport",
    ],
    "JingYiTests/AnswerPipelineTests.swift": [
        "testEnqueueCreatesQueuedAnswerAndWorkerCompletes",
        "testQuestionDoesNotPreemptRunningStatementAndRunsNext",
        "testQuestionJumpsAheadOfPendingStatements",
        "testStatementTrimmingKeepsTwoNewestAndCancelsOldest",
        "testQuestionsAreNeverDropped",
        "testSingleWorkerNeverRunsConcurrently",
        "testRetryableErrorRetriesOnceWithSameAnswerIDAndClearsBody",
        "testRetryableFailureTwiceMarksFailedWithMappedMessage",
        "testAuthenticationErrorDoesNotRetryPausesAndFailsFast",
        "testAuthenticationErrorDropsPendingStatements",
        "testEmptyResponseMarksFailedWithoutRetry",
        "testCancelAllForSuspendHidesIncompleteAnswersAndKeepsPreviouslyCompletedFinal",
        "testVisibleAnswersKeepsOnlyLatestCompletedAnswer",
        "testStreamingAnswerHiddenUntilCompletedThenReplacesPreviousFinal",
        "testCandidatesProviderFeedsPromptAndSourceTitlesResolve",
        "testPartialStreamingUpdatesModeBeforeBodyAndReplacesBody",
    ],
    "JingYiTests/MockLLMClientTests.swift": [
        "testScriptedAnswerCoversPreparedMixedAndGeneral",
        "testStreamReassemblesChunkedScriptedOutputAndRecordsRequests",
        "testFixedModeStreamsCustomScript",
        "testChunkedHelperSplitsByCharacterSize",
        "testMockOutputFlowsThroughAnswerTagParser",
    ],
    "JingYiTests/AnswerPresentationTests.swift": [
        "testSourceLabelMappingForAllModes",
        "testSourceTitleAppendedOnlyForPreparedAndMixed",
        "testPausedSuffixIsDisabledForCancelledAnswers",
        "testErrorTextOnlyForFailed",
        "testVisibilityRules",
        "testAnswerFontRolesFollowSharedFontScale",
    ],
    "JingYiTests/AutoSessionCoordinatorTests.swift": [
        "testStartSubscribesToEventsAndStopDisconnects",
        "testCaptionUpsertAndFinalImmutability",
        "testVisibleCaptionsAreLastThree",
        "testStoredCaptionsAreBounded",
        "testRuntimeNoticeMapping",
        "testDiagnosticEventsAreNotShown",
        "testStartFailureSetsFailedNotice",
        "testQuestionFinalSynchronouslyCreatesQueuedJobWithoutAwaitingAI",
        "testStatementFinalWaitsForFlushDelayThenCreatesStatementJob",
        "testStatementForcedFlushAtMaxChars",
        "testStatementForcedFlushAtMaxDuration",
        "testDuplicateFinalCaptionIsIngestedOnlyOnce",
        "testQuestionContextIncludesPendingStatementsAndClearsPending",
        "testSuspendForBackgroundCancelsStreamingAndPendingAndResumeDoesNotReplay",
        "testAIFailureDoesNotBlockCaptionUpdates",
        "testMockDemoChainWithMockEngineAndMockLLMClient",
    ],
}
missing_tests: list[str] = []
for rel, methods in REQUIRED_TESTS.items():
    text = read(ROOT / rel)
    for method in methods:
        if not re.search(rf"\bfunc\s+{re.escape(method)}\s*\(", text):
            missing_tests.append(f"{rel}: {method}")
check("M3 required test methods exist", not missing_tests, repr(missing_tests))

total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes M3 tests", total_test_methods >= 450, f"count={total_test_methods}")

llm_tests_file = read(ROOT / "JingYiTests/LLMClientTests.swift")
check(
    "LLMClient tests use URLProtocol stub (no real network) and multi-event SSE fixtures",
    "class StubURLProtocol: URLProtocol" in llm_tests_file
    and "protocolClasses = [StubURLProtocol.self]" in llm_tests_file
    and "https://api.deepseek.com/" in llm_tests_file
    and 'XCTAssertEqual(result.deltas, ["Hi", "there"])' in llm_tests_file,
)

mock_tests_file = read(ROOT / "JingYiTests/MockLLMClientTests.swift")
check(
    "MockLLMClient parser test awaits throwing streams with try (Codemagic b3681d8 compile fix)",
    "func testMockOutputFlowsThroughAnswerTagParser() async throws" in mock_tests_file
    and "for try await chunk in preparedClient.stream(messages: preparedMessages)" in mock_tests_file
    and "for try await chunk in generalClient.stream(messages: generalMessages)" in mock_tests_file
    and "for await chunk in" not in mock_tests_file,
)

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL M3 OFFLINE PIPELINE STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
