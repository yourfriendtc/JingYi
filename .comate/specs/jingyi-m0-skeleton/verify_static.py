"""Static verification for the JingYi M0 skeleton.

This script only proves the skeleton files are present and internally consistent.
It DOES NOT replace Xcode build/test on macOS. Exit code 0 means all static checks passed.
"""
from __future__ import annotations

import json
import plistlib
import re
import struct
import sys
import xml.etree.ElementTree as ET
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


pbx_path = ROOT / "JingYi.xcodeproj" / "project.pbxproj"
workspace_path = ROOT / "JingYi.xcodeproj" / "project.xcworkspace" / "contents.xcworkspacedata"
scheme_path = ROOT / "JingYi.xcodeproj" / "xcshareddata" / "xcschemes" / "JingYi.xcscheme"
app_entry = ROOT / "JingYi" / "App" / "JingYiApp.swift"
root_view = ROOT / "JingYi" / "App" / "RootView.swift"
tests_file = ROOT / "JingYiTests" / "JingYiSkeletonTests.swift"
assets_root = ROOT / "JingYi" / "Resources" / "Assets.xcassets"
privacy_path = ROOT / "JingYi" / "Resources" / "PrivacyInfo.xcprivacy"
readme_path = ROOT / "README.md"
gitignore_path = ROOT / ".gitignore"

# ---------------------------------------------------------------- 1. required files
required = [pbx_path, workspace_path, scheme_path, app_entry, root_view, tests_file, privacy_path, readme_path, gitignore_path]
missing = [str(p.relative_to(ROOT)) for p in required if not p.is_file()]
check("required files exist", not missing, f"missing: {missing}")

