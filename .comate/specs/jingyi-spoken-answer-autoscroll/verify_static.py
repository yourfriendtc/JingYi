"""Static verification for spoken direct answers, unified font sizes and progress auto-scroll.

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required new/modified files exist.
  2. Swift structure scan (comments / strings / balanced delimiters), import / silent / secret audits.
  3. AnswerPromptBuilder: direct spoken role/rules, natural first person, no mechanical prefix, preserved policies.
  4. AnswerPresentation: first-person display prefix removed, meta/empty body filtering.
  5. AnswerPipeline: blank target silent ignore, meta/empty final not completed visible.
  6. DisplayStyle: 24/22/22/24/15 base sizes, shared scaling, settings preview labels, no lineLimit.
  7. RuntimeTextGuard: AnswerEchoProgress + word-level progress and isEcho delegation.
  8. AnswerReadingLayout: segmenter + scroll plan (overflow/new answer/no overflow/manual scroll).
  9. AutoSessionCoordinator: publishes read progress, echo filter still suppresses captions/jobs.
 10. AIAnswerColumn / SubtitleStageView: segments + ScrollViewReader progress scroll + manual scroll guard + preserved behavior.
 11. LLM reasoning_content ignored + thinking disabled preserved.
 12. Required test methods; total test method count; README documented.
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


REQUIRED = [
    "JingYi/AI/AnswerPromptBuilder.swift",
    "JingYi/Domain/AnswerPresentation.swift",
    "JingYi/Domain/AnswerReadingLayout.swift",
    "JingYi/Session/RuntimeTextGuard.swift",
    "JingYi/Session/AutoSessionCoordinator.swift",
    "JingYi/AI/AnswerPipeline.swift",
    "JingYi/AI/LLMClient.swift",
    "JingYi/UI/Display/DisplayStyle.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/UI/Settings/DisplaySettingsView.swift",
    "JingYiTests/AnswerPromptBuilderTests.swift",
    "JingYiTests/AnswerPresentationTests.swift",
    "JingYiTests/AnswerReadingLayoutTests.swift",
    "JingYiTests/RuntimeTextGuardTests.swift",
    "JingYiTests/AutoSessionCoordinatorTests.swift",
    "JingYiTests/AnswerPipelineTests.swift",
    "JingYiTests/DisplaySettingsTests.swift",
    "JingYiTests/LLMClientTests.swift",
    "README.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("required spoken-answer/autoscroll files exist", not missing, repr(missing))


# ---------------------------------------------------------------- Swift structure scan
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

scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "; ".join(scan_errors))

allowed_imports = {"Foundation", "CryptoKit", "SwiftUI", "XCTest", "JingYi", "AVFoundation", "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"}
bad_imports = []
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
    "no Speech code; URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"},
    repr(network_files),
)

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, app_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in app sources", not secret_hits, repr(secret_hits))


# ---------------------------------------------------------------- prompt
builder = read(ROOT / "JingYi/AI/AnswerPromptBuilder.swift")
builder_tests = read(ROOT / "JingYiTests/AnswerPromptBuilderTests.swift")
check(
    "AnswerPromptBuilder: direct spoken role/rules, natural first person, no mechanical prefix, preserved policies",
    all(token in builder for token in (
        'static let promptVersion = "jp-2026-12-30-spoken-direct-v1"',
        "You are an assistant writing a live spoken answer for the candidate. Write only the answer the candidate should say aloud right now.",
        "DIRECT SPOKEN ANSWER — output only what the candidate says aloud, for both QUESTION and STATEMENT:",
        "Never output AI thoughts, analysis, reasoning, a solution walkthrough, restating the question, evaluating the question, opening filler, or \"as an AI\".",
        "Do not mention preparation materials, models, prompts, or source labels in the answer text.",
        "这个问题是……",
        "The question asks…",
        "Let me think…",
        "我认为这是个好问题",
        "FIRST-PERSON VOICE — natural first person singular, both QUESTION and STATEMENT:",
        "use \"我\" or \"我的\" in Chinese where natural",
        "and \"I\" or \"my\" in English where natural",
        "Do NOT mechanically prepend \"我认为：\" or \"I think: \" just to satisfy first person.",
        "Do NOT invent personal experiences, anecdotes, facts, numbers, or citations to sound personal.",
        "Apply the same natural first person singular voice to both QUESTION and STATEMENT tasks.",
        "ANSWER SOURCE POLICY — follow this order strictly:",
        "Never force an irrelevant candidate into the answer.",
        "OUTPUT FORMAT — output ONLY the following four tagged blocks, in this exact order.",
        "<use>prepared|mixed|general</use>",
        "<sources>comma-separated candidate IDs (for example P1,P3), or none</sources>",
        "<zh>Simplified Chinese answer...</zh>",
        "<en>English answer...</en>",
    ))
    and builder.count("Output only the spoken answer: no AI thoughts, analysis, reasoning") == 2
    and builder.count("Use natural first person singular (Chinese \\\"我\\\"/\\\"我的\\\", English \\\"I\\\"/\\\"my\\\") without mechanically prepending") == 2
    and 'for example \\"我认为…\\"' not in builder
    and 'for example \\"I think…\\"' not in builder,
)
check(
    "AnswerPromptBuilderTests assert direct spoken/natural first person/no old mechanical examples",
    all(token in builder_tests for token in (
        "func testSystemPromptDefinesDirectSpokenAnswerAndNaturalFirstPerson()",
        "func testBothTaskInstructionsRequireNaturalFirstPersonAndDirectSpokenAnswer()",
        "DIRECT SPOKEN ANSWER",
        "Never output AI thoughts, analysis, reasoning",
        "这个问题是……",
        "The question asks…",
        "Let me think…",
        "我认为这是个好问题",
        "Do NOT mechanically prepend",
        "without mechanically prepending",
        'XCTAssertFalse(system.contains("for example \\"我认为…\\""))',
    )),
)


# ---------------------------------------------------------------- AnswerPresentation / pipeline
presentation = read(ROOT / "JingYi/Domain/AnswerPresentation.swift")
presentation_tests = read(ROOT / "JingYiTests/AnswerPresentationTests.swift")
check(
    "AnswerPresentation removes display first-person prefix and adds meta/empty filtering",
    all(token in presentation for token in (
        "static let metaCues: [String]",
        "static func usableBody(_ text: String) -> String",
        "static func isMetaOnly(_ text: String) -> Bool",
        "static func hasUsableBody(chinese: String, english: String) -> Bool",
        "!usableBody(chinese).isEmpty || !usableBody(english).isEmpty",
        "hasUsableBody(chinese: answer.chinese, english: answer.english)",
        "static func isVisible(_ answer: AIAnswer) -> Bool",
        "static func sourceLabel(mode: AnswerSourceMode?, sourceTitles: [String]) -> String?",
    ))
    and "firstPerson" not in presentation
    and "我认为：" not in presentation
    and "I think: " not in presentation,
)
check(
    "AnswerPresentationTests cover meta/empty invisibility and no injected prefix",
    all(token in presentation_tests for token in (
        "func testMetaOnlyAndEmptyBodiesAreNotVisible()",
        "func testUsableBodyPreservesTextWithoutAddingFirstPersonPrefix()",
        "AnswerPresentation.isMetaOnly(",
        "AnswerPresentation.usableBody(",
        "AnswerPresentation.hasUsableBody(",
        'hasPrefix("I think: ")',
        'hasPrefix("我认为：")',
    ))
    and "firstPersonChinese" not in presentation_tests
    and "firstPersonEnglish" not in presentation_tests,
)

pipeline = read(ROOT / "JingYi/AI/AnswerPipeline.swift")
pipeline_tests = read(ROOT / "JingYiTests/AnswerPipelineTests.swift")
check(
    "AnswerPipeline ignores blank targets and rejects meta/empty finals without becoming completed",
    all(token in pipeline for token in (
        "let targetEnglish = job.targetEnglish.trimmingCharacters(in: .whitespacesAndNewlines)",
        "let targetChinese = job.targetChinese.trimmingCharacters(in: .whitespacesAndNewlines)",
        "guard !(targetEnglish.isEmpty && targetChinese.isEmpty) else { return }",
        "let usableChinese = AnswerPresentation.usableBody(final.chinese)",
        "let usableEnglish = AnswerPresentation.usableBody(final.english)",
        "guard !usableChinese.isEmpty || !usableEnglish.isEmpty else {",
        "throw LLMClientError.emptyResponse",
        "answers[index].chinese = AnswerPresentation.usableBody(parsed.chinese)",
        "answers[index].english = AnswerPresentation.usableBody(parsed.english)",
        "// 旧缓存为空/元回答：视为 miss，继续走真实请求。",
    )),
)
check(
    "AnswerPipelineTests cover blank target and meta-only final invisibility",
    all(token in pipeline_tests for token in (
        "func testBlankTargetIsSilentlyIgnoredWithoutLLMCall()",
        "func testMetaOnlyFinalAnswerIsNotCompletedVisible()",
        'XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 返回了空回答")',
        "元回答不得成为可见最终答案",
        "元回答不得替换当前最终答案",
    )),
)


# ---------------------------------------------------------------- fonts
style = read(ROOT / "JingYi/UI/Display/DisplayStyle.swift")
display_view = read(ROOT / "JingYi/UI/Settings/DisplaySettingsView.swift")
display_tests = read(ROOT / "JingYiTests/DisplaySettingsTests.swift")
check(
    "DisplayStyle base sizes 24/22/22/24 + label floor 15, shared scale clamp",
    all(token in style for token in (
        "case .englishCaption: return 24",
        "case .chineseCaption: return 22",
        "case .chineseAnswer: return 22",
        "case .englishAnswer: return 24",
        "case .label, .status: return 15",
        "static let minimumLabelFontSize: Double = 15",
        "return max(minimumLabelFontSize, scaled)",
        "static func scaledFontSize(for role: DisplayTextRole, scale: Double) -> Double",
        "static func font(for role: DisplayTextRole, scale: Double) -> Font",
    )),
)
check(
    "DisplaySettingsView previews show 24/22/22/24 titles; tests expect new scaled matrix",
    all(token in display_view for token in (
        "英文原文（基准 24pt）",
        "中文翻译（基准 22pt）",
        "中文回答（基准 22pt）",
        "English answer（基准 24pt）",
        "标签 / 状态（不低于 15pt）",
    ))
    and all(token in display_tests for token in (
        "XCTAssertEqual(DisplayStyle.baseFontSize(for: .englishCaption), 24, accuracy: 0.0001)",
        "XCTAssertEqual(DisplayStyle.baseFontSize(for: .chineseCaption), 22, accuracy: 0.0001)",
        "XCTAssertEqual(DisplayStyle.baseFontSize(for: .chineseAnswer), 22, accuracy: 0.0001)",
        "XCTAssertEqual(DisplayStyle.baseFontSize(for: .englishAnswer), 24, accuracy: 0.0001)",
        ".englishCaption: [19.2, 20.4, 24.0, 30.0, 36.0, 38.4]",
        ".chineseCaption: [17.6, 18.7, 22.0, 27.5, 33.0, 35.2]",
        "DisplayStyle.scaledFontSize(for: .englishCaption, scale: 10.0), 38.4, accuracy: 0.0001",
    )),
)


# ---------------------------------------------------------------- echo progress
guard = read(ROOT / "JingYi/Session/RuntimeTextGuard.swift")
guard_tests = read(ROOT / "JingYiTests/RuntimeTextGuardTests.swift")
check(
    "RuntimeTextGuard: word-level echo progress with LCS and isEcho delegation",
    all(token in guard for token in (
        "struct AnswerEchoProgress: Equatable, Sendable",
        "let isEcho: Bool",
        "let matchedTokenCount: Int",
        "let lastMatchedTokenIndex: Int?",
        "let totalTokenCount: Int",
        "let progress: Double",
        "static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress",
        "echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish).isEcho",
        "private static func lcsAlignment(",
        "if caption == answer {",
    )),
)
check(
    "RuntimeTextGuardTests cover echo progress positions",
    all(token in guard_tests for token in (
        "func testEchoProgressReportsApproximateReadPosition()",
        "RuntimeTextSimilarity.echoProgress(",
        "XCTAssertGreaterThan(prefix.progress, 0)",
        "XCTAssertLessThan(prefix.progress, 0.6)",
        "XCTAssertGreaterThan(middle.progress, prefix.progress)",
        "XCTAssertEqual(full.progress, 1.0, accuracy: 0.0001)",
        "XCTAssertEqual(full.lastMatchedTokenIndex, full.totalTokenCount - 1)",
        "XCTAssertFalse(unrelated.isEcho)",
    )),
)


# ---------------------------------------------------------------- scroll layout
layout = read(ROOT / "JingYi/Domain/AnswerReadingLayout.swift")
layout_tests = read(ROOT / "JingYiTests/AnswerReadingLayoutTests.swift")
check(
    "AnswerReadingLayout: segmenter, overflow check, new-answer top, no-overflow/manual-scroll guards",
    all(token in layout for token in (
        "import Foundation",
        "enum AnswerSegmenter",
        "static func sentences(_ text: String) -> [String]",
        "static func targetSegmentIndex(progress: Double, segments: [String]) -> Int",
        "enum AnswerScrollAction: Equatable, Sendable",
        "case none",
        "case scrollToTop",
        "case scrollToSegment(Int)",
        "struct AnswerReadProgress: Equatable, Sendable",
        "enum AnswerAutoScrollPlan",
        "static func isOverflowing(contentHeight: Double, viewportHeight: Double) -> Bool",
        "contentHeight > viewportHeight + 1",
        "if previousAnswerID != currentAnswerID {",
        "return .scrollToTop",
        "guard !userScrolled,",
        "progressAnswerID == currentAnswerID,",
        "return .scrollToSegment(index)",
    )),
)
check(
    "AnswerReadingLayoutTests cover segmentation/progress/overflow/new answer/no overflow/manual scroll",
    all(token in layout_tests for token in (
        "func testSegmenterSplitsEnglishAndChineseSentences()",
        "func testEchoProgressMapsToAnswerSegment()",
        "func testLongAnswerOverflowingRequiresSegmentScroll()",
        "func testNewAnswerResetsToTop()",
        "func testNoOverflowDoesNotScroll()",
        "func testManualScrollPreventsAutoPullBack()",
        "XCTAssertEqual(action, .scrollToSegment(expectedIndex))",
        "XCTAssertEqual(action, .scrollToTop)",
        "userScrolled: true",
    )),
)


# ---------------------------------------------------------------- coordinator
coord = read(ROOT / "JingYi/Session/AutoSessionCoordinator.swift")
coord_tests = read(ROOT / "JingYiTests/AutoSessionCoordinatorTests.swift")
check(
    "AutoSessionCoordinator publishes read progress and keeps echo suppression/job filtering",
    all(token in coord for token in (
        "private(set) var answerReadProgress: AnswerReadProgress?",
        "private struct AnswerEchoHit",
        "private func answerEcho(for english: String) -> AnswerEchoHit?",
        "RuntimeTextSimilarity.echoProgress(captionEnglish: english, answerEnglish: current.english)",
        "if let echo = answerEcho(for: snapshot.english) {",
        "updateAnswerReadProgress(answerID: echo.answerID, echo: echo.echo)",
        "if let index = captions.firstIndex(where: { $0.id == snapshot.id }),",
        "captions.remove(at: index)",
        "if let existing = answerReadProgress,",
        "existing.answerID == answerID,",
        "existing.echo.progress >= echo.progress",
        "private func resetAnswerReadProgressIfNeeded(completedAnswerID: UUID)",
        "answerReadProgress = nil",
    )),
)
check(
    "AutoSessionCoordinatorTests cover echo progress + filtering/no AnswerJob + new answer clears progress",
    all(token in coord_tests for token in (
        "func testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption()",
        "func testAnswerEchoProgressAdvancesAndClearsOnNewAnswer()",
        "coordinator.answerReadProgress?.answerID",
        "coordinator.answerReadProgress?.echo.progress",
        "回声不生成 AnswerJob",
        "回声不调用 LLM",
        "新答案替换后清空旧朗读进度",
    )),
)


# ---------------------------------------------------------------- UI
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
stage_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
check(
    "AIAnswerColumn: direct body, segments, height measurement, progress scroll, manual scroll guard, no lineLimit",
    all(token in answer_file for token in (
        "struct AIAnswerColumn: View",
        "var readProgress: AnswerReadProgress? = nil",
        "answers.last(where: AnswerPresentation.isVisible)",
        "AnswerPresentation.usableBody(answer.chinese)",
        "AnswerPresentation.usableBody(answer.english)",
        "AnswerSegmenter.sentences(text)",
        "DisplayStyle.font(for: .label, scale: scale)",
        "DisplayStyle.font(for: .status, scale: scale)",
        "DisplayStyle.font(for: .chineseAnswer, scale: scale)",
        "DisplayStyle.font(for: .englishAnswer, scale: scale)",
        "ScrollView(.vertical, showsIndicators: true)",
        "ScrollViewReader",
        "GeometryReader",
        "AnswerContentHeightPreferenceKey",
        "AnswerAutoScrollPlan.action(",
        "proxy.scrollTo(\"answer-en-\\(index)\", anchor: .center)",
        "withAnimation(.easeInOut(duration: 0.35))",
        ".onChange(of: readProgress?.echo.progress)",
        ".onChange(of: latestAnswer?.id)",
        "DragGesture(minimumDistance: 8)",
        "userScrolled = true",
        "proxy.scrollTo(topAnchorID, anchor: .top)",
        "AnswerPresentation.errorText(for: answer)",
        "AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles)",
        "fixedSize(horizontal: false, vertical: true)",
    ))
    and "firstPerson" not in answer_file
    and "lineLimit" not in answer_file
    and ".scrollDisabled" not in answer_file
    and "pausedSuffix" not in answer_file
    and "answer-bottom-anchor" not in answer_file,
)
check(
    "SubtitleStageView passes readProgress and preserves 45/55, safe area, exit button, compact layout",
    all(token in stage_file for token in (
        "let insets: EdgeInsets = compact ? geometry.safeAreaInsets : EdgeInsets()",
        "StageLayout.axis(",
        "StageLayout.captionExtent(total: Double(contentWidth))",
        "StageLayout.captionExtent(total: Double(contentHeight))",
        "readProgress: coordinator.answerReadProgress",
        "RuntimeExitGestureView",
        "RuntimeExitConfirmationOverlay(",
        "frame(minWidth: 44, minHeight: 44)",
        'Button("退出字幕")',
        ".statusBarHidden(true)",
        ".persistentSystemOverlays(.hidden)",
        "await coordinator.start()",
    ))
    and stage_file.count("readProgress: coordinator.answerReadProgress") == 2,
)


# ---------------------------------------------------------------- LLM reasoning / thinking
llm = read(ROOT / "JingYi/AI/LLMClient.swift")
sse = read(ROOT / "JingYi/AI/SSEDecoder.swift")
llm_tests = read(ROOT / "JingYiTests/LLMClientTests.swift")
check(
    "LLM keeps thinking disabled and ignores reasoning_content; explicit test present",
    'static let thinkingDisabledModels: Set<String> = ["deepseek-flash", "deepseek-v4-pro"]' in llm
    and 'static let disabledThinking = LLMThinkingConfig(type: "disabled")' in llm
    and "reasoning" not in llm
    and "reasoning_content" not in sse.split("// role-only")[0]
    and "func testStreamingIgnoresReasoningContentAndOnlyEmitsAnswerContent()" in llm_tests
    and 'XCTAssertEqual(result.deltas, ["Answer"])' in llm_tests,
)


# ---------------------------------------------------------------- tests count + README
all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count grew to at least 545", all_test_methods >= 545, f"found {all_test_methods}")

readme = read(ROOT / "README.md")
check(
    "README documents direct spoken answers, 24/22 fonts, progress auto-scroll and preserved features",
    all(token in readme for token in (
        "24",
        "22",
        "直接",
        "自动滚",
        "朗读",
        "手动滚动",
        "iPhone",
        "iPad",
        "iOS 17",
        "45/55",
    )),
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL SPOKEN ANSWER / FONTS / AUTOSCROLL STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
