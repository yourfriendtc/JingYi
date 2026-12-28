"""Static verification for JingYi M2 offline stage (AudioCapture / Mock / temporary stage / XunfeiWireModels).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to real Xunfei or DeepSeek.
Checks:
  1. Required files exist; v1.2 fixtures unchanged.
  2. Swift structure scan.
  3. Import / silent / capture-only / no-network / secret audits.
  4. M2 implementation assertions (AudioChunker, AudioCaptureService capture-only,
     MockTranslationEngine strictly DEBUG-gated, temporary stage without controls + demo label,
     XunfeiWireModels centralized pending-verification config + tts_results not decoded).
  5. Required test methods exist.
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
    "JingYi/Audio/AudioChunk.swift",
    "JingYi/Audio/MicrophonePermission.swift",
    "JingYi/Audio/AudioCaptureService.swift",
    "JingYi/Engines/SpeechTranslationEngine.swift",
    "JingYi/Engines/MockTranslationEngine.swift",
    "JingYi/Engines/Xunfei/XunfeiWireModels.swift",
    "JingYi/Session/AutoSessionCoordinator.swift",
    "JingYi/UI/Runtime/LiveCaptionColumn.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/App/RootView.swift",
    "JingYiTests/AudioCaptureTests.swift",
    "JingYiTests/MockTranslationEngineTests.swift",
    "JingYiTests/AutoSessionCoordinatorTests.swift",
    "JingYiTests/XunfeiWireModelsTests.swift",
    "JingYiTests/Fixtures/prepared-content.sample.json",
    "JingYiTests/Fixtures/prepared-content.half-covered.sample.json",
    "JingYiTests/Fixtures/lecture-notes.sample.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("M2 source/test files exist", not missing, repr(missing))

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

check("Swift files discovered", len(swift_files) >= 45, f"found {len(swift_files)}")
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
    "silent audit: no Speech framework / no old V1 engine; URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"},
    repr(network_files),
)

av_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import AVFoundation" in read(p)]
check(
    "AVFoundation only imported by Audio capture files",
    set(av_import_files) <= {"JingYi/Audio/AudioCaptureService.swift", "JingYi/Audio/MicrophonePermission.swift"},
    repr(av_import_files),
)
engine_symbol_files = [p.relative_to(ROOT).as_posix() for p in app_files if re.search(r"\bAVAudioEngine\b|\bAVAudioSession\b|\bAVAudioConverter\b|\binstallTap\b", read(p))]
check("audio capture symbols only in AudioCaptureService.swift", engine_symbol_files == ["JingYi/Audio/AudioCaptureService.swift"], repr(engine_symbol_files))

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, app_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in app sources", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. implementation assertions
chunk_file = read(ROOT / "JingYi/Audio/AudioChunk.swift")
check("AudioChunk constants and PCM16Chunker API", all(token in chunk_file for token in ("samplesPerChunk: Int = 640", "bytesPerChunk: Int = 1_280", "struct PCM16Chunker", "func append(_ samples: [Int16]", "flushRemainderByZeroPadding", "pcm16LEData", "littleEndian")))
check(
    "PCM16GainProcessor: bounded 1.0-4.0x conservative default 2.0x + saturation clamp",
    all(token in chunk_file for token in (
        "enum PCM16GainProcessor",
        "static let minInputGain: Double = 1.0",
        "static let maxInputGain: Double = 4.0",
        "static let defaultInputGain: Double = 2.0",
        "static func clamp(_ gain: Double) -> Double",
        "guard gain.isFinite else { return defaultInputGain }",
        "static func apply(_ samples: [Int16], gain: Double) -> [Int16]",
        "if scaled >= Double(Int16.max)",
        "return Int16.max",
        "if scaled <= Double(Int16.min)",
        "return Int16.min",
    )),
)

capture_file = read(ROOT / "JingYi/Audio/AudioCaptureService.swift")
check("capture config is capture-only .playAndRecord without defaultToSpeaker", all(token in capture_file for token in (".playAndRecord", ".mixWithOthers", ".allowBluetoothHFP", "sessionOptions")) and ".defaultToSpeaker" not in capture_file)
check("capture uses input tap + AVAudioConverter to 16k PCM16", all(token in capture_file for token in ("AVAudioEngine", "inputNode", "installTap(onBus: 0", "AVAudioConverter", ".pcmFormatInt16", "16_000", "PCM16Chunker", "copyBuffer")))
check(
    "capture inputGain config 2.0x default + clamped AudioConversionPipeline before PCM16Chunker",
    all(token in capture_file for token in (
        "protocol AudioInputGainControlling: AnyObject",
        "static let defaultInputGain: Double = PCM16GainProcessor.defaultInputGain",
        "var inputGain: Double = PCM16GainProcessor.defaultInputGain",
        "var effectiveInputGain: Double",
        "static func clampInputGain(_ gain: Double) -> Double",
        "func setInputGain(_ gain: Double)",
        "var currentInputGain: Double",
        "inputGainProvider: @escaping () -> Double",
        "PCM16GainProcessor.apply(samples, gain: inputGainProvider())",
        "chunker.append(amplified, capturedAt: capturedAt)",
        "final class AudioConversionPipeline",
    ))
    and ".defaultToSpeaker" not in capture_file,
)
check("capture handles interruption/route/reset/background", all(token in capture_file for token in ("interruptionNotification", "routeChangeNotification", "mediaServicesWereResetNotification", "suspendForBackground", "resumeIfSuspended", "removeTap")))
check("capture permission denied does not prompt at runtime", "MicrophonePermission.currentStatus() == .granted" in capture_file and "requestRecordPermission" not in capture_file)

permission_file = read(ROOT / "JingYi/Audio/MicrophonePermission.swift")
check("MicrophonePermission uses AVAudioApplication", "AVAudioApplication.shared.recordPermission" in permission_file and "AVAudioApplication.requestRecordPermission" in permission_file)

engine_protocol = read(ROOT / "JingYi/Engines/SpeechTranslationEngine.swift")
check("SpeechTranslationEngine protocol shape", all(token in engine_protocol for token in ("enum EngineConnectionState", "enum TranslationEngineEvent", "protocol SpeechTranslationEngine", "func connect() async throws", "func push(_ chunk: AudioChunk) async", "func finish() async", "func disconnect() async")))

mock_file = read(ROOT / "JingYi/Engines/MockTranslationEngine.swift")
# Extract outside #if DEBUG/#endif to ensure mock is fully gated.
mock_body = mock_file.replace("#if DEBUG", "", 1).rsplit("#endif", 1)[0]
check("MockTranslationEngine strictly #if DEBUG gated", mock_file.lstrip().startswith("#if DEBUG") and mock_file.rstrip().endswith("#endif") and mock_file.count("final class MockTranslationEngine") == 1 and "final class MockTranslationEngine" in mock_body)
check("mock script has question + 2 statements + Chinese + reconnect + fresh UUID", all(token in mock_file for token in ("Why does sleep matter for memory?", "为什么睡眠对记忆很重要？", "Sleep supports memory consolidation.", "During slow-wave sleep", "simulateReconnect", ".reconnecting(attempt: 1)", "UUID()", "waitForCompletion")))
check("mock can be awaited in tests without real sleep", "sleep: @escaping @Sendable (TimeInterval) async -> Void" in mock_file)

model_file = read(ROOT / "JingYi/Session/AutoSessionCoordinator.swift")
check("runtime coordinator is @MainActor @Observable", "@MainActor" in model_file and "@Observable" in model_file and "final class AutoSessionCoordinator" in model_file)
check("coordinator upsert + final immutability + recent 3 + demo flag", all(token in model_file for token in ("guard !captions[index].isFinal", "Array(captions.suffix(3))", "isDemo", "maxStoredCaptions = 50", '正在恢复字幕连接…', '正在聆听…')))

view_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
caption_file = read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift")
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
display_style_file = read(ROOT / "JingYi/UI/Display/DisplayStyle.swift")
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
    "runtime stage uses shared DisplayStyle + demo label + hidden system UI",
    all(token in view_file for token in (
        'Text("演示模式")',
        ".statusBarHidden(true)",
        ".persistentSystemOverlays(.hidden)",
        "DisplayStyle.paper",
        "DisplayStyle.ink",
        "DisplayStyle.font(for: .label, scale: scale)",
        "DisplayStyle.font(for: .status, scale: scale)",
        "displaySettings.fontScale",
        "LiveCaptionColumn(",
        "AIAnswerColumn(",
    )) and all(token in caption_file for token in (
        "DisplayStyle.font(for: .englishCaption, scale: scale)",
        "DisplayStyle.font(for: .chineseCaption, scale: scale)",
        "DisplayStyle.olderCaptionOpacity",
    )) and all(token in answer_file for token in (
        "DisplayStyle.font(for: .chineseAnswer, scale: scale)",
        "DisplayStyle.font(for: .englishAnswer, scale: scale)",
    )) and all(token in display_style_file for token in (
        "0xF6 / 255.0",
        "0x15 / 255.0",
        "case .englishCaption: return 30",
        "case .chineseCaption: return 32",
    )),
)

root_file = read(ROOT / "JingYi/App/RootView.swift")
check(
    "RootView is AppModel-driven; DEBUG keeps Mock demo stage only",
    "#if DEBUG" in root_file
    and "SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)" in root_file
    and "DisplaySettingsView(store: displaySettings)" in root_file
    and "-showDisplaySettings" in root_file
    and "-showDemoStage" in root_file
    and "MockTranslationEngine" in root_file
    and "MockLLMClient()" in root_file
    and "AutoSessionCoordinator(" in root_file
    and "isDemo: true" in root_file
    and "#else" in root_file
    and "SetupFlowView(model: model)" in root_file
    and "SettingsHomeView(model: model)" in root_file
    and "AppModel()" in root_file
    and 'Text("静译")' not in root_file,
)

wire_file = read(ROOT / "JingYi/Engines/Xunfei/XunfeiWireModels.swift")
check(
    "wire config centralized and marked V1 placeholder pending V2.0 verification",
    "待验证" in wire_file
    and "struct XunfeiRequestConfig" in wire_file
    and 'static let `default` = XunfeiRequestConfig()' in wire_file
    and "同声传译 V2.0" in wire_file
    and "禁止直接用于真实 adapter" in wire_file
    and "不得照抄进真实连接" in wire_file,
)
check("wire frame statuses 0/1/2 and request encoder", all(token in wire_file for token in ("case first = 0", "case middle = 1", "case last = 2", "struct XunfeiRequestFrame", "enum XunfeiWireRequest", "base64EncodedString()", "app_id", "sample_rate", "streamtrans")))
payload_match = re.search(r"struct XunfeiResponsePayload[\s\S]*?\n\}", wire_file)
check("response payload ignores tts_results (not in CodingKeys)", bool(payload_match) and "tts_results" not in payload_match.group(0) and 'case recognitionResults = "recognition_results"' in payload_match.group(0) and 'case streamtransResults = "streamtrans_results"' in payload_match.group(0))
check("wire decoder extracts fragments + business error without leaking message", all(token in wire_file for token in ("struct XunfeiWireDecoder", "decodeRecognition", "decodeTranslation", "case business(code: Int, message: String, sid: String?)", "serverFinished", "sentenceKey:")))
check("wire models contain no network client", all(token not in wire_file for token in ("URLSession", "WebSocket", "XunfeiTranslationEngine")))

# ---------------------------------------------------------------- 5. tests presence
REQUIRED_TESTS = {
    "JingYiTests/AudioCaptureTests.swift": [
        "testAudioChunkConstants", "testPCM16ChunkLittleEndianEncoding", "testPCM16ChunkerSplitsSingleChunkWithSequenceZero",
        "testPCM16ChunkerAccumulatesAcrossAppendsAndIncrementsSequence", "testPCM16ChunkerKeepsRemainderAndZeroPadsOnFlush",
        "testPCM16ChunkerResetClearsPendingAndSequence", "testPCM16GainProcessorAmplifiesQuietSamplesAndSaturatesWithoutOverflow",
        "testPCM16GainProcessorClampsBoundsAndInvalidValues", "testAudioCaptureServiceClampsInputGain",
        "testAudioConversionPipelineAppliesInputGainBeforeChunking", "testAudioCaptureConfigurationIsCaptureOnly",
        "testAudioCaptureServiceInitialStateIsIdle", "testAudioCaptureErrorDescriptionsAreNonEmptyChinese",
    ],
    "JingYiTests/MockTranslationEngineTests.swift": [
        "testProducesQuestionAndTwoStatementsWithChinese", "testSimulatedReconnectEmitsReconnectingAndListeningAgain",
        "testNewSessionDoesNotReuseFinalCaptionIDs", "testFinishAndDisconnectEmitIdleAndAreIdempotent", "testPushIsNoOpForMock",
    ],
    "JingYiTests/AutoSessionCoordinatorTests.swift": [
        "testStartSubscribesToEventsAndStopDisconnects", "testCaptionUpsertAndFinalImmutability", "testVisibleCaptionsAreLastThree",
        "testStoredCaptionsAreBounded", "testRuntimeNoticeMapping", "testDiagnosticEventsAreNotShown", "testStartFailureSetsFailedNotice",
    ],
    "JingYiTests/XunfeiWireModelsTests.swift": [
        "testRequestConfigDefaultsAreCentralizedAndPendingVerification", "testRequestFrameEncodesHeaderParameterAndPayloadForAllStatuses",
        "testRequestFrameIncludesTTSOnlyWhenConfigured", "testDecodeRecognitionAndTranslationAndIgnoreTTS",
        "testServerFinishedAndFallbackSentenceKeysFeedAssembler", "testFlexibleStringAndNumericFields",
        "testDecoderResetRestartsFallbackOrdinals", "testBusinessCodeThrowsWithoutLeakingServerMessageOrSID",
        "testInvalidFrameBase64AndResultJSONErrors", "testErrorDescriptionsAreNonEmpty",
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
check("M2 required test methods exist", not missing_tests, repr(missing_tests))
check("M2 test method count added", total_test_methods >= 450, f"count={total_test_methods}")

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL M2 OFFLINE STAGE STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
