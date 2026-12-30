"""Static verification for the JingYi iPhone support feature (jingyi-iphone-support).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required files exist.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Project settings: TARGETED_DEVICE_FAMILY = 1,2 on all four configs; orientations; full screen; bundle id.
  4. StageLayout pure logic (iPad side-by-side/stacked, iPhone always stacked, 45/55).
  5. SubtitleStageView iPhone compact layout + safe area + preserved behaviors.
  6. Columns compact paddings + preserved visibility/scroll/typography behavior.
  7. Exit confirmation overlay ViewThatFits + 44pt buttons; preview uses StageLayout; touch targets.
  8. Codemagic iPhone simulator test + unsigned IPA Info.plist / arm64 verification.
  9. Required test methods exist; total test method count.
 10. README documents iPhone + iPad (iOS 17+).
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
    "JingYi/UI/Display/StageLayout.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/UI/Runtime/LiveCaptionColumn.swift",
    "JingYi/UI/Runtime/AIAnswerColumn.swift",
    "JingYi/UI/Runtime/RuntimeExitGestureView.swift",
    "JingYi/UI/Setup/StagePreviewView.swift",
    "JingYi/UI/Setup/SetupFlowView.swift",
    "JingYi/UI/Settings/DisplaySettingsView.swift",
    "JingYiTests/StageLayoutTests.swift",
    "JingYiTests/JingYiSkeletonTests.swift",
    "JingYi.xcodeproj/project.pbxproj",
    "codemagic.yaml",
    "README.md",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("required iPhone support files exist", not missing, repr(missing))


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
scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "\n      ".join(scan_errors))

# ---------------------------------------------------------------- 3. project settings
pbx = read(ROOT / "JingYi.xcodeproj/project.pbxproj")
device_family_values = re.findall(r"TARGETED_DEVICE_FAMILY = ([^;]+);", pbx)
check(
    "TARGETED_DEVICE_FAMILY is 1,2 on all four target configs",
    len(device_family_values) == 4 and all(v.strip().strip('"') == "1,2" for v in device_family_values),
    repr(device_family_values),
)
orientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
check(
    "base (iPhone) orientations are portrait/landscapeLeft/landscapeRight without upside-down",
    pbx.count(f'INFOPLIST_KEY_UISupportedInterfaceOrientations = "{orientations}";') == 2
    and "UIInterfaceOrientationPortraitUpsideDown" not in pbx,
)
check(
    "iPad orientations unchanged",
    pbx.count(f'INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "{orientations}";') == 2,
)
check(
    "UIRequiresFullScreen = YES, deployment target 17.0, bundle id unchanged, no signing team",
    "INFOPLIST_KEY_UIRequiresFullScreen = YES;" in pbx
    and pbx.count("IPHONEOS_DEPLOYMENT_TARGET = 17.0;") >= 4
    and pbx.count("PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad;") == 2
    and "DEVELOPMENT_TEAM" not in pbx,
)

# ---------------------------------------------------------------- 4. StageLayout
layout_file = read(ROOT / "JingYi/UI/Display/StageLayout.swift")
check(
    "StageLayout pure logic: 45/55 fractions, iPhone always stacked, iPad landscape side-by-side",
    all(token in layout_file for token in (
        "import Foundation",
        "enum StageAxis: Equatable, Sendable",
        "case sideBySide",
        "case stacked",
        "static let captionFraction: Double = 0.45",
        "static let answerFraction: Double = 0.55",
        "static func axis(width: Double, height: Double, isPhone: Bool) -> StageAxis",
        "if isPhone { return .stacked }",
        "return width >= height ? .sideBySide : .stacked",
        "static func captionExtent(total: Double) -> Double",
        "max(0, total) * captionFraction",
    )),
)

# ---------------------------------------------------------------- 5. SubtitleStageView
stage_file = read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
check(
    "SubtitleStageView: iPhone compact layout, safe area insets, StageLayout 45/55, preserved behaviors",
    all(token in stage_file for token in (
        "import SwiftUI",
        "import UIKit",
        "UIDevice.current.userInterfaceIdiom == .phone",
        "let insets: EdgeInsets = compact ? geometry.safeAreaInsets : EdgeInsets()",
        "let contentWidth = max(0, geometry.size.width - insets.leading - insets.trailing)",
        "let contentHeight = max(0, geometry.size.height - insets.top - insets.bottom)",
        "StageLayout.axis(",
        "isPhone: compact",
        "StageLayout.captionExtent(total: Double(contentWidth))",
        "StageLayout.captionExtent(total: Double(contentHeight))",
        "LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)",
        "AIAnswerColumn(",
        "readProgress: coordinator.answerReadProgress",
        ".padding(insets)",
        "RuntimeExitGestureView",
        "RuntimeExitConfirmationOverlay(",
        "onTerminateRequested()",
        "frame(minWidth: 44, minHeight: 44)",
        ".statusBarHidden(true)",
        ".persistentSystemOverlays(.hidden)",
        "await coordinator.start()",
        'Text("演示模式")',
    ))
    and all(token not in stage_file for token in (
        "size: 30", "size: 32", "size: 26", "size: 25",
        "geometry.size.width * 0.45", "geometry.size.height * 0.45",
    )),
)
forbidden_runtime_ui = ["TextField", "SecureField", "NavigationStack", "TabView", "Slider(", "Stepper(", "Toggle(", "Link(", "Menu", "toolbar"]
check(
    "runtime stage keeps only the visible exit button (no other controls)",
    not any(token in stage_file for token in forbidden_runtime_ui)
    and stage_file.count('Button("退出字幕")') == 1,
)

# ---------------------------------------------------------------- 6. columns
caption_file = read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift")
answer_file = read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
check(
    "LiveCaptionColumn compact paddings (20/52/16) with iPad defaults (44/64/56), auto-scroll preserved",
    all(token in caption_file for token in (
        "var compact: Bool = false",
        "private var horizontalPadding: CGFloat { compact ? 20 : 44 }",
        "private var topPadding: CGFloat { compact ? 52 : 64 }",
        "private var bottomPadding: CGFloat { compact ? 16 : 56 }",
        ".padding(.horizontal, horizontalPadding)",
        ".padding(.top, topPadding)",
        ".padding(.bottom, bottomPadding)",
        ".scrollDisabled(true)",
        'proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)',
        "DisplayStyle.font(for: .englishCaption, scale: scale)",
        "DisplayStyle.font(for: .chineseCaption, scale: scale)",
    ))
    and "lineLimit" not in caption_file,
)
check(
    "AIAnswerColumn compact paddings (18/52/24) with iPad defaults (36/64/56), completed-only/progress scroll preserved",
    all(token in answer_file for token in (
        "var compact: Bool = false",
        "var readProgress: AnswerReadProgress? = nil",
        "private var horizontalPadding: CGFloat { compact ? 18 : 36 }",
        "private var topPadding: CGFloat { compact ? 52 : 64 }",
        "private var bottomPadding: CGFloat { compact ? 24 : 56 }",
        ".padding(.horizontal, horizontalPadding)",
        ".padding(.top, topPadding)",
        ".padding(.bottom, bottomPadding)",
        "answers.last(where: AnswerPresentation.isVisible)",
        "ScrollView(.vertical, showsIndicators: true)",
        "DisplayStyle.font(for: .chineseAnswer, scale: scale)",
        "DisplayStyle.font(for: .englishAnswer, scale: scale)",
        "AnswerPresentation.usableBody(answer.chinese)",
        "AnswerPresentation.usableBody(answer.english)",
        "AnswerSegmenter.sentences(text)",
        "AnswerAutoScrollPlan.action(",
        "ScrollViewReader",
        "DragGesture(minimumDistance: 8)",
    ))
    and ".scrollDisabled" not in answer_file
    and "lineLimit" not in answer_file
    and "firstPerson" not in answer_file,
)

# ---------------------------------------------------------------- 7. overlay / preview / touch targets
gesture_file = read(ROOT / "JingYi/UI/Runtime/RuntimeExitGestureView.swift")
check(
    "exit confirmation overlay uses ViewThatFits and 44pt touch targets",
    all(token in gesture_file for token in (
        "ViewThatFits(in: .horizontal)",
        "HStack(spacing: 20)",
        "VStack(spacing: 12)",
        'Button("继续字幕")',
        'Button("退出并进入设置")',
        'Button("退出程序")',
        "onContinue()",
        "onExit()",
        "onTerminate()",
    ))
    and gesture_file.count("frame(minWidth: 44, minHeight: 44)") >= 3,
)
preview_file = read(ROOT / "JingYi/UI/Setup/StagePreviewView.swift")
check(
    "StagePreviewView mirrors StageLayout and compact mode; no 0.6/0.55 leftover",
    all(token in preview_file for token in (
        "import UIKit",
        "UIDevice.current.userInterfaceIdiom == .phone",
        "StageLayout.axis(",
        "StageLayout.captionExtent(total: Double(geometry.size.width))",
        "StageLayout.captionExtent(total: Double(geometry.size.height))",
        "LiveCaptionColumn(captions: sampleCaptions, scale: scale, compact: compact)",
        "AIAnswerColumn(answers: sampleAnswers, scale: scale, compact: compact)",
    ))
    and "geometry.size.width * 0.6" not in preview_file
    and "geometry.size.height * 0.55" not in preview_file,
)
setup_file = read(ROOT / "JingYi/UI/Setup/SetupFlowView.swift")
display_file = read(ROOT / "JingYi/UI/Settings/DisplaySettingsView.swift")
check(
    "non-form buttons have 44pt minimum touch targets",
    setup_file.count("frame(minWidth: 44, minHeight: 44)") >= 4
    and "frame(minWidth: 44, minHeight: 44)" in display_file,
)

# ---------------------------------------------------------------- 8. Codemagic
codemagic = read(ROOT / "codemagic.yaml")
check(
    "Codemagic ios-simulator-test adds iPhone simulator test step and artifact",
    all(token in codemagic for token in (
        "Run unit tests on iPhone Simulator",
        'select(.name | test("^iPhone"))',
        "DerivedData-iPhone",
        "TestResults-iPhone.xcresult",
        "ci-logs/iphone-test.log",
    )),
)
check(
    "Codemagic ios-unsigned-ipa verifies UIDeviceFamily 1 and 2, orientations and arm64",
    all(token in codemagic for token in (
        "Verify Info.plist device families and architectures",
        "Print :UIDeviceFamily",
        "Print :UIDeviceFamily:0",
        "Print :UIDeviceFamily:1",
        "UIInterfaceOrientationPortraitUpsideDown",
        "lipo -info",
        "arm64",
        "ci-logs/ios-unsigned-ipa-verify.log",
    )),
)

# ---------------------------------------------------------------- 9. tests
skeleton_tests = read(ROOT / "JingYiTests/JingYiSkeletonTests.swift")
layout_tests = read(ROOT / "JingYiTests/StageLayoutTests.swift")
required_tests = {
    "JingYiTests/StageLayoutTests.swift": [
        "testIPadLandscapeUsesSideBySide",
        "testIPadPortraitUsesStacked",
        "testIPhoneLandscapeStillUsesStacked",
        "testIPhonePortraitUsesStacked",
        "testCaptionAndAnswerFractionsSumToOne",
    ],
    "JingYiTests/JingYiSkeletonTests.swift": [
        "testSupportedDeviceFamiliesIncludeIPhoneAndIPad",
        "testSupportedInterfaceOrientationsExcludeUpsideDown",
    ],
}
missing_tests: list[str] = []
for rel, names in required_tests.items():
    text = read(ROOT / rel)
    for name in names:
        if not re.search(rf"\bfunc\s+{re.escape(name)}\s*\(", text):
            missing_tests.append(f"{rel}:{name}")
check("required iPhone support test methods exist", not missing_tests, repr(missing_tests))
check(
    "StageLayoutTests cover iPad/iPhone axes and 45/55 fractions; skeleton tests check UIDeviceFamily and orientations",
    all(token in layout_tests for token in (
        "StageLayout.axis(",
        "StageLayout.captionFraction",
        "StageLayout.answerFraction",
        "accuracy: 0.0001",
    ))
    and all(token in skeleton_tests for token in (
        '"UIDeviceFamily"',
        '"UISupportedInterfaceOrientations"',
        '"UISupportedInterfaceOrientations~ipad"',
        '"UIInterfaceOrientationPortraitUpsideDown"',
        "private func rawInfoPlist() throws -> [String: Any]",
        'appendingPathComponent("Info.plist")',
        "PropertyListSerialization.propertyList(",
        "let plist = try rawInfoPlist()",
    ))
    and "Bundle.main.object(forInfoDictionaryKey: key)" not in skeleton_tests,
)
check(
    "skeleton tests read raw Info.plist (device-filtered Bundle lookup cannot see ~ipad on iPhone)",
    "Bundle.main.object(forInfoDictionaryKey: key)" not in skeleton_tests
    and skeleton_tests.count("let plist = try rawInfoPlist()") == 2,
)
total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes new iPhone support tests", total_test_methods >= 533, f"count={total_test_methods}")

# ---------------------------------------------------------------- 10. README
readme = read(ROOT / "README.md")
check(
    "README documents iPhone + iPad support, iOS 17+, device family 1,2 and compact layout",
    all(token in readme for token in (
        "iPhone",
        "iPad",
        "iOS 17",
        'TARGETED_DEVICE_FAMILY = "1,2"',
        "紧凑",
        "上下分栏",
        "UIDeviceFamily",
        "同一份",
    )),
)

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL IPHONE SUPPORT STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
