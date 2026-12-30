"""Static verification for the JingYi display font scale feature (jingyi-display-font-scale).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required files exist.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Import / silent / secret audits.
  4. DisplayStyle shared type assertions (range, step, presets, base sizes, label floor, font factory).
  5. DisplaySettingsStore persistence assertions (display.fontScale, legacy default, clamp, set/reset).
  6. DisplaySettingsView assertions (settings page only, Slider range/step, percentage, presets, previews).
  7. SubtitleStageView assertions (no controls, shared style, no hardcoded sizes, wrapping + auto-scroll).
  8. RootView DEBUG settings route + Release placeholder.
  9. Required test methods exist; total test method count.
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
    "JingYi/UI/Display/DisplayStyle.swift",
    "JingYi/UI/Display/DisplaySettingsStore.swift",
    "JingYi/UI/Settings/DisplaySettingsView.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/App/RootView.swift",
    "JingYiTests/DisplaySettingsTests.swift",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("display font scale source/test files exist", not missing, repr(missing))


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

check("Swift files discovered", len(swift_files) >= 50, f"found {len(swift_files)}")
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

# ---------------------------------------------------------------- 4. DisplayStyle assertions
style_file = read(ROOT / "JingYi/UI/Display/DisplayStyle.swift")
check(
    "DisplayStyle: confirmed range / step / default / label floor centralized",
    all(token in style_file for token in (
        "static let minFontScale: Double = 0.80",
        "static let maxFontScale: Double = 1.60",
        "static let fontScaleStep: Double = 0.05",
        "static let defaultFontScale: Double = 1.0",
        "static let fontScaleRange: ClosedRange<Double> = minFontScale...maxFontScale",
        "static let minimumLabelFontSize: Double = 15",
    )),
)
check(
    "DisplayStyle: clamp handles out-of-range and non-finite",
    "guard value.isFinite else { return defaultFontScale }" in style_file
    and "return min(max(value, minFontScale), maxFontScale)" in style_file
    and "static func clampFontScale(_ value: Double) -> Double" in style_file,
)
check(
    "DisplayStyle: presets 紧凑0.85 / 标准1.0 / 大1.25 / 特大1.5",
    all(token in style_file for token in (
        'title: "紧凑", scale: 0.85, scaleText: "0.85"',
        'title: "标准", scale: 1.0, scaleText: "1.0"',
        'title: "大", scale: 1.25, scaleText: "1.25"',
        'title: "特大", scale: 1.5, scaleText: "1.5"',
    )),
)
check(
    "DisplayStyle: four text base sizes 24/22/22/24 (CN 2 smaller) and label/status 15",
    all(token in style_file for token in (
        "case englishCaption",
        "case chineseCaption",
        "case chineseAnswer",
        "case englishAnswer",
        "case label",
        "case status",
        "case .englishCaption: return 24",
        "case .chineseCaption: return 22",
        "case .chineseAnswer: return 22",
        "case .englishAnswer: return 24",
        "case .label, .status: return 15",
    )),
)
check(
    "DisplayStyle: scaled size clamps scale, floors label/status at 15, converts CGFloat for Font",
    "let clamped = clampFontScale(scale)" in style_file
    and "let scaled = baseFontSize(for: role) * clamped" in style_file
    and "return max(minimumLabelFontSize, scaled)" in style_file
    and "static func scaledFontSize(for role: DisplayTextRole, scale: Double) -> Double" in style_file
    and "let size = CGFloat(scaledFontSize(for: role, scale: scale))" in style_file
    and "static func font(for role: DisplayTextRole, scale: Double) -> Font" in style_file
    and "static func percentageText(for scale: Double) -> String" in style_file,
)
check(
    "DisplayStyle: shared palette extracted from stage",
    all(token in style_file for token in ("0xF6 / 255.0", "0x15 / 255.0", "static let paper", "static let ink", "static let olderCaptionOpacity: Double = 0.6")),
)

# ---------------------------------------------------------------- 5. DisplaySettingsStore assertions
store_file = read(ROOT / "JingYi/UI/Display/DisplaySettingsStore.swift")
check(
    "DisplaySettingsStore: @MainActor @Observable with key display.fontScale",
    "@MainActor" in store_file
    and "@Observable" in store_file
    and "final class DisplaySettingsStore" in store_file
    and 'static let fontScaleKey = "display.fontScale"' in store_file
    and "init(defaults: UserDefaults = .standard)" in store_file,
)
check(
    "DisplaySettingsStore: read defaults to 1.0 on missing/non-number and clamps values",
    "defaults.object(forKey: fontScaleKey) as? NSNumber" in store_file
    and "return DisplayStyle.defaultFontScale" in store_file
    and "guard value.isFinite else { return DisplayStyle.defaultFontScale }" in store_file
    and "return DisplayStyle.clampFontScale(value)" in store_file,
)
check(
    "DisplaySettingsStore: set clamps then persists; resetToDefault available",
    "static func readFontScale(from defaults: UserDefaults) -> Double" in store_file
    and "let clamped = DisplayStyle.clampFontScale(value)" in store_file
    and "defaults.set(clamped, forKey: Self.fontScaleKey)" in store_file
    and "func resetToDefault()" in store_file
    and "setFontScale(DisplayStyle.defaultFontScale)" in store_file,
)

# ---------------------------------------------------------------- 6. DisplaySettingsView assertions
settings_view = read(ROOT / "JingYi/UI/Settings/DisplaySettingsView.swift")
check(
    "DisplaySettingsView: settings page with 显示设置 title + paper background",
    'navigationTitle("显示设置")' in settings_view
    and "NavigationStack" in settings_view
    and "Form {" in settings_view
    and "DisplayStyle.paper" in settings_view,
)
check(
    "DisplaySettingsView: slider 0.80-1.60 step 0.05 + percentage + reset standard",
    "Slider(value: scaleBinding, in: DisplayStyle.fontScaleRange, step: DisplayStyle.fontScaleStep)" in settings_view
    and "DisplayStyle.percentageText(for: store.fontScale)" in settings_view
    and 'Button("恢复标准字号")' in settings_view
    and "store.resetToDefault()" in settings_view
    and 'accessibilityLabel("字幕文字大小")' in settings_view,
)
check(
    "DisplaySettingsView: quick presets + four live previews with wrapping and no lineLimit",
    "ForEach(DisplayStyle.fontPresets)" in settings_view
    and 'Button("\\(preset.title) \\(preset.scaleText)")' in settings_view
    and "store.setFontScale(preset.scale)" in settings_view
    and all(token in settings_view for token in (
        "role: .englishCaption",
        "role: .chineseCaption",
        "role: .chineseAnswer",
        "role: .englishAnswer",
        "DisplayStyle.font(for: role, scale: store.fontScale)",
        "fixedSize(horizontal: false, vertical: true)",
    ))
    and "lineLimit" not in settings_view,
)

# ---------------------------------------------------------------- 7. SubtitleStageView assertions
view_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
caption_file = read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift")
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
forbidden_ui = ["Button", "TextField", "SecureField", "NavigationStack", "TabView", "Slider(", "Stepper(", "Toggle(", "Link(", "Menu", "toolbar"]
column_text = caption_file + "\n" + answer_file
found_ui = [token for token in forbidden_ui if token in column_text]
check("runtime columns have no interactive / font-size controls", not found_ui, repr(found_ui))
stage_forbidden_ui = [token for token in forbidden_ui if token != "Button"]
found_stage_ui = [token for token in stage_forbidden_ui if token in view_file]
check(
    "runtime stage only exposes visible exit subtitle button and no font-size controls",
    not found_stage_ui and 'Button("退出字幕")' in view_file and "Slider(" not in view_file,
    repr(found_stage_ui),
)
check(
    "runtime stage reads shared fontScale and passes it to caption/answer columns",
    "let coordinator: AutoSessionCoordinator" in view_file
    and "let displaySettings: DisplaySettingsStore" in view_file
    and "let scale = displaySettings.fontScale" in view_file
    and "LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)" in view_file
    and "AIAnswerColumn(" in view_file
    and "readProgress: coordinator.answerReadProgress" in view_file
    and all(token in view_file for token in (
        "DisplayStyle.paper",
        "DisplayStyle.ink",
        "DisplayStyle.font(for: .label, scale: scale)",
        "DisplayStyle.font(for: .status, scale: scale)",
    ))
    and all(token in caption_file for token in (
        "let scale: Double",
        "DisplayStyle.font(for: .englishCaption, scale: scale)",
        "DisplayStyle.font(for: .chineseCaption, scale: scale)",
        "DisplayStyle.olderCaptionOpacity",
    ))
    and all(token in answer_file for token in (
        "let scale: Double",
        "DisplayStyle.font(for: .chineseAnswer, scale: scale)",
        "DisplayStyle.font(for: .englishAnswer, scale: scale)",
        "DisplayStyle.font(for: .label, scale: scale)",
        "DisplayStyle.font(for: .status, scale: scale)",
        "AnswerPresentation.sourceLabel",
        "AnswerPresentation.errorText",
        "AnswerPresentation.usableBody",
        "AnswerSegmenter.sentences",
    )),
)
check(
    "runtime stage/columns have no hardcoded 30/32/26/25 sizes and keep wrap / no truncation / caption auto-scroll / answer progress scroll",
    all(token not in text for text in (view_file, caption_file, answer_file) for token in ("size: 30", "size: 32", "size: 26", "size: 25"))
    and "lineLimit" not in view_file
    and "lineLimit" not in caption_file
    and "lineLimit" not in answer_file
    and ".scrollDisabled(true)" in caption_file
    and ".scrollDisabled" not in answer_file
    and ".onChange(of: scale)" in caption_file
    and ".onChange(of: readProgress?.echo.progress)" in answer_file
    and "ScrollView(.vertical, showsIndicators: true)" in answer_file
    and "ScrollViewReader" in answer_file
    and "AnswerAutoScrollPlan.action(" in answer_file
    and "proxy.scrollTo(\"answer-en-\\(index)\", anchor: .center)" in answer_file
    and "DragGesture(minimumDistance: 8)" in answer_file
    and "scrollToBottom" not in answer_file
    and caption_file.count("fixedSize(horizontal: false, vertical: true)") >= 3
    and answer_file.count("fixedSize(horizontal: false, vertical: true)") >= 4
    and 'proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)' in caption_file,
)

# ---------------------------------------------------------------- 8. RootView assertions
root_file = read(ROOT / "JingYi/App/RootView.swift")
check(
    "RootView: AppModel-driven root + DEBUG -showDisplaySettings/-showDemoStage routes + no Release mock",
    all(token in root_file for token in (
        "@State private var model: AppModel",
        "AppModel()",
        "SetupFlowView(model: model)",
        "SettingsHomeView(model: model)",
        "SubtitleStageView(",
        "AppScenePhase(phase)",
        "@State private var displaySettings: DisplaySettingsStore",
        "DisplaySettingsStore()",
        'ProcessInfo.processInfo.arguments.contains("-showDisplaySettings")',
        'ProcessInfo.processInfo.arguments.contains("-showDemoStage")',
        "DisplaySettingsView(store: displaySettings)",
        "SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)",
        "AutoSessionCoordinator(",
        "MockLLMClient()",
        "#if DEBUG",
        "#else",
    ))
    and 'Text("静译")' not in root_file,
)
check(
    "settings page entry stays inside DEBUG branch; stage unchanged in DEBUG",
    root_file.index("-showDisplaySettings") < root_file.index("#else"),
)

# ---------------------------------------------------------------- 9. tests presence / counts
DISPLAY_TESTS = [
    "testFontScaleConstantsMatchConfirmedSpec",
    "testClampFontScaleKeepsInRangeValue",
    "testClampFontScaleClampsBelowMinAndAboveMax",
    "testClampFontScaleFallsBackToDefaultForNonFinite",
    "testFontPresetsMatchConfirmedQuickOptions",
    "testPercentageTextRoundsClampedScale",
    "testBaseFontSizesForFourTextTypes",
    "testScaledFontSizesForFourTextTypes",
    "testLabelAndStatusFontSizesNeverBelow15",
    "testScaledFontSizeClampsOutOfRangeScaleFirst",
    "testPersistenceRoundTrip",
    "testLegacyMissingFieldDefaultsToOne",
    "testReadingOutOfRangePersistedValueIsClamped",
    "testSettingClampsAndPersistsClampedValue",
]
tests_file = read(ROOT / "JingYiTests/DisplaySettingsTests.swift")
missing_tests = [name for name in DISPLAY_TESTS if not re.search(rf"\bfunc\s+{re.escape(name)}\s*\(", tests_file)]
check("display font scale required test methods exist", not missing_tests, repr(missing_tests))
check(
    "display tests cover clamp / round-trip / legacy default / base × scale / label floor",
    all(token in tests_file for token in (
        "DisplayStyle.clampFontScale",
        "DisplaySettingsStore(defaults: defaults)",
        '"schemaVersion"',
        "DisplayStyle.scaledFontSize(for: role, scale: scale)",
        "DisplayStyle.baseFontSize(for: .englishCaption)",
        "accuracy: 0.0001",
    )),
)
check(
    "display test helper cleanUp takes unlabeled suiteName matching call sites (Codemagic 8b0813f compile fix)",
    "private func cleanUp(_ defaults: UserDefaults, _ suiteName: String)" in tests_file
    and "cleanUp(defaults, suiteName)" in tests_file
    and "cleanUp(defaults, suiteName: suiteName)" not in tests_file,
)

total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes 14 new display tests", total_test_methods >= 450, f"count={total_test_methods}")

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL DISPLAY FONT SCALE STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
