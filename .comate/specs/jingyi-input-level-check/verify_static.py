"""Static verification for the settings input level check.

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required new/modified files exist.
  2. Swift structure scan (comments / strings / balanced delimiters), import / silent / secret audits.
  3. InputLevelAnalyzer thresholds, classification/suggestion copy, metrics, accumulator and state.
  4. InputLevelCheckTests synthetic sine / silence / full-scale / gain saturation coverage.
  5. AppModel start/stop/auto-stop/cancel logic, permission/concurrency guards and lifecycle cleanup.
  6. InputLevelCheckView meter/text/accessibility and guidance copy; SettingsHomeView section placement.
  7. AppModelTests behavior coverage; total test method count; README documented.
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
    "JingYi/Audio/InputLevelAnalyzer.swift",
    "JingYi/UI/Settings/InputLevelCheckView.swift",
    "JingYi/App/AppModel.swift",
    "JingYi/UI/Settings/SettingsHomeView.swift",
    "JingYiTests/InputLevelCheckTests.swift",
    "JingYiTests/AppModelTests.swift",
    "README.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("required input-level-check files exist", not missing, repr(missing))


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


# ---------------------------------------------------------------- analyzer pure logic
analyzer = read(ROOT / "JingYi/Audio/InputLevelAnalyzer.swift")
check(
    "InputLevelThresholds centralizes all level thresholds",
    all(token in analyzer for token in (
        "enum InputLevelThresholds",
        "static let checkDuration: TimeInterval = 5.0",
        "static let quietRmsDBFS: Double = -50.0",
        "static let tooLoudRmsDBFS: Double = -3.0",
        "static let clippingRatioThreshold: Double = 0.001",
        "static let clipWarningPeakFraction: Double = 0.98",
        "static let meterFloorDBFS: Double = -60.0",
        "static let silenceFloorDBFS: Double = -120.0",
    )),
)
check(
    "InputLevelClassification provides 太小/合适/过响（削波） titles and guidance suggestions",
    all(token in analyzer for token in (
        "enum InputLevelClassification: String, Equatable, Sendable",
        "case tooQuiet",
        "case good",
        "case tooLoud",
        'return "太小"',
        'return "合适"',
        'return "过响（削波）"',
        "1.0×–1.5×",
        "手机麦克风约 2.0×",
        "绿色",
        "不频繁变红",
        "靠近麦克风",
        "调低麦克风灵敏度",
    )),
)
check(
    "InputLevelMetrics and InputLevelAccumulator compute RMS/peak/clipping/level fraction in pure logic",
    all(token in analyzer for token in (
        "import Foundation",
        "struct InputLevelMetrics: Equatable, Sendable",
        "let sampleCount: Int",
        "let rmsDBFS: Double",
        "let peakDBFS: Double",
        "let peakFraction: Double",
        "let clippingRatio: Double",
        "let levelFraction: Double",
        "let isClipping: Bool",
        "let classification: InputLevelClassification",
        "var rmsText: String",
        "var peakText: String",
        "var clippingRatioText: String",
        "struct InputLevelAccumulator: Equatable, Sendable",
        "mutating func append(_ samples: [Int16])",
        "mutating func append(pcm16LEData data: Data)",
        "let bytes = [UInt8](data)",
        "appendSample(Int16(bitPattern: raw))",
        "mutating func reset()",
        "var metrics: InputLevelMetrics",
        "sample == Int16.max || sample == Int16.min",
        "clippedSampleCount += 1",
        "clippingRatio >= InputLevelThresholds.clippingRatioThreshold",
        "peakFraction >= InputLevelThresholds.clipWarningPeakFraction",
        "rmsDBFS >= InputLevelThresholds.tooLoudRmsDBFS",
        "rmsDBFS < InputLevelThresholds.quietRmsDBFS",
        "levelFraction",
        "20 * log10(fraction)",
        "enum InputLevelCheckState: Equatable, Sendable",
        "case idle",
        "case running(InputLevelMetrics)",
        "case finished(InputLevelMetrics)",
        "case failed(String)",
        "var isRunning: Bool",
        "var metrics: InputLevelMetrics?",
    ))
    and "FileManager" not in analyzer
    and "write(to" not in analyzer
    and "URLSession" not in analyzer
    and "Xunfei" not in analyzer
    and "LLMClient" not in analyzer
    and "llmClient" not in analyzer
    and "AVAudio" not in analyzer,
)
analyzer_tests = read(ROOT / "JingYiTests/InputLevelCheckTests.swift")
check(
    "InputLevelCheckTests cover synthetic silence/sine/full-scale/gain saturation/decoding/reset",
    all(token in analyzer_tests for token in (
        "func testSilenceIsTooQuietWithSilentFloor()",
        "func testGoodAmplitudeSineIsClassifiedGood()",
        "func testFullScaleSamplesAreTooLoudWithClipping()",
        "func testTooQuietSineIsClassifiedTooQuiet()",
        "func testGainSaturationAfterGainProcessorIsTooLoud()",
        "accumulator.append(sineSamples(amplitude: 100))",
        "func testAccumulatorDecodesLittleEndianPCM16Chunk()",
        "func testThresholdsAreCentralizedAndConsistent()",
        "func testResetClearsAccumulator()",
        "func testCheckStateExposesMetricsOnlyWhileRunningOrFinished()",
        "sineSamples(",
        "Int16.max",
        "Int16.min",
        "PCM16GainProcessor.apply(input, gain: 2.0)",
        "PCM16Chunker.pcm16LEData(from: samples)",
        "append(pcm16LEData:",
        "XCTAssertEqual(metrics.classification, .good)",
        "XCTAssertEqual(metrics.classification, .tooLoud)",
        "XCTAssertEqual(metrics.classification.title, \"过响（削波）\")",
        "metrics.classification.suggestion.contains(",
        "InputLevelThresholds.silenceFloorDBFS",
    ))
    and "metrics.suggestion" not in analyzer_tests,
)


# ---------------------------------------------------------------- AppModel
model = read(ROOT / "JingYi/App/AppModel.swift")
level_start = model.find("// MARK: - Input level check (settings only)")
level_end = model.find("func requestMicrophonePermission() async", level_start) if level_start >= 0 else -1
level_block = model[level_start:level_end] if level_start >= 0 and level_end > level_start else ""
check(
    "AppModel declares input level check state, injected duration/sleep and public start/stop",
    all(token in model for token in (
        "private(set) var inputLevelCheckState: InputLevelCheckState = .idle",
        "var isInputLevelCheckRunning: Bool",
        "inputLevelCheckDuration: TimeInterval = InputLevelThresholds.checkDuration",
        "inputLevelSleep: @escaping @Sendable (TimeInterval) async -> Void",
        "@ObservationIgnored private var inputLevelAccumulator = InputLevelAccumulator()",
        "@ObservationIgnored private var inputLevelChunkTask: Task<Void, Never>?",
        "@ObservationIgnored private var inputLevelTimeoutTask: Task<Void, Never>?",
        "func startInputLevelCheck()",
        "func stopInputLevelCheck()",
    )),
)
check(
    "AppModel input level check guards runtime conflict/permission and uses existing AudioCaptureService gain chunks",
    bool(level_block)
    and all(token in level_block for token in (
        "guard !inputLevelCheckState.isRunning else { return }",
        "guard mode != .runtime, coordinator == nil else {",
        "正在运行全自动字幕，请先退出字幕再检测输入电平",
        "refreshMicrophoneStatus()",
        "guard microphoneStatus == .granted else {",
        "麦克风权限未授权，请先点击下方「授权麦克风」",
        "audioCapture.stop()",
        "inputLevelAccumulator = InputLevelAccumulator()",
        "inputLevelCheckState = .running(inputLevelAccumulator.metrics)",
        "try audioCapture.start()",
        "let stream = audioCapture.chunks",
        "for await chunk in stream",
        "self?.appendInputLevelChunk(chunk)",
        "inputLevelAccumulator.append(pcm16LEData: chunk.pcm16kLE)",
        "await sleep(duration)",
        "self?.finishInputLevelCheck()",
        "guard inputLevelCheckState.isRunning else { return }",
        "audioCapture.stop()",
        "未采集到音频，请检查麦克风后重试",
        "inputLevelCheckState = metrics.sampleCount > 0 ? .finished(metrics) : .idle",
        "private func cancelInputLevelCheck(resetState: Bool)",
        "if resetState {",
        "inputLevelCheckState = .idle",
    ))
    and "microphonePermission.request()" not in level_block
    and "Xunfei" not in level_block
    and "LLMClient" not in level_block
    and "llmClient" not in level_block
    and "engineFactory" not in level_block
    and "URLSession" not in level_block
    and "FileManager" not in level_block,
)
check(
    "AppModel stops/releases input level check from lifecycle (runtime components, background/inactive)",
    all(token in model for token in (
        "private func stopRuntimeComponents() async {\n        cancelInputLevelCheck(resetState: true)",
        "if inputLevelCheckState.isRunning {\n                    cancelInputLevelCheck(resetState: true)",
    ))
    and model.count("cancelInputLevelCheck(resetState: true)") >= 2,
)

model_tests = read(ROOT / "JingYiTests/AppModelTests.swift")
check(
    "AppModelTests cover permission/start failure/auto-stop/manual stop/no audio/runtime conflict/background/gain",
    all(token in model_tests for token in (
        "inputLevelCheckDuration: TimeInterval = InputLevelThresholds.checkDuration",
        "inputLevelCheckDuration: inputLevelCheckDuration",
        "func testInputLevelCheckRequiresPermissionAndDoesNotStartAudio()",
        "func testInputLevelCheckStartFailureReleasesMicrophone()",
        "func testInputLevelCheckCollectsPostGainChunksAndStopsAfterDuration()",
        "func testStopInputLevelCheckManuallyReleasesMicrophoneAndKeepsResult()",
        "func testInputLevelCheckFailsWhenNoAudioChunksArrive()",
        "func testInputLevelCheckRefusedInRuntimeAndStoppedBeforeEnteringRuntime()",
        "func testBackgroundStopsInputLevelCheckAndReleasesMicrophone()",
        "func testInputGainChangeDuringCheckUpdatesAudioServiceWithoutRestart()",
        "XCTAssertEqual(h.permission.requestCount, 0)",
        "XCTAssertEqual(h.model.inputLevelCheckState, .failed(\"音频引擎启动失败\"))",
        "AudioCaptureError.engineStartFailed",
        "makeLevelSineChunk(amplitude: 16_384",
        "XCTAssertEqual(metrics.classification, .good)",
        "XCTAssertTrue(h.engineFactory.engines.isEmpty)",
        "XCTAssertTrue(h.llmClient.requests.isEmpty)",
        "XCTAssertEqual(h.model.inputLevelCheckState, .idle)",
        "XCTAssertEqual(h.audio.startCount, startsInSettings + 2)",
        "XCTAssertEqual(h.audio.appliedInputGains.last ?? 0, 1.3, accuracy: 0.0001)",
    )),
)


# ---------------------------------------------------------------- UI
view = read(ROOT / "JingYi/UI/Settings/InputLevelCheckView.swift")
check(
    "InputLevelCheckView: start/stop button, running hint, green/red bar, RMS/peak/clipping, status/suggestion, guidance",
    all(token in view for token in (
        "import SwiftUI",
        "struct InputLevelCheckView: View",
        "let model: AppModel",
        "Button(isRunning ? \"停止检测\" : \"开始检测输入电平\")",
        "model.stopInputLevelCheck()",
        "model.startInputLevelCheck()",
        "正在检测…约 5 秒后自动停止",
        "ProgressView()",
        "GeometryReader",
        "Capsule()",
        "metrics.isClipping ? Color.red : Color.green",
        "metrics.levelFraction",
        "Text(\"RMS \\(metrics.rmsText)\")",
        "Text(\"峰值 \\(metrics.peakText)\")",
        "Text(\"削波比例 \\(metrics.clippingRatioText)\")",
        "Text(\"状态：\\(metrics.classification.title)\")",
        "metrics.classification.suggestion",
        "正在检测，请正常说话…",
        "正常说话时音量条应在绿色且不频繁变红即可",
        "线路输入一般 1.0×–1.5×，手机麦克风约 2.0×",
        "检测约 5 秒自动停止；只统计电平，不连接讯飞、不调用 AI，也不保存或播放音频。",
    )),
)
check(
    "InputLevelCheckView adds accessibility labels for button/progress/meter/metrics/status/suggestion/error",
    all(token in view for token in (
        ".accessibilityLabel(isRunning ? \"停止检测输入电平\" : \"开始检测输入电平\")",
        ".accessibilityHint(",
        "正在检测输入电平，约 5 秒后自动停止",
        ".accessibilityElement(children: .ignore)",
        ".accessibilityLabel(\"输入电平音量条\")",
        ".accessibilityValue(",
        ".accessibilityLabel(\"RMS 电平 \\(metrics.rmsText)\")",
        ".accessibilityLabel(\"峰值 \\(metrics.peakText)\")",
        ".accessibilityLabel(\"削波比例 \\(metrics.clippingRatioText)\")",
        ".accessibilityLabel(\"输入电平状态：\\(metrics.classification.title)\")",
        ".accessibilityLabel(\"建议：\\(metrics.classification.suggestion)\")",
        ".accessibilityLabel(\"输入电平检测失败：\\(message)\")",
    ))
    and "lineLimit" not in view
    and "FileManager" not in view
    and "URLSession" not in view
    and "AVAudio" not in view
    and "Xunfei" not in view
    and "LLMClient" not in view
    and "llmClient" not in view,
)
home = read(ROOT / "JingYi/UI/Settings/SettingsHomeView.swift")
mic_index = home.find('Section("麦克风")')
level_index = home.find('Section("输入电平检查")')
start_button_index = home.find('Button("开始全自动字幕")')
check(
    "SettingsHomeView mounts Section(输入电平检查) with InputLevelCheckView directly below 麦克风灵敏度",
    mic_index >= 0
    and level_index > mic_index
    and start_button_index > level_index
    and 'InputLevelCheckView(model: model)' in home
    and "麦克风灵敏度" in home
    and "Section(\"输入电平检查\") {\n                    InputLevelCheckView(model: model)\n                }" in home,
)


# ---------------------------------------------------------------- tests count + README
all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count grew to at least 562", all_test_methods >= 562, f"found {all_test_methods}")

readme = read(ROOT / "README.md")
check(
    "README documents the input level check entry, copy, privacy and verification",
    all(token in readme for token in (
        "输入电平检查",
        "开始检测输入电平",
        "输入电平检查",
        "麦克风灵敏度",
        "太小",
        "合适",
        "过响（削波）",
        "RMS",
        "峰值",
        "削波比例",
        "1.0×–1.5×",
        "2.0×",
        "不保存",
        "不播放",
        "约 5 秒",
        "无障碍",
    )),
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL INPUT LEVEL CHECK STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