# ---------------------------------------------------------------- 2. PrivacyInfo.xcprivacy
try:
    with privacy_path.open("rb") as fh:
        privacy = plistlib.load(fh)
    check("PrivacyInfo parses as plist", isinstance(privacy, dict))
    check("PrivacyInfo NSPrivacyTracking is false", privacy.get("NSPrivacyTracking") is False)
    check("PrivacyInfo NSPrivacyTrackingDomains is empty", privacy.get("NSPrivacyTrackingDomains") == [])
    check("PrivacyInfo NSPrivacyCollectedDataTypes is empty", privacy.get("NSPrivacyCollectedDataTypes") == [])
    api_types = privacy.get("NSPrivacyAccessedAPITypes", [])
    ud = [a for a in api_types if a.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryUserDefaults"]
    check(
        "PrivacyInfo declares UserDefaults CA92.1",
        len(ud) == 1 and ud[0].get("NSPrivacyAccessedAPITypeReasons") == ["CA92.1"],
        f"got {api_types!r}",
    )
except Exception as exc:  # noqa: BLE001
    check("PrivacyInfo parses as plist", False, repr(exc))

# ---------------------------------------------------------------- 3. Assets
try:
    root_contents = json.loads(read(assets_root / "Contents.json"))
    accent = json.loads(read(assets_root / "AccentColor.colorset" / "Contents.json"))
    icon = json.loads(read(assets_root / "AppIcon.appiconset" / "Contents.json"))
    check("Assets Contents.json parse", isinstance(root_contents, dict) and isinstance(accent, dict) and isinstance(icon, dict))
    icon_refs = icon.get("images", [])
    check("AppIcon has single 1024x1024 iOS universal entry", len(icon_refs) == 1 and icon_refs[0].get("idiom") == "universal" and icon_refs[0].get("platform") == "ios" and icon_refs[0].get("size") == "1024x1024", repr(icon_refs))
    icon_file = assets_root / "AppIcon.appiconset" / icon_refs[0]["filename"] if icon_refs else None
    check("AppIcon PNG exists", icon_file is not None and icon_file.is_file())
    if icon_file and icon_file.is_file():
        data = icon_file.read_bytes()
        check("AppIcon PNG signature", data[:8] == b"\x89PNG\r\n\x1a\n")
        width, height, bit_depth, color_type = struct.unpack(">IIBB", data[16:26])
        check("AppIcon is 1024x1024 RGB 8-bit", (width, height, bit_depth, color_type) == (1024, 1024, 8, 2), f"got {(width, height, bit_depth, color_type)}")
except Exception as exc:  # noqa: BLE001
    check("Assets Contents.json parse", False, repr(exc))

# ---------------------------------------------------------------- 4. XML (scheme / workspace)
try:
    ET.parse(workspace_path)
    check("workspace XML parses", True)
except Exception as exc:  # noqa: BLE001
    check("workspace XML parses", False, repr(exc))

scheme_ids: set[str] = set()
try:
    scheme_tree = ET.parse(scheme_path)
    scheme_root = scheme_tree.getroot()
    for ref in scheme_root.iter("BuildableReference"):
        if ref.get("BlueprintIdentifier"):
            scheme_ids.add(ref.get("BlueprintIdentifier", ""))
    testable_ids = {ref.get("BlueprintIdentifier") for ref in scheme_root.findall("./TestAction/Testables/TestableReference/BuildableReference")}
    check("scheme has app and test target references", len(scheme_ids) == 2, repr(scheme_ids))
except Exception as exc:  # noqa: BLE001
    check("scheme XML parses", False, repr(exc))
    testable_ids = set()

# ---------------------------------------------------------------- 5. pbxproj structure
pbx = read(pbx_path)
check("pbxproj declares UTF-8", pbx.startswith("// !$*UTF8*$!"))
check("pbxproj objectVersion is 77", re.search(r"objectVersion = 77;", pbx) is not None)
check("pbxproj preferredProjectObjectVersion is 77", re.search(r"preferredProjectObjectVersion = 77;", pbx) is not None)

no_comments = re.sub(r"/\*.*?\*/", "", pbx, flags=re.DOTALL)
no_comments = re.sub(r"(?m)^\s*//.*$", "", no_comments)
no_strings = re.sub(r'"(?:\\.|[^"\\])*"', '""', no_comments)

stack: list[tuple[str, int]] = []
pairs = {"}": "{", ")": "("}
balanced = True
for idx, ch in enumerate(no_strings):
    if ch in "{(":
        stack.append((ch, idx))
    elif ch in "})":
        if not stack or stack[-1][0] != pairs[ch]:
            balanced = False
            break
        stack.pop()
balanced = balanced and not stack
check("pbxproj braces/parens balanced", balanced, f"unclosed={stack[-3:]!r}" if stack else "")

all_uuids = set(re.findall(r"\b([0-9A-F]{24})\b", pbx))
defined_list = re.findall(r"(?m)^\t\t([0-9A-F]{24})\b", pbx)
defined = set(defined_list)
check("pbxproj has no duplicate object definitions", len(defined_list) == len(defined), f"{len(defined_list)} defs vs {len(defined)} unique")
undefined = sorted(all_uuids - defined)
check("pbxproj all referenced UUIDs are defined", not undefined, f"undefined: {undefined}")
check("pbxproj rootObject is defined", re.search(r"rootObject = A10000000000000000000001", pbx) is not None)

app_uuid = "A10000000000000000000008"
test_uuid = "A10000000000000000000009"
check("scheme BlueprintIdentifiers exist in pbxproj", scheme_ids <= defined, f"missing: {sorted(scheme_ids - defined)}")
check("scheme references app and test targets", scheme_ids == {app_uuid, test_uuid}, repr(scheme_ids))
check("scheme TestAction includes JingYiTests", test_uuid in testable_ids, repr(testable_ids))

check("pbxproj has PBXFileSystemSynchronizedRootGroup section", "PBXFileSystemSynchronizedRootGroup" in pbx)
check("pbxproj app target uses synchronized group", re.search(r"fileSystemSynchronizedGroups = \(\s*A10000000000000000000006", pbx) is not None)
check("pbxproj test target uses synchronized group", re.search(r"fileSystemSynchronizedGroups = \(\s*A10000000000000000000007", pbx) is not None)
check("pbxproj declares both product types", "com.apple.product-type.application" in pbx and "com.apple.product-type.bundle.unit-test" in pbx)

# settings
device_family_values = re.findall(r"TARGETED_DEVICE_FAMILY = ([^;]+);", pbx)
check("TARGETED_DEVICE_FAMILY is 1,2 on all four target configs", len(device_family_values) == 4 and all(v.strip().strip('"') == "1,2" for v in device_family_values), repr(device_family_values))
deploy_values = re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([^;]+);", pbx)
check("IPHONEOS_DEPLOYMENT_TARGET is 17.0 everywhere", len(deploy_values) >= 4 and all(v.strip() == "17.0" for v in deploy_values), repr(deploy_values))
swift_values = re.findall(r"SWIFT_VERSION = ([^;]+);", pbx)
check("SWIFT_VERSION is 5.0 everywhere", len(swift_values) >= 6 and all(v.strip() == "5.0" for v in swift_values), repr(swift_values))
check("SUPPORTS_MACCATALYST = NO for app configs", len(re.findall(r"SUPPORTS_MACCATALYST = NO;", pbx)) == 2)
check("microphone usage description present", "INFOPLIST_KEY_NSMicrophoneUsageDescription = \"静译需要使用麦克风，将英文讲话实时转为屏幕字幕。不会保存录音，也不会播放声音。\";" in pbx)
check("UIRequiresFullScreen = YES present", "INFOPLIST_KEY_UIRequiresFullScreen = YES;" in pbx)
check("iPad portrait + landscape orientations set", pbx.count("INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\";") == 2)
check("iPhone/base portrait + landscape orientations set without upside-down", pbx.count("INFOPLIST_KEY_UISupportedInterfaceOrientations = \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\";") == 2 and "UIInterfaceOrientationPortraitUpsideDown" not in pbx)
check("app bundle id is com.jingyi.ipad", pbx.count("PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad;") == 2)
check("test bundle id is com.jingyi.ipad.tests", pbx.count("PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad.tests;") == 2)
check("TEST_HOST configured with host app", pbx.count("TEST_HOST = \"$(BUILT_PRODUCTS_DIR)/JingYi.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/JingYi\";") == 2)
check("BUNDLE_LOADER configured", pbx.count("BUNDLE_LOADER = \"$(TEST_HOST)\";") == 2)
check("no UIBackgroundModes (no background audio)", "UIBackgroundModes" not in pbx)
check("no NSSpeechRecognitionUsageDescription", "NSSpeechRecognitionUsageDescription" not in pbx)
check("no Swift Package references", all(token not in pbx for token in ("XCRemoteSwiftPackageReference", "XCSwiftPackageProductDependency", "packageReferences")))
check("no PBXBuildFile section (synchronized groups)", "PBXBuildFile" not in pbx)
check("no DEVELOPMENT_TEAM hard-coded", "DEVELOPMENT_TEAM" not in pbx)

# ---------------------------------------------------------------- 6. source audit
def swift_sources() -> list[Path]:
    found: list[Path] = []
    for base in (ROOT / "JingYi", ROOT / "JingYiTests"):
        found.extend(sorted(base.rglob("*.swift")))
    return found


swift_files = swift_sources()
check("expected Swift source files exist", {p.name for p in swift_files} >= {"JingYiApp.swift", "RootView.swift", "JingYiSkeletonTests.swift"}, repr([p.name for p in swift_files]))
sources_text = "\n".join(read(p) for p in swift_files)
forbidden_symbols = [
    "AVSpeechSynthesizer",
    "AVAudioPlayer",
    "AVAudioPlayerNode",
    "AVAudioOutputNode",
    "outputNode",
    "mainMixerNode",
    "AudioServicesPlaySystemSound",
    "AVAudioFile",
    "AVAudioRecorder",
    "AVSpeechUtterance",
]
found_symbols = [s for s in forbidden_symbols if s in sources_text]
check("no audio playback/TTS/output symbols in sources", not found_symbols, repr(found_symbols))
imports = re.findall(r"(?m)^\s*import\s+([A-Za-z_][A-Za-z0-9_]*)", sources_text)
allowed_imports = {"SwiftUI", "XCTest", "Foundation", "CryptoKit", "AVFoundation", "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"}
check("only allowed Apple imports in M0 sources", set(imports) <= allowed_imports, f"imports={sorted(set(imports))}")
check("no @main business model yet (placeholder only)", sources_text.count("@main") == 1)
secret_patterns = [r"sk-[A-Za-z0-9]{8,}", r"api_secret\s*[:=]\s*['\"][^'\"]+['\"]", r"\bAPISecret\s*=\s*\"[^\"]+\"", r"\bapiKey\s*[:=]\s*\"[^\"]+\""]
secret_hits = [pat for pat in secret_patterns if re.search(pat, sources_text)]
check("no secret-like literals in sources", not secret_hits, repr(secret_hits))
check(
    "RootView is AppModel-driven with DEBUG-only demo routes and no Release mock",
    all(tok in read(root_view) for tok in (
        "@State private var model: AppModel",
        "AppModel()",
        "SetupFlowView(model: model)",
        "SettingsHomeView(model: model)",
        "SubtitleStageView(",
        "AppScenePhase(phase)",
        "-showDemoStage",
        "-showKnowledgeBase",
        "-showDisplaySettings",
        "#if DEBUG",
        "#else",
        "MockLLMClient()",
        "MockTranslationEngine",
    ))
    and read(root_view).index("MockLLMClient()") < read(root_view).index("#else")
    and 'Text("静译")' not in read(root_view),
)
check("README exists and is non-empty", readme_path.is_file() and len(read(readme_path).strip()) > 0)

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL STATIC CHECKS PASSED (static only; Xcode build/test NOT run)")
