"""Static verification for runtime answer echo / duplicate question suppression (jingyi-runtime-echo-guard).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required new source/test files exist.
  2. RuntimeTextGuard is local-only (Foundation, no network / third-party / secret literals).
  3. Normalizer and similarity tokens/thresholds exist.
  4. AutoSessionCoordinator echo filter + duplicate question suppression tokens exist.
  5. AnswerPipeline displayed-answer replacement tokens exist and preserve visible limit 1.
  6. Required new unit test methods exist; total test method count grew.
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
    ROOT / "JingYi/Session/RuntimeTextGuard.swift",
    ROOT / "JingYi/Session/AutoSessionCoordinator.swift",
    ROOT / "JingYi/AI/AnswerPipeline.swift",
    ROOT / "JingYiTests/RuntimeTextGuardTests.swift",
    ROOT / "JingYiTests/AutoSessionCoordinatorTests.swift",
    ROOT / "JingYiTests/AnswerPipelineTests.swift",
]
check("required runtime echo guard files exist", all(path.exists() for path in REQUIRED))

guard = read(REQUIRED[0])
guard_tests = read(REQUIRED[3])
coord = read(REQUIRED[1])
pipeline = read(REQUIRED[2])
coord_tests = read(REQUIRED[4])
pipeline_tests = read(REQUIRED[5])

check(
    "RuntimeTextGuard is local-only Foundation implementation",
    "import Foundation" in guard
    and "URLSession" not in guard
    and "NWConnection" not in guard
    and "AVAudio" not in guard
    and "import UIKit" not in guard,
)

check(
    "RuntimeTextNormalizer: lowercase / punctuation strip / whitespace collapse / CJK tokens",
    all(token in guard for token in (
        "enum RuntimeTextNormalizer",
        "static func normalize(_ text: String) -> String",
        "character.isLetter || character.isNumber",
        "pendingSpace",
        "static func tokens(_ normalized: String) -> [String]",
        "private static func isCJK",
    )),
)

check(
    "RuntimeTextSimilarity: echo / duplicate question / significant difference heuristics + word-level progress",
    all(token in guard for token in (
        "enum RuntimeTextSimilarity",
        "static let minimumEchoTokenCount = 3",
        "static let minimumEchoNormalizedLength = 12",
        "static let echoContainmentRatio = 0.8",
        "static let overlapThreshold = 0.8",
        "static let jaccardThreshold = 0.75",
        "struct AnswerEchoProgress: Equatable, Sendable",
        "static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress",
        "static func isEcho(captionEnglish: String, answerEnglish: String) -> Bool",
        "echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish).isEcho",
        "private static func lcsAlignment(",
        "static func isSimilarNormalized(_ lhs: String, _ rhs: String) -> Bool",
        "static func isSignificantlyDifferent(",
        "isMainContentContained",
    )),
)

check(
    "AutoSessionCoordinator: answer echo filter suppresses captions/aggregator/jobs and updates read progress",
    all(token in coord for token in (
        "static let questionDedupWindow: TimeInterval = 60",
        "private var recentAnsweredQuestions: [(normalized: String, at: Date)] = []",
        "self.pipeline.onAnswerCompleted = { [weak self] answer in",
        "private(set) var answerReadProgress: AnswerReadProgress?",
        "private func answerEcho(for english: String) -> AnswerEchoHit?",
        "RuntimeTextSimilarity.echoProgress(captionEnglish: english, answerEnglish: current.english)",
        "if let echo = answerEcho(for: snapshot.english) {",
        "updateAnswerReadProgress(answerID: echo.answerID, echo: echo.echo)",
        "private(set) var isReadingAnswer: Bool = false",
        "RuntimeTextSimilarity.readingEchoProgress(",
        "private func removeCaption(withID id: UUID)",
        "captions.remove(at: index)",
        "private func cleanupEchoArtifacts(against answerID: UUID)",
        "pipeline.cancelEchoTriggeredJobs(against: current, since: since)",
        "guard echo.isEcho else { return nil }",
        "private func updateAnswerReadProgress(answerID: UUID, echo: AnswerEchoProgress)",
    )),
)

check(
    "AutoSessionCoordinator: duplicate question suppression within 60s + active questions",
    all(token in coord for token in (
        "if proposal.kind == .question, isDuplicateQuestion(proposal.targetEnglish)",
        "private func isDuplicateQuestion(_ english: String) -> Bool",
        "RuntimeTextSimilarity.isSimilarNormalized(normalized, $0.normalized)",
        "answer.status == .queued || answer.status == .streaming",
        "private func recordAnsweredQuestion(_ answer: AIAnswer)",
        "guard answer.kind == .question, answer.status == .completed else { return }",
        "private func pruneRecentQuestions(now: Date)",
        "now.timeIntervalSince($0.at) > Self.questionDedupWindow",
        "recentAnsweredQuestions.removeAll()",
    )),
)

check(
    "AnswerPipeline: only significantly different completed final replaces displayed answer",
    all(token in pipeline for token in (
        "private var displayedAnswerID: UUID?",
        "var onAnswerCompleted: (@MainActor (AIAnswer) -> Void)?",
        "var currentFinalAnswer: AIAnswer?",
        "static let visibleAnswerLimit = 1",
        "Array(answers.filter(AnswerPresentation.isVisible).suffix(Self.visibleAnswerLimit))",
        "RuntimeTextSimilarity.isSignificantlyDifferent(",
        "if shouldReplace {",
        "displayedAnswerID = id",
        "// failed 不得替换已展示的 completed 最终答案；无 completed 时作为兜底错误行。",
        "displayedAnswerID = nil",
    )),
)

required_guard_tests = [
    "testNormalizationLowercasesStripsPunctuationAndCollapsesWhitespace",
    "testEchoDetectsEqualAndContainedAnswerText",
    "testEchoIgnoresShortOrUnrelatedText",
    "testSimilarityDetectsDuplicateQuestionsButNotDifferentOnes",
    "testSignificantlyDifferentAnswers",
]
check(
    "RuntimeTextGuardTests cover normalization / echo / duplicate question / replacement",
    all(f"func {name}()" in guard_tests for name in required_guard_tests),
)

required_coord_tests = [
    "testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption",
    "testDuplicateQuestionWithinWindowDoesNotRegenerateAnswer",
    "testNewQuestionStillGeneratesNewAnswer",
    "testFailedAnswerDoesNotReplaceCurrentFinalAnswer",
    "testCancelledAnswerDoesNotReplaceCurrentFinalAnswer",
]
check(
    "AutoSessionCoordinatorTests cover echo ignored / duplicate question / new question / old answer retained",
    all(f"func {name}()" in coord_tests for name in required_coord_tests),
)

required_pipeline_tests = [
    "testSimilarCompletedAnswerDoesNotReplaceCurrentFinalAnswer",
    "testFailedAnswerDoesNotReplaceCompletedFinalAnswer",
]
check(
    "AnswerPipelineTests cover similar completed and failed not replacing old final answer",
    all(f"func {name}()" in pipeline_tests for name in required_pipeline_tests),
)

all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check(
    "total Swift test method count grew to at least 490",
    all_test_methods >= 490,
    f"found {all_test_methods}",
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL RUNTIME ECHO GUARD STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
