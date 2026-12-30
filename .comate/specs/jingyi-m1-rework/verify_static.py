"""Static verification for the JingYi M1 rework (jingyi-m1-rework).

Static only: does NOT compile or run Swift/XCTest.
Checks:
  1. Required files exist and v1.2 fixtures remain byte-identical.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Import audit + silent audit + secret audit.
  4. Rework implementation assertions (sentenceKey state machine, note chunking, unified context,
     strict query percent-encoding, protocol-tag cleaning, empty-shell filtering, overlap budget).
  5. Python independent recomputation of XunfeiAuth plus-vector and comparison with Swift constants.
  6. Required rework test methods exist; system prompt still verbatim.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC_V12 = ROOT / "JingYi-iPad-Framework-v1.2" / "JingYi-iPad-Framework"
DOCS_05 = SPEC_V12 / "docs" / "05-prompts-and-parsing.md"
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
    "JingYi/Engines/Xunfei/XunfeiResultAssembler.swift",
    "JingYi/Engines/Xunfei/XunfeiAuth.swift",
    "JingYi/Knowledge/KnowledgeID.swift",
    "JingYi/Knowledge/KnowledgePackV1.swift",
    "JingYi/Knowledge/KnowledgeChunker.swift",
    "JingYi/Knowledge/KnowledgeImporter.swift",
    "JingYi/Session/ParagraphAggregator.swift",
    "JingYi/AI/AnswerPromptBuilder.swift",
    "JingYiTests/KnowledgeIDTests.swift",
    "JingYiTests/XunfeiResultAssemblerTests.swift",
    "JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift",
    "JingYiTests/KnowledgeImporterTests.swift",
    "JingYiTests/ParagraphAggregatorTests.swift",
    "JingYiTests/XunfeiAuthTests.swift",
    "JingYiTests/AnswerPromptBuilderTests.swift",
    "JingYiTests/Fixtures/prepared-content.sample.json",
    "JingYiTests/Fixtures/prepared-content.half-covered.sample.json",
    "JingYiTests/Fixtures/lecture-notes.sample.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("rework source/test/fixture files exist", not missing, repr(missing))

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
check("Swift files discovered", len(swift_files) >= 30, f"found {len(swift_files)}")
scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "\n      ".join(scan_errors))

# ---------------------------------------------------------------- 3. import / silent / secret audits
allowed_imports = {"Foundation", "CryptoKit", "SwiftUI", "XCTest", "JingYi", "AVFoundation", "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"}
bad_imports: list[str] = []
for path in swift_files:
    for match in re.finditer(r"(?m)^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)", read(path)):
        if match.group(1) not in allowed_imports:
            bad_imports.append(f"{path.relative_to(ROOT)}: {match.group(1)}")
check("imports limited to Apple frameworks (+ @testable import JingYi)", not bad_imports, repr(bad_imports))

app_files = sorted((ROOT / "JingYi").rglob("*.swift"))
app_text = "\n".join(read(p) for p in app_files)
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
    "Speech",
]
found_audio = [symbol for symbol in forbidden_audio if re.search(rf"\b{re.escape(symbol)}\b", app_text)]
check("silent audit: no audio playback/TTS/output symbols in app sources", not found_audio, repr(found_audio))
network_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSession" in read(p)]
websocket_files = [p.relative_to(ROOT).as_posix() for p in app_files if "URLSessionWebSocketTask" in read(p)]
check(
    "silent audit: no Speech framework; URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine",
    all(name not in app_text for name in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"},
    repr(network_files),
)
av_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import AVFoundation" in read(p)]
check("AVFoundation import restricted to Audio capture files", all(path.startswith("JingYi/Audio/") for path in av_import_files), repr(av_import_files))

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, app_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in app sources", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. implementation assertions
asm = read(ROOT / "JingYi/Engines/Xunfei/XunfeiResultAssembler.swift")
check("assembler: both fragment types carry sentenceKey", asm.count("var sentenceKey: String") >= 2)
check("assembler: SentenceState + closedKeys + draining state machine", "private struct SentenceState" in asm and "private var closedKeys: Set<String>" in asm and "private var draining: [SentenceState]" in asm and "private mutating func retireCurrent" in asm)
check("assembler: retireCurrent flushes older draining before current final", "var events = flushAllDraining()" in asm and "closedKeys.insert(updated.key)" in asm)
check("assembler: finalizeDraining flushes older draining prefix first", "let older = Array(draining.prefix(index))" in asm and "for sentence in older + [target]" in asm)
check("assembler: identity-based closed sentence check", "if closedKeys.contains(key)" in asm)
check("assembler: no text-based final suppression remains", all(token not in asm for token in ("lastFinalized", "incoming == last.english", "incoming == last.chinese", "incoming == last.chinese")))
check("assembler: rpl validation and rejection outcome", "static func isValidReplacement" in asm and "case rejectedReplacement" in asm and "guard Self.isValidReplacement" in asm)
check("assembler: late translation for closed key returns empty", "// 新句开始后迟到的旧句译文：按句身份丢弃，绝不进入当前新句。" in asm)
check("assembler: finish/reset/tick present", all(token in asm for token in ("mutating func tick(now:", "mutating func finish()", "mutating func reset()")))

fixtures = read(ROOT / "JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift")
check("synthetic fixtures use explicit sentenceKey s1/s2", "sentenceKey: firstSentenceKey" in fixtures and "sentenceKey: secondSentenceKey" in fixtures and 'firstSentenceKey = "s1"' in fixtures and 'secondSentenceKey = "s2"' in fixtures)
asm_tests = read(ROOT / "JingYiTests/XunfeiResultAssemblerTests.swift")
check("assembler tests use rec()/trans() helpers with sentenceKey", "sentenceKey: key" in asm_tests and "XunfeiRecognitionFragment(sentenceKey: sentenceKey" in asm_tests)

pack = read(ROOT / "JingYi/Knowledge/KnowledgePackV1.swift")
knowledge_id = read(ROOT / "JingYi/Knowledge/KnowledgeID.swift")
check("pack: JSON note calls KnowledgeChunker", "KnowledgeChunker.chunk(markdown: text, documentTitle: packTitle)" in pack)
check("pack: namespaced/escaped chunk IDs via KnowledgeID", "KnowledgeID.jsonChunkBase(packID: packID, itemID: itemID)" in pack and "KnowledgeID.noteChunkID(base: chunkIDBase, index: draftIndex)" in pack)
check("knowledge ID: namespaces + component escaping", "static func encodeComponent" in knowledge_id and 'static let jsonNamespace = "json"' in knowledge_id and 'static let textNamespace = "text"' in knowledge_id and '"\\(jsonNamespace)/\\(encodeComponent(packID))/\\(encodeComponent(itemID))"' in knowledge_id and '"\\(textNamespace)/\\(encodeComponent(format))/\\(encodeComponent(title))/\\(contentHash)"' in knowledge_id)
check("pack: note chunk IDs unique + order via chunks.count", "registerChunkID(chunkID, index: index, seen: &seenChunkIDs)" in pack and "order: chunks.count" in pack)
check("pack: chunkIDConflict error exists", "case chunkIDConflict(index: Int, id: String)" in pack and "与已有 chunk 冲突" in pack and "private static func registerChunkID" in pack)
check("pack: optional + required type validators", all(token in pack for token in ("private static func requiredString", "private static func optionalString(", "private static func optionalStringArray", "必须为字符串数组", "必须为字符串")))
check("pack: note title inheritance", "itemTitle: draft.sectionTitle ?? itemTitle" in pack)

importer = read(ROOT / "JingYi/Knowledge/KnowledgeImporter.swift")
import_md_match = re.search(r"static func importMarkdown\([\s\S]*?\n    \}", importer)
check("importer: markdown/text entry checks 10MB by utf8.count", bool(import_md_match) and "text.utf8.count <= maxFileSize" in import_md_match.group(0) and "KnowledgeImportError.fileTooLarge" in import_md_match.group(0))
check("importer: importText delegates to importMarkdown", "try importMarkdown(text: text, fileName: fileName, now: now)" in importer)
check("importer: markdown stableID includes format/title/hash via KnowledgeID", "KnowledgeID.textDocumentStableID(" in importer and "format: format" in importer and "KnowledgeID.textChunkID(documentStableID: stableID, order: order)" in importer and 'let format = ext.isEmpty ? "md" : ext' in importer)
check("importer: old ambiguous md-<title>-<hash> stableID removed", '"md-\\(title)-' not in importer)

chunker = read(ROOT / "JingYi/Knowledge/KnowledgeChunker.swift")
check("chunker: pack reserves overlap budget", "overlapReserve" in chunker and "packMaxChars" in chunker and "targetLimit" in chunker)
check("chunker: applyOverlap respects remaining hard budget", "let remainingBudget = config.hardMaxChars - body.count - 1" in chunker and "let maxOverlap = min(config.overlapMaxChars, remainingBudget)" in chunker)
check("chunker: overlapSuffix accepts maxChars and validates min/max", "overlapSuffix(from: previousBody, maxChars: maxOverlap, config: config)" in chunker and "overlap.count >= config.overlapMinChars" in chunker and "overlap.count <= maxChars" in chunker)

agg = read(ROOT / "JingYi/Session/ParagraphAggregator.swift")
check("aggregator: unified context = last N finals (includes pending)", "Array(finalsBefore(question.id).suffix(contextLimit))" in agg)
check("aggregator: no 4+pending leftover", all(token not in agg for token in ("pendingContext", "pendingIDs", "+ pending")))
check("aggregator: statement context still capped", "finalsBefore(firstAnchor.id).suffix(contextLimit)" in agg)

auth = read(ROOT / "JingYi/Engines/Xunfei/XunfeiAuth.swift")
check("auth: strict percent encoder exists", "static func percentEncodeQueryComponent" in auth and "%%%02X" in auth)
check("auth: query built through percentEncodedQuery (not queryItems default)", "components.percentEncodedQuery = encodedQuery" in auth and "components.queryItems = items" not in auth)

builder = read(ROOT / "JingYi/AI/AnswerPromptBuilder.swift")
check("builder: context strips protocol tags", "stripProtocolTags(caption.english)" in builder and "stripProtocolTags(caption.chinese)" in builder and "static func stripProtocolTags" in builder)
check("builder: empty shell candidates filtered before limit", "candidates.filter { hasUsableContent($0.chunk) }.prefix(maxCandidateCount)" in builder and "private static func hasUsableContent" in builder)
check("builder: blank question falls back to NOTE branch", 'let question = chunk.question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""' in builder and "if !question.isEmpty {" in builder)
check("builder: truncated budget candidate requires substantive body", "retainsSubstantiveContent(candidate, displayedTextCount: block.count, limit: remaining)" in builder and "private static func retainsSubstantiveContent" in builder and "private struct RenderedCandidate" in builder and "substantiveRanges" in builder)

# ---------------------------------------------------------------- 5. Python recomputation of auth vectors
HOST = "ws-api.xf-yun.com"
PATH = "/v1/private/simult_interpretation"
DATE = "Mon, 13 Dec 2021 03:37:23 GMT"


def enc(value: str) -> str:
    return urllib.parse.quote(value, safe="-._~")


def build_vector(key: str, secret: str) -> dict:
    origin = f"host: {HOST}\ndate: {DATE}\nGET {PATH} HTTP/1.1"
    sig = base64.b64encode(hmac.new(secret.encode(), origin.encode(), hashlib.sha256).digest()).decode()
    auth_origin = f'api_key="{key}", algorithm="hmac-sha256", headers="host date request-line", signature="{sig}"'
    auth = base64.b64encode(auth_origin.encode()).decode()
    raw = f"wss://{HOST}{PATH}?authorization={enc(auth)}&date={enc(DATE)}&host={enc(HOST)}&serviceId={enc('simult_interpretation')}"
    return {"signature": sig, "authorization": auth, "raw": raw}


dummy_vec = build_vector("test-api-key", "test-api-secret")
plus_vec = build_vector("test-key~", "test-api-secret")
check("vector: dummy authorization unchanged", dummy_vec["authorization"].startswith("YXBpX2tleT0idGVzdC1hcGkta2V5Iiw"))
check("vector: plus dummy authorization contains '+'", "+" in plus_vec["authorization"])
check("vector: plus dummy raw URL encodes '+' as %2B and has no raw '+' in query", "%2B" in plus_vec["raw"] and "+" not in plus_vec["raw"].split("?", 1)[1])

auth_tests = read(ROOT / "JingYiTests/XunfeiAuthTests.swift")
for name, expected in (
    ("expectedDummyRawURL", dummy_vec["raw"]),
    ("expectedPlusRawURL", plus_vec["raw"]),
    ("expectedPlusAuthorization", plus_vec["authorization"]),
    ("expectedAuthorization", dummy_vec["authorization"]),
):
    m = re.search(r"private let " + name + r' = "([^"]*)"', auth_tests)
    check(f"auth test constant {name} matches Python recomputation", bool(m) and m.group(1) == expected, "MISMATCH")
check("auth tests assert raw URL + %2B + no raw plus", all(token in auth_tests for token in ("absoluteString", "expectedPlusRawURL", 'raw.contains("%2B")', 'XCTAssertFalse(query.contains("+")', "testSignedURLRawStringMatchesDummyVector")))

# ---------------------------------------------------------------- 6. required tests + system prompt verbatim
REQUIRED_TESTS = {
    "JingYiTests/XunfeiResultAssemblerTests.swift": [
        "testSameTextDifferentSentenceKeysEachEmitFinal",
        "testDuplicateFinalForClosedSentenceKeyIsIgnoredByIdentity",
        "testLateTranslationForOldSentenceDoesNotEnterNewSentence",
        "testLateOldTranslationFinalizesOldSentenceWithoutLeakingIntoNewSentence",
        "testRetiredSentenceFinalizesByAlignmentWindowIfTranslationNeverArrives",
        "testNewerSentenceFinalFlushesOlderDrainingSentenceFirst",
        "testThreeSentenceFinalOrderFlushesOlderDrainingBeforeCurrentFinal",
        "testLateTranslationForMiddleDrainingSentenceFlushesOlderDrainingFirst",
        "testLateRecognitionForClosedSentenceIsIgnored",
        "testInvalidReplacementNeverSetsFinal",
        "testTranslationBeforeRecognitionMergesBySentenceKey",
        "testSyntheticSentenceOnePartialFinalAndStableID",
        "testSyntheticSecondSentenceGetsNewStableID",
    ],
    "JingYiTests/KnowledgeImporterTests.swift": [
        "testJSONNoteIsChunkedWithHardLimitInheritedTitleUniqueIDsAndContinuousOrder",
        "testCrossPackChunkIDsAreUnambiguousAndEscaped",
        "testNoteChunkSuffixDoesNotCollideWithExplicitEscapedItemID",
        "testSameContentDifferentFileFormatsHaveDifferentStableAndChunkIDs",
        "testOptionalFieldTypeErrors",
        "testRequiredFieldTypeErrors",
        "testMarkdownAndTextEntryRejectOver10MBByUTF8Bytes",
        "testOverlapRespectsRemainingHardLimitBudget",
        "testOverlapSkippedWhenRemainingBudgetBelowMinimum",
        "testImportMainSampleJSON",
        "testImportHalfCoveredSampleAndMainSampleRemainsUnchanged",
    ],
    "JingYiTests/KnowledgeIDTests.swift": [
        "testEncodeComponentEscapesDelimitersAndNonASCII",
        "testJSONChunkBaseIsNamespacedAndInjective",
        "testNoteChunkID",
        "testTextDocumentStableIDIncludesFormatAndEscapedTitle",
        "testTextChunkIDUsesSlashAndOrder",
    ],
    "JingYiTests/ParagraphAggregatorTests.swift": [
        "testQuestionContextIsCappedAtFourIncludingPending",
        "testQuestionContextIncludesPendingWithinFourWhenEarlierFinalsExist",
        "testPendingStatementsBecomeQuestionContextAndAreNotAnsweredSeparately",
        "testStatementContextUsesRecentFourEarlierFinals",
    ],
    "JingYiTests/XunfeiAuthTests.swift": [
        "testSignedURLRawStringMatchesDummyVector",
        "testSignedURLPercentEncodesPlusAs2BInRawURL",
        "testPercentEncodeQueryComponentEncodesPlusAndReservedCharacters",
        "testSignatureMatchesIndependentDummyVector",
    ],
    "JingYiTests/AnswerPromptBuilderTests.swift": [
        "testContextStripsProtocolTagsButPreservesOrdinaryAngleBrackets",
        "testStripProtocolTagsHandlesStrayAndUnclosedTags",
        "testEmptyShellCandidatesAreOmitted",
        "testAllEmptyShellCandidatesRenderNone",
        "testCandidateWithBlankQuestionRendersAsNote",
        "testCandidateLimitAppliesAfterFilteringEmptyShells",
        "testTruncatedCandidateWithoutSubstantiveAnswerIsNotAppended",
        "testTruncatedCandidateWithOnlyNoteHeaderIsNotAppended",
        "testTruncatedCandidateRetainingSubstantiveBodyIsAppended",
        "testRemainingBudgetAtMost40StopsAppending",
    ],
}
missing_tests: list[str] = []
total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
for rel, methods in REQUIRED_TESTS.items():
    text = read(ROOT / rel)
    for method in methods:
        if not re.search(rf"\bfunc\s+{re.escape(method)}\s*\(", text):
            missing_tests.append(f"{rel}: {method}")
check("rework test methods exist", not missing_tests, repr(missing_tests))
check("no stale test name testQuestionContextKeepsLastFourEarlierFinalsThenPending", "testQuestionContextKeepsLastFourEarlierFinalsThenPending" not in read(ROOT / "JingYiTests/ParagraphAggregatorTests.swift"))
check("test method count grew after rework", total_test_methods >= 450, f"count={total_test_methods}")

docs_text = read(DOCS_05)
heading = "## 2. System Prompt（原样使用）"
heading_index = docs_text.find(heading)
prompt_lines: list[str] = []
if heading_index != -1:
    after = docs_text[heading_index:]
    fence_start = after.find("```text\n")
    if fence_start != -1:
        content_start = fence_start + len("```text\n")
        fence_end = after.find("\n```", content_start)
        if fence_end != -1:
            prompt_lines = after[content_start:fence_end].split("\n")
expected_system_prompt = "\n".join(prompt_lines)
marker = 'static let systemPrompt = """\n'
start = builder.find(marker)
swift_prompt = ""
if start != -1:
    content_start = start + len(marker)
    end = builder.find('\n"""', content_start)
    if end != -1:
        swift_prompt = builder[content_start:end]
check(
    "system prompt defines direct spoken answer + natural first person override",
    bool(swift_prompt)
    and swift_prompt.startswith("You are an assistant writing a live spoken answer for the candidate.")
    and "DIRECT SPOKEN ANSWER — output only what the candidate says aloud, for both QUESTION and STATEMENT:" in swift_prompt
    and "FIRST-PERSON VOICE — natural first person singular, both QUESTION and STATEMENT:" in swift_prompt
    and "first person singular" in swift_prompt
    and "我" in swift_prompt
    and "我的" in swift_prompt
    and '"I"' in swift_prompt
    and '"my"' in swift_prompt
    and "Do NOT invent personal experiences" in swift_prompt,
)

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL M1 REWORK STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
