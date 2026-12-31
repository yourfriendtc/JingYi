"""Static verification for runtime question merge, reading echo state and answer top scroll fix.

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required new/modified files exist.
  2. Swift structure scan (comments / strings / balanced delimiters), import / silent / secret audits.
  3. QuestionFragmentMergePolicy: 0.8s completion, question mark termination, duplicate/revision/append, merge, unrelated next sentence.
  4. RuntimeTextGuard: strong echo preserved + readingEchoProgress low-threshold approximate matching.
  5. AnswerReadingLayout: AnswerManualScrollDetector + existing auto-scroll plan preserved.
  6. ParagraphAggregator: ingestMergedQuestion + discardEchoSegments + existing statement aggregation preserved.
  7. AnswerJobQueue / AnswerPipeline: removePending + cancelEchoTriggeredJobs without touching displayed answer.
  8. AutoSessionCoordinator: pending question merge buffer, lifecycle cleanup, reading state, final echo removal, cleanup artifacts.
  9. AIAnswerColumn / SubtitleStageView: top anchor before answer content, Chinese before English, manual scroll detector, progress scroll.
 10. Required test methods; total test method count; README documented.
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
    "JingYi/Session/QuestionMergePolicy.swift",
    "JingYi/Session/RuntimeTextGuard.swift",
    "JingYi/Session/ParagraphAggregator.swift",
    "JingYi/Session/AutoSessionCoordinator.swift",
    "JingYi/AI/AnswerJobQueue.swift",
    "JingYi/AI/AnswerPipeline.swift",
    "JingYi/Domain/AnswerReadingLayout.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYiTests/RuntimeTextGuardTests.swift",
    "JingYiTests/AutoSessionCoordinatorTests.swift",
    "JingYiTests/AnswerReadingLayoutTests.swift",
    "JingYiTests/ParagraphAggregatorTests.swift",
    "README.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("required question-merge/reading-echo/scroll files exist", not missing, repr(missing))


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


# ---------------------------------------------------------------- QuestionMergePolicy
merge_policy = read(ROOT / "JingYi/Session/QuestionMergePolicy.swift")
check(
    "QuestionMergePolicy: 0.8s completion, question mark, duplicate/revision/append, merge, unrelated sentence",
    all(token in merge_policy for token in (
        "import Foundation",
        "enum QuestionFragmentRelation: Equatable, Sendable",
        "case append",
        "case duplicate",
        "case revision",
        "enum QuestionFragmentMergePolicy",
        "static let completionDelay: TimeInterval = 0.8",
        "static func endsWithQuestionMark(english: String, chinese: String) -> Bool",
        "static func relation(",
        "static func merge(",
        "static func isClearlyUnrelatedNextSentence(",
        "englishQuestionContinuationOpeners",
        "chineseQuestionContinuationOpeners",
        "englishContinuationOpeners",
        "if newEn.contains(existingEn), existingEn.count >= 3 { return .revision }",
        "if existingEn.contains(newEn), newEn.count >= 3 { return .duplicate }",
        "return .append",
        'mergeLanguage(existing: existingEnglish, new: newEnglish, separator: " ")',
        'mergeLanguage(existing: existingChinese, new: newChinese, separator: "")',
        "endsWithSentencePunctuation",
        "startsWithQuestionContinuationOpener",
    ))
    and "import SwiftUI" not in merge_policy
    and "import UIKit" not in merge_policy
    and "URLSession" not in merge_policy,
)


# ---------------------------------------------------------------- RuntimeTextGuard
guard = read(ROOT / "JingYi/Session/RuntimeTextGuard.swift")
check(
    "RuntimeTextGuard: strong echo preserved + readingEchoProgress low-threshold approximate match",
    all(token in guard for token in (
        "static let minimumEchoTokenCount = 3",
        "static let minimumEchoNormalizedLength = 12",
        "static let echoContainmentRatio = 0.8",
        "static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress",
        "echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish).isEcho",
        "static let minimumReadingEchoTokenCount = 2",
        "static let minimumReadingEchoNormalizedLength = 4",
        "static func isReadingEcho(captionEnglish: String, answerEnglish: String) -> Bool",
        "static func readingEchoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress",
        "let strong = echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish)",
        "if strong.isEcho { return strong }",
        "let minWindow = max(1, captionTokens.count - 1)",
        "let maxWindow = min(total, captionTokens.count + 1)",
        "private static func readingEchoMaximumMismatch(for tokenCount: Int) -> Int",
        "private static func tokenEditDistance(_ lhs: [String], _ rhs: [String], limit: Int) -> Int",
        "if tokenCount < 4 { return 0 }",
        "return min(2, max(1, tokenCount / 4))",
    ))
    and "import Foundation" in guard
    and "URLSession" not in guard
    and "AVAudio" not in guard,
)


# ---------------------------------------------------------------- AnswerReadingLayout
layout = read(ROOT / "JingYi/Domain/AnswerReadingLayout.swift")
check(
    "AnswerReadingLayout: manual scroll detector + existing segmenter/auto-scroll plan preserved",
    all(token in layout for token in (
        "enum AnswerSegmenter",
        "enum AnswerAutoScrollPlan",
        "contentHeight > viewportHeight + 1",
        "if previousAnswerID != currentAnswerID {",
        "return .scrollToTop",
        "return .scrollToSegment(index)",
        "enum AnswerManualScrollDetector",
        "static let minimumVerticalTranslation: Double = 16",
        "static let horizontalDominanceRatio: Double = 1.5",
        "static func isManualScroll(horizontalTranslation: Double, verticalTranslation: Double) -> Bool",
        "guard horizontalTranslation.isFinite, verticalTranslation.isFinite else { return false }",
        "guard vertical >= minimumVerticalTranslation else { return false }",
        "return vertical >= horizontal * horizontalDominanceRatio",
    )),
)


# ---------------------------------------------------------------- ParagraphAggregator
aggregator = read(ROOT / "JingYi/Session/ParagraphAggregator.swift")
check(
    "ParagraphAggregator: ingestMergedQuestion + discardEchoSegments + statement aggregation preserved",
    all(token in aggregator for token in (
        "func ingest(_ segment: CaptionSegment)",
        "func ingestMergedQuestion(_ segment: CaptionSegment)",
        "emitQuestion(segment)",
        "func discardEchoSegments(where predicate: (CaptionSegment) -> Bool)",
        "pending.removeAll(where: predicate)",
        "finalHistory.removeAll(where: predicate)",
        "cancelFlushTimer()",
        "private func handleStatement(_ segment: CaptionSegment)",
        "policy.statementFlushDelay",
        "policy.maxParagraphDuration",
        "policy.maxParagraphChars",
        "} else if !interviewMode {",
    )),
)


# ---------------------------------------------------------------- Queue / pipeline
queue = read(ROOT / "JingYi/AI/AnswerJobQueue.swift")
pipeline = read(ROOT / "JingYi/AI/AnswerPipeline.swift")
cancel_start = pipeline.find("func cancelEchoTriggeredJobs(against answer: AIAnswer, since: Date) -> Int")
cancel_block = pipeline[cancel_start:cancel_start + 1800] if cancel_start >= 0 else ""
check(
    "AnswerJobQueue / AnswerPipeline: removePending + cancelEchoTriggeredJobs without touching displayed answer",
    all(token in queue for token in (
        "mutating func removePending(where predicate: (AnswerJob) -> Bool) -> [AnswerJob]",
        "let removed = pending.filter(predicate)",
        "pending.removeAll(where: predicate)",
    ))
    and all(token in pipeline for token in (
        "func cancelEchoTriggeredJobs(against answer: AIAnswer, since: Date) -> Int",
        "job.createdAt >= since",
        "RuntimeTextSimilarity.readingEchoProgress(",
        "markCancelled(job.id)",
        "workerGeneration &+= 1",
        "workerTask?.cancel()",
        "markCancelled(runningID)",
        "startWorkerIfNeeded()",
    ))
    and "displayedAnswerID" not in cancel_block,
)


# ---------------------------------------------------------------- AutoSessionCoordinator
coord = read(ROOT / "JingYi/Session/AutoSessionCoordinator.swift")
coord_tests = read(ROOT / "JingYiTests/AutoSessionCoordinatorTests.swift")
check(
    "AutoSessionCoordinator: question merge buffer with in-place caption update and 0.8s timer",
    all(token in coord for token in (
        "static let readingStateTimeout: TimeInterval = 2.0",
        "private struct PendingQuestion",
        "let logicalCaptionID: UUID",
        "@ObservationIgnored private var pendingQuestion: PendingQuestion?",
        "@ObservationIgnored private var questionCompletionToken: UUID?",
        "QuestionFragmentMergePolicy.relation(",
        "QuestionFragmentMergePolicy.isClearlyUnrelatedNextSentence(",
        "QuestionFragmentMergePolicy.endsWithQuestionMark(",
        "QuestionFragmentMergePolicy.merge(",
        "private func processFinalSegment(_ segment: CaptionSegment)",
        "private func mergeIntoPendingQuestion(_ snapshot: CaptionSnapshot)",
        "private func removeCaptionIfNeeded(for id: UUID, keeping logicalID: UUID)",
        "private func flushPendingQuestion()",
        "aggregator.ingestMergedQuestion(segment)",
        "private func scheduleQuestionCompletionTimer()",
        "after: QuestionFragmentMergePolicy.completionDelay",
        "private func cancelQuestionCompletionTimer()",
        "private func clearPendingQuestion()",
    ))
    and coord.count("clearPendingQuestion()") >= 5
    and "captions[index].english = merged.english" in coord
    and "captions[index].chinese = merged.chinese" in coord,
)

check(
    "AutoSessionCoordinator: reading state, final echo removal, cleanup artifacts and preserved echo/dedup",
    all(token in coord for token in (
        "private(set) var isReadingAnswer: Bool = false",
        "@ObservationIgnored private var readingAnswerID: UUID?",
        "@ObservationIgnored private var readingExitToken: UUID?",
        "if let echo = answerEcho(for: snapshot.english) {",
        "updateAnswerReadProgress(answerID: echo.answerID, echo: echo.echo)",
        "private func answerEcho(for english: String) -> AnswerEchoHit?",
        "RuntimeTextSimilarity.echoProgress(captionEnglish: english, answerEnglish: current.english)",
        "RuntimeTextSimilarity.readingEchoProgress(captionEnglish: english, answerEnglish: current.english)",
        "guard echo.isEcho else { return nil }",
        "private func handleAnswerEcho(_ hit: AnswerEchoHit, snapshot: CaptionSnapshot)",
        "private func removeCaption(withID id: UUID)",
        "captions.remove(at: index)",
        "private func enterReadingState(answerID: UUID)",
        "private func exitReadingState()",
        "private func cleanupEchoArtifacts(against answerID: UUID)",
        "let since = current.completedAt ?? current.createdAt",
        "captions.removeAll { echoCaptionIDs.contains($0.id) }",
        "aggregator.discardEchoSegments { segment in",
        "pipeline.cancelEchoTriggeredJobs(against: current, since: since)",
        "private func isClearlyUnrelatedQuestion(_ snapshot: CaptionSnapshot) -> Bool",
        "isClearlyUnrelatedQuestion(snapshot)",
        "if let existing = answerReadProgress,",
        "existing.echo.progress >= echo.progress",
        "private func resetAnswerReadProgressIfNeeded(completedAnswerID: UUID)",
        "answerReadProgress = nil",
        "exitReadingState()",
        "static let questionDedupWindow: TimeInterval = 60",
        "private func isDuplicateQuestion(_ english: String) -> Bool",
    )),
)
check(
    "AutoSessionCoordinatorTests cover question merge / reading state / echo cleanup",
    all(token in coord_tests for token in (
        "func testQuestionFragmentsMergeIntoSingleCaptionAndEnqueueOnce()",
        "func testQuestionWithQuestionMarkCompletesImmediatelyOnce()",
        "func testConsecutiveDifferentQuestionsAreNotMerged()",
        "func testDuplicateQuestionSnapshotDoesNotRepeatDisplay()",
        "func testPendingQuestionFlushesWhenUnrelatedNextSentenceArrives()",
        "func testReadingStateFiltersShortPrefixAndMisreadEchoFragments()",
        "func testFinalEchoCaptionIsRemovedEvenWhenAlreadyFinal()",
        "func testEchoTriggeredAnswerJobIsCancelledAndDoesNotReplaceCurrentAnswer()",
        "func testReadingStateExitsOnUnrelatedQuestionAndNewQuestionStillAnswers()",
        "func testReadingStateTimesOutWithoutEcho()",
        "func testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption()",
        "func testAnswerEchoProgressAdvancesAndClearsOnNewAnswer()",
        "coordinator.isReadingAnswer",
        "final 回声字幕也要移除",
        "短片段 I have 不显示",
        "读错一个词仍过滤",
        "回声触发的任务被取消",
    )),
)


# ---------------------------------------------------------------- UI
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
stage_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
anchor_pos = answer_file.find(".id(topAnchorID)")
card_pos = answer_file.find("answerCard(answer)")
card_content_start = answer_file.find("private func cardContent")
card_content = answer_file[card_content_start:] if card_content_start >= 0 else ""
zh_pos = card_content.find("AnswerPresentation.usableBody(answer.chinese)")
en_pos = card_content.find("AnswerPresentation.usableBody(answer.english)")
check(
    "AIAnswerColumn: top anchor before answer content, Chinese before English, manual scroll detector, progress scroll",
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
        'proxy.scrollTo("answer-en-\\(index)", anchor: .center)',
        "withAnimation(.easeInOut(duration: 0.35))",
        ".onChange(of: readProgress?.echo.progress)",
        ".onChange(of: latestAnswer?.id)",
        "DragGesture(minimumDistance: 8)",
        "AnswerManualScrollDetector.isManualScroll(",
        "userScrolled = true",
        "proxy.scrollTo(topAnchorID, anchor: .top)",
        "AnswerPresentation.errorText(for: answer)",
        "AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles)",
        "fixedSize(horizontal: false, vertical: true)",
    ))
    and anchor_pos >= 0 and card_pos >= 0 and anchor_pos < card_pos
    and zh_pos >= 0 and en_pos >= 0 and zh_pos < en_pos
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


# ---------------------------------------------------------------- other tests + README
guard_tests = read(ROOT / "JingYiTests/RuntimeTextGuardTests.swift")
layout_tests = read(ROOT / "JingYiTests/AnswerReadingLayoutTests.swift")
agg_tests = read(ROOT / "JingYiTests/ParagraphAggregatorTests.swift")
check(
    "RuntimeTextGuardTests / AnswerReadingLayoutTests / ParagraphAggregatorTests cover new pure logic",
    all(token in guard_tests for token in (
        "func testReadingEchoAcceptsShortPrefixAndSingleMisreadWord()",
        "func testReadingEchoRejectsUnrelatedAndTooShortText()",
        "RuntimeTextSimilarity.readingEchoProgress(",
        "RuntimeTextSimilarity.isReadingEcho(",
        "XCTAssertFalse(RuntimeTextSimilarity.isEcho(captionEnglish: \"I have\"",
    ))
    and all(token in layout_tests for token in (
        "func testInitialLongAnswerScrollsToTopBeforeReading()",
        "func testReadingProgressScrollsToSecondAndThirdEnglishSegments()",
        "func testNewAnswerResetsToTopAfterReadingProgress()",
        "func testManualScrollDetectorIgnoresSmallSystemTouches()",
        "AnswerManualScrollDetector.isManualScroll(",
        "XCTAssertEqual(secondAction, .scrollToSegment(1))",
        "XCTAssertEqual(thirdAction, .scrollToSegment(2))",
    ))
    and all(token in agg_tests for token in (
        "func testIngestMergedQuestionEmitsQuestionWithPriorContext()",
        "aggregator.ingestMergedQuestion(",
        "合并问句完成后 pending 陈述不再单独成段",
    )),
)

all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count grew to at least 579", all_test_methods >= 579, f"found {all_test_methods}")

readme = read(ROOT / "README.md")
check(
    "README documents question merge, reading echo state, top anchor/scroll fix and Codemagic pending",
    all(token in readme for token in (
        "QuestionMergePolicy",
        "问句合并",
        "朗读",
        "顶部锚点",
        "0.8",
        "2.0",
        "Codemagic",
        "iOS Unsigned IPA",
    )),
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL RUNTIME CAPTION STABILITY STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
