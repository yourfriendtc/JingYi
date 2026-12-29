"""Static verification for JingYi M5 setup wizard / Keychain / config / connection test / lifecycle.

Static only: does NOT compile or run Swift/XCTest; does NOT touch real Keychain, microphone or network;
does NOT use real keys. Run on Windows with `python .comate/specs/jingyi-m5-setup-lifecycle/verify_static.py`.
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
    "JingYi/Config/KeychainStore.swift",
    "JingYi/Config/AppConfig.swift",
    "JingYi/App/LifecycleSupport.swift",
    "JingYi/App/ConnectionTesting.swift",
    "JingYi/App/AppModel.swift",
    "JingYi/App/RootView.swift",
    "JingYi/App/JingYiApp.swift",
    "JingYi/UI/Runtime/SubtitleStageView.swift",
    "JingYi/UI/Runtime/RuntimeExitGestureView.swift",
    "JingYi/UI/Setup/SetupFlowView.swift",
    "JingYi/UI/Setup/StagePreviewView.swift",
    "JingYi/UI/Settings/CredentialFormSections.swift",
    "JingYi/UI/Settings/SettingsHomeView.swift",
    "JingYi/UI/Settings/XunfeiSettingsView.swift",
    "JingYi/UI/Settings/LLMSettingsView.swift",
    "JingYi/UI/Settings/AutoAnswerRulesView.swift",
    "JingYi/UI/Settings/PrivacySettingsView.swift",
    "JingYi/UI/Settings/UsageInstructionsView.swift",
    "JingYi/UI/Settings/KnowledgeBaseView.swift",
    "JingYi/UI/Settings/DisplaySettingsView.swift",
    "JingYiTests/Helpers/M5TestDoubles.swift",
    "JingYiTests/KeychainStoreTests.swift",
    "JingYiTests/AppConfigStoreTests.swift",
    "JingYiTests/ConnectionTestingTests.swift",
    "JingYiTests/AppModelTests.swift",
    "JingYiTests/AutoSessionCoordinatorTests.swift",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("M5 source/test files exist", not missing, repr(missing))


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

check("Swift files discovered", len(swift_files) >= 100, f"found {len(swift_files)}")
scan_errors: list[str] = []
for path in swift_files:
    errors = scan_swift(read(path))
    if errors:
        scan_errors.append(f"{path.relative_to(ROOT)}: {errors[0]}")
check("all Swift files pass delimiter/string/comment structure scan", not scan_errors, "\n      ".join(scan_errors))

# ---------------------------------------------------------------- 3. audits
allowed_imports = {
    "Foundation", "CryptoKit", "SwiftUI", "XCTest", "JingYi", "AVFoundation",
    "Observation", "OSLog", "NaturalLanguage", "UniformTypeIdentifiers", "Security", "UIKit", "Network"
}
bad_imports: list[str] = []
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
    "network audit: URLSession only in LLMClient and V2 engine; WebSocket only V2 engine; no Speech/old V1 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) <= {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and "URLSession.shared" not in all_text,
    repr(network_files),
)
av_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import AVFoundation" in read(p)]
check(
    "AVFoundation only imported by Audio capture files",
    set(av_import_files) <= {"JingYi/Audio/AudioCaptureService.swift", "JingYi/Audio/MicrophonePermission.swift"},
    repr(av_import_files),
)
security_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import Security" in read(p)]
check(
    "Security imported only by KeychainStore.swift",
    security_import_files == ["JingYi/Config/KeychainStore.swift"],
    repr(security_import_files),
)
ui_import_files = [p.relative_to(ROOT).as_posix() for p in app_files if "import UIKit" in read(p)]
check(
    "UIKit imported only by LifecycleSupport, RuntimeExitGestureView, SubtitleStageView and StagePreviewView (device idiom for iPhone layout)",
    set(ui_import_files) <= {
        "JingYi/App/LifecycleSupport.swift",
        "JingYi/UI/Runtime/RuntimeExitGestureView.swift",
        "JingYi/UI/Runtime/SubtitleStageView.swift",
        "JingYi/UI/Setup/StagePreviewView.swift",
    },
    repr(ui_import_files),
)
ui_application_files = [p.relative_to(ROOT).as_posix() for p in app_files if "UIApplication" in read(p)]
check(
    "UIApplication only in LifecycleSupport.swift",
    ui_application_files == ["JingYi/App/LifecycleSupport.swift"],
    repr(ui_application_files),
)
gesture_files = [p.relative_to(ROOT).as_posix() for p in app_files if "UILongPressGestureRecognizer" in read(p)]
check(
    "UILongPressGestureRecognizer only in RuntimeExitGestureView.swift",
    gesture_files == ["JingYi/UI/Runtime/RuntimeExitGestureView.swift"],
    repr(gesture_files),
)

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, all_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in sources/tests", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. Keychain
keychain_file = read(ROOT / "JingYi/Config/KeychainStore.swift")
check(
    "KeychainStore: Security generic password, service, four accounts, device-only accessibility",
    all(token in keychain_file for token in (
        "import Security",
        "enum KeychainAccount: String, CaseIterable, Sendable",
        'case xunfeiAppId = "xunfei.appId"',
        'case xunfeiAPIKey = "xunfei.apiKey"',
        'case xunfeiAPISecret = "xunfei.apiSecret"',
        'case llmAPIKey = "llm.apiKey"',
        'static let service = "com.jingyi.ipad"',
        "kSecClassGenericPassword",
        "kSecAttrService",
        "kSecAttrAccount",
        "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly",
        "SecItemCopyMatching",
        "SecItemUpdate",
        "SecItemAdd",
        "SecItemDelete",
        "errSecItemNotFound",
        "func deleteAll() throws",
        "func hasAnyCredentials() throws -> Bool",
        "func loadXunfeiCredentials() throws -> XunfeiCredentials?",
        "func saveXunfeiCredentials(_ credentials: XunfeiCredentials) throws",
        "func loadLLMAPIKey() throws -> String?",
        "func saveLLMAPIKey(_ apiKey: String) throws",
    ))
    and "kSecAttrSynchronizable" not in keychain_file
    and "CustomStringConvertible" not in keychain_file
    and "print(" not in keychain_file
    and "OSLog" not in keychain_file
    and "NSLog" not in keychain_file
    and "钥匙串操作失败（\\(status)）" in keychain_file,
)
keychain_tests = read(ROOT / "JingYiTests/KeychainStoreTests.swift")
check(
    "KeychainStore tests cover accounts/round-trip/not-found/errors/deleteAll/residual/no secret leak",
    all(token in keychain_tests for token in (
        "testServiceAndAccountsMatchSpec",
        "testSaveReadUpdateDeleteRoundTripWithFakeBackend",
        "testReadNotFoundReturnsNilAndOtherErrorThrows",
        "testDeleteNotFoundIsSuccessAndDeleteAllRemovesFourAccounts",
        "testHasAnyCredentialsAndResidualDetection",
        "testLoadSaveXunfeiCredentialsAndLLMKey",
        "testErrorDescriptionDoesNotContainSecretValue",
        "testWriteAndDeleteErrorsPropagate",
        "FakeKeychainBackend",
        "com.jingyi.ipad",
    )),
)

# ---------------------------------------------------------------- 5. AppConfig
app_config_file = read(ROOT / "JingYi/Config/AppConfig.swift")
check(
    "AppConfig/AppConfigStore: config.json atomic, defaults, decodeIfPresent, sanitized policy, no secret fields",
    all(token in app_config_file for token in (
        "enum AppConfigError",
        "struct AppConfig: Codable, Equatable, Sendable",
        "var schemaVersion: Int = 1",
        "var setupCompleted: Bool = false",
        "var xunfeiEndpoint: String = XunfeiV2Auth.endpointURLString",
        "var llmBaseURL: String = LLMConfiguration.defaultBaseURL",
        "var llmModel: String = LLMConfiguration.defaultModel",
        "var policy: AutoAnswerPolicy = AutoAnswerPolicy()",
        "var autoAnswerQuestions: Bool = true",
        "var autoAnswerStatements: Bool = true",
        "var audio: AudioConfig = AudioConfig()",
        "struct AudioConfig: Codable, Equatable, Sendable",
        "var inputGain: Double",
        "audio: try container.decodeIfPresent(AudioConfig.self, forKey: .audio) ?? AudioConfig()",
        "result.audio = AudioConfig(inputGain: result.audio.inputGain)",
        "decodeIfPresent",
        "static func sanitized(_ config: AppConfig) -> AppConfig",
        "statementFlushDelay: clampFinite(policy.statementFlushDelay, min: 0.5, max: 10, fallback: 2.2)",
        "maxParagraphDuration: clampFinite(policy.maxParagraphDuration, min: 5, max: 120, fallback: 25)",
        "maxParagraphChars: clampInt(policy.maxParagraphChars, min: 200, max: 3000, fallback: 900)",
        "contextCount: clampInt(policy.contextCount, min: 1, max: 10, fallback: 4)",
        'static let fileName = "config.json"',
        'static let directoryName = "JingYi"',
        "Application Support",
        ".atomic",
        "配置文件损坏，已使用默认配置",
        "@MainActor",
        "@Observable",
        "final class AppConfigStore",
        "func update(_ mutate: (inout AppConfig) -> Void) throws",
    ))
    and "apiKey" not in app_config_file
    and "apiSecret" not in app_config_file,
)
config_tests = read(ROOT / "JingYiTests/AppConfigStoreTests.swift")
check(
    "AppConfigStore tests cover defaults/round-trip/missing fields/corrupt/policy/audio gain/failure",
    all(token in config_tests for token in (
        "testDefaultsWhenFileMissing",
        "testRoundTripPersistsSetupCompletedLLMAndPolicy",
        "testMissingFieldsDecodeWithDefaults",
        "testCorruptFileFallsBackToDefaultWithoutCrash",
        "testPolicySanitizationClampsAndRejectsNonFinite",
        "testAudioInputGainSanitizationClampsAndRejectsNonFinite",
        "testUpdateWritesAtomicallyAndReplacesMemoryOnlyOnSuccess",
        "testPersistenceFailureThrowsAndKeepsOldConfig",
        "config.json",
    )),
)

# ---------------------------------------------------------------- 6. Lifecycle support + connection testing
lifecycle_file = read(ROOT / "JingYi/App/LifecycleSupport.swift")
check(
    "LifecycleSupport: AudioChunkSource, mic permission provider, idle timer, settings URL",
    all(token in lifecycle_file for token in (
        "import UIKit",
        "protocol AudioChunkSource: AnyObject",
        "extension AudioCaptureService: AudioChunkSource {}",
        "protocol MicrophonePermissionProviding: AnyObject",
        "final class SystemMicrophonePermissionProvider: MicrophonePermissionProviding",
        "protocol IdleTimerControlling: AnyObject",
        "final class SystemIdleTimerController: IdleTimerControlling",
        "protocol AppTerminating: AnyObject",
        "final class SystemAppTerminator: AppTerminating",
        "exit(0)",
        "UIApplication.shared.isIdleTimerDisabled = disabled",
        "enum SystemSettingsURL",
        "UIApplication.openSettingsURLString",
    )),
)
conn_file = read(ROOT / "JingYi/App/ConnectionTesting.swift")
check(
    "ConnectionTesting: LLM minimal stream (Reply with OK./ping/maxTokens 8) without retrieval",
    all(token in conn_file for token in (
        "struct ConnectionTestResult",
        "protocol LLMConnectionTesting: AnyObject",
        "final class LLMConnectionTester: LLMConnectionTesting",
        "testConfig.maxTokens = 8",
        'ChatMessage(role: .system, content: "Reply with OK.")',
        'ChatMessage(role: .user, content: "ping")',
        "LLMClientError",
        "测试成功：已收到 AI 回复",
        "LLMClientError.emptyResponse.userMessage",
    ))
    and "KnowledgeStore" not in conn_file
    and "PreparedRetriever" not in conn_file
    and "URLSession" not in conn_file,
)
check(
    "ConnectionTesting: Xunfei V2 handshake + 6s audio + 15s bilingual caption wait + timeout diagnostics + cleanup, no fallback",
    all(token in conn_file for token in (
        "protocol XunfeiConnectionTesting: AnyObject",
        "protocol XunfeiConnectionDiagnosticsProviding: AnyObject",
        "final class XunfeiConnectionTester: XunfeiConnectionTesting",
        "captureDuration: TimeInterval = 6.0",
        "translationTimeout: TimeInterval = 15.0",
        "try await engine.connect()",
        "try audio.start()",
        "audio.stop()",
        "await engine.finish()",
        "await engine.disconnect()",
        "hasEnglish && hasChinese",
        "sawEnglishFragment = true",
        "sawChineseFragment = true",
        "receivedASRFrameCount",
        "receivedTransFrameCount",
        "ASR 帧数",
        "trans 帧数",
        "英文片段",
        "中文片段",
        "requestMicrophone",
        "测试成功：已收到识别/翻译结果",
        "测试超时：未收到翻译结果",
        "麦克风权限未授权，请先授权麦克风",
        "请先填写讯飞 AppID、APIKey 和 APISecret",
    ))
    and "URLSession" not in conn_file
    and "XunfeiTranslationEngine" not in conn_file,
)
conn_tests = read(ROOT / "JingYiTests/ConnectionTestingTests.swift")
check(
    "ConnectionTesting tests cover LLM messages/success/errors/no-retrieval and Xunfei success/failure/timeout/permission/cleanup/durations/diagnostics/secrets",
    all(token in conn_tests for token in (
        "testLLMTesterSendsSystemReplyWithOKUserPingAndMaxTokens8",
        "testLLMTesterSucceedsOnNonEmptyDelta",
        "testLLMTesterFailsOnEmptyStreamAndMapsErrorsWithoutSecrets",
        "testLLMTesterDoesNotTouchKnowledgeRetriever",
        "testLLMTesterValidatesBeforeCallingClient",
        "testXunfeiTesterSucceedsAfterHandshakeAndBilingualCaption",
        "testXunfeiTesterFailsOnHandshakeErrorWithoutFallback",
        "testXunfeiTesterFailsOnTimeoutWithoutTranslation",
        "testXunfeiTesterTimeoutDiagnosticsReportCountsAndFragments",
        "testXunfeiTesterDefaultDurationsAreSixSecondsCaptureAndFifteenSecondsTimeout",
        "testXunfeiTesterRequestsPermissionOnlyWhenAllowedAndHandlesDenied",
        "testXunfeiTesterAlwaysStopsAudioAndFinishesEngine",
        "testXunfeiTesterRejectsIncompleteCredentialsWithoutEngine",
        "testConnectionResultsNeverContainSecretsOrFullQuery",
        "Reply with OK.",
        "maxTokens, 8",
    )),
)

# ---------------------------------------------------------------- 7. AppModel + coordinator
model_file = read(ROOT / "JingYi/App/AppModel.swift")
check(
    "AppModel: @MainActor @Observable, AppMode/SetupStep/AppScenePhase/ConnectionTestState, setup/runtime/settings",
    all(token in model_file for token in (
        "@MainActor",
        "@Observable",
        "final class AppModel",
        "enum AppMode: Equatable",
        "case loading",
        "case setup(SetupStep)",
        "case runtime",
        "case settings",
        "enum SetupStep: Equatable",
        "case welcome",
        "case recoveredCredentials",
        "case xunfei",
        "case llm",
        "case knowledge",
        "case displayAndRules",
        "case permissionsAndReady",
        "enum AppScenePhase: Equatable",
        "enum ConnectionTestState: Equatable",
        "enum LLMProviderPreset",
    )),
)
check(
    "AppModel: bootstrap/setup gating/R8/residual/save/test/complete",
    all(token in model_file for token in (
        "func bootstrap() async",
        "func advanceSetup() async",
        "var canAdvanceSetup: Bool",
        "hasResidualCredentials",
        "residualDecisionMade",
        "func useResidualCredentials()",
        "func clearResidualCredentials()",
        "func runXunfeiTest(requestMicrophone: Bool) async",
        "func runLLMTest() async",
        "func saveXunfeiCredentials() throws",
        "func saveLLMConfiguration() throws",
        "func applyLLMProviderPreset(_ preset: LLMProviderPreset)",
        "func updatePolicy(_ policy: AutoAnswerPolicy) throws",
        "func setAudioInputGain(_ gain: Double)",
        "func requestMicrophonePermission() async",
        "func completeSetupAndEnterRuntime() async",
        "读取本机凭证失败，请重新填写",
        "testedXunfeiCredentials",
        "testedLLMConfiguration",
        "isXunfeiTestPassed",
        "isLLMTestPassed",
    )),
)
check(
    "AppModel: runtime assembly/lifecycle/audio/clear/reset/idle timer, no URLSession/UIApplication",
    all(token in model_file for token in (
        "func enterRuntime() async",
        "func handleScenePhase(_ phase: AppScenePhase) async",
        "func showSettingsFromRuntime() async",
        "func exitApplication() async",
        "func clearAllCredentials() async",
        "func resetCurrentSession()",
        "audioCapture.start()",
        "audioCapture.suspendForBackground()",
        "audioCapture.resumeIfSuspended()",
        "coordinator.suspendForBackground()",
        "coordinator.resumeIfNeeded()",
        "coordinator.reconnectEngineForAudioChange()",
        "setAudioNotice(\"音频中断，正在恢复…\")",
        "setIdleTimerDisabled(true)",
        "setIdleTimerDisabled(false)",
        "appTerminator.terminate()",
        "AudioCaptureService(",
        "AudioCaptureConfiguration(inputGain:",
        "AudioInputGainControlling",
        "$0.audio.inputGain = clamped",
        "XunfeiV2TranslationEngine(configuration: configuration)",
        "OpenAICompatibleLLMClient(configuration: configuration)",
        "candidatesProvider:",
        "setupCompleted = true",
        "setupCompleted = false",
    ))
    and "try? audioCapture.resumeIfSuspended()" not in model_file
    and "URLSession" not in model_file
    and "UIApplication" not in model_file
    and "print(" not in model_file,
)
coord_file = read(ROOT / "JingYi/Session/AutoSessionCoordinator.swift")
check(
    "AutoSessionCoordinator: audioNotice override + reconnectEngineForAudioChange",
    all(token in coord_file for token in (
        "private(set) var audioNotice: String?",
        "if let audioNotice",
        "func setAudioNotice(_ notice: String?)",
        "func reconnectEngineForAudioChange() async",
        "await engine.finish()",
        "try await engine.connect()",
    )),
)
model_tests = read(ROOT / "JingYiTests/AppModelTests.swift")
check(
    "AppModel tests cover bootstrap/R8/setup gating/save failure/runtime/lifecycle/audio/settings/clear/reset",
    all(token in model_tests for token in (
        "testBootstrapWithSetupCompletedAndValidConfigEntersRuntimeAndStarts",
        "testBootstrapWhenSetupIncompleteEntersWelcome",
        "testSetAudioInputGainPersistsClampsAndUpdatesAudioService",
        "testBootstrapResidualKeychainShowsExplicitChoiceStep",
        "testUseResidualCredentialsPrefillsAndClearDeletesAll",
        "testBootstrapMissingXunfeiOrLLMOrMicrophoneRoutesToCorrectStep",
        "testBootstrapKeychainReadErrorRoutesToSetupWithoutCrash",
        "testBootstrapCorruptConfigFallsBackToSetup",
        "testSetupAdvanceRequiresXunfeiAndLLMTestSuccessAndInvalidatesOnEdit",
        "testSaveKeychainFailureBlocksAdvanceAndShowsMessage",
        "testLLMProviderPresetsFillBaseURLAndModel",
        "testPolicyUpdatePersistsAndClamps",
        "testRuntimeStartsAudioForwardsChunksAndConnectsEngine",
        "testSceneBackgroundSuspendsAudioCoordinatorAndKeepsMode",
        "testSceneActiveResumesAudioAndCoordinatorWithoutReplaying",
        "testIdleTimerEnabledOnlyInRuntime",
        "testAudioInterruptionSetsNoticeAndResumes",
        "testAudioRouteChangeReconnectsEngineWithoutClearingCaptions",
        "testShowSettingsFromRuntimeStopsComponentsAndRestartRebuildsAndEmitsCaptions",
        "testAudioResumeErrorsAreSurfacedInsteadOfSwallowed",
        "testClearAllCredentialsDeletesKeysResetsSetupCompletedAndReturnsToSetup",
        "testResetCurrentSessionClearsCaptionsAndAnswersOnly",
        "testExitApplicationStopsAudioEngineAndTasksBeforeTerminating",
    )),
)
coord_tests = read(ROOT / "JingYiTests/AutoSessionCoordinatorTests.swift")
check(
    "AutoSessionCoordinator tests include audioNotice and audio change reconnect",
    "testAudioNoticeOverridesRuntimeNoticeUntilCleared" in coord_tests
    and "testReconnectEngineForAudioChangeFinishesAndConnectsWithoutClearingCaptions" in coord_tests,
)

# ---------------------------------------------------------------- 8. Setup / settings UI
sections_file = read(ROOT / "JingYi/UI/Settings/CredentialFormSections.swift")
check(
    "CredentialFormSections: Xunfei/LLM forms with SecureField + test states + rules editor",
    all(token in sections_file for token in (
        "struct XunfeiCredentialsFormSection: View",
        "struct LLMConfigurationFormSection: View",
        "struct AutoAnswerRulesSection: View",
        'TextField("AppID"',
        'SecureField("APIKey"',
        'SecureField("APISecret"',
        'Picker("服务商预设"',
        'TextField("Base URL"',
        'TextField("模型名"',
        'SecureField("API Key"',
        'Button("测试连接")',
        "点测试连接后，请立即对麦克风用英文说一句话",
        "正在连接…",
        "测试成功：已收到识别/翻译结果",
        "测试成功：已收到 AI 回复",
        "model.runXunfeiTest(requestMicrophone: allowsMicrophonePrompt)",
        "await model.runLLMTest()",
        "Stepper(",
        "恢复默认规则",
        "2.2",
        "25",
        "900",
    )),
)
setup_file = read(ROOT / "JingYi/UI/Setup/SetupFlowView.swift")
check(
    "SetupFlowView: six steps + recovered credentials + knowledge warning + permissions/fullscreen + nav buttons",
    all(token in setup_file for token in (
        "struct SetupFlowView: View",
        "NavigationStack",
        "Form {",
        "发现本机钥匙串里有之前保存的凭证",
        "使用这些凭证继续",
        "清除旧凭证并重新填写",
        "XunfeiCredentialsFormSection(model: model, allowsMicrophonePrompt: true)",
        "LLMConfigurationFormSection(model: model)",
        "KnowledgeBaseView(store: model.knowledgeStore, embedded: true)",
        "留空时所有回答都会是 AI 综合回答",
        "AutoAnswerRulesSection(model: model)",
        "DisplaySettingsView(store: model.displaySettings, embedded: true)",
        "开始设置",
        "上一步",
        "下一步",
        "开始全自动字幕",
        "授权麦克风",
        "去系统设置",
        "SystemSettingsURL.settingsURLString",
        "建议打开「专注模式」并开启「引导式访问」锁定静译。打开引导式访问：设置 → 辅助功能 → 引导式访问。在静译中连按三次侧边按钮开始/结束。需要时可在引导式访问里关闭触控。",
        "StagePreviewView(displaySettings: model.displaySettings)",
        "canAdvanceSetup",
    )),
)
preview_file = read(ROOT / "JingYi/UI/Setup/StagePreviewView.swift")
check(
    "StagePreviewView: fixed sample captions/answers using runtime columns, StageLayout, no network/LLM",
    all(token in preview_file for token in (
        "struct StagePreviewView: View",
        "LiveCaptionColumn(captions: sampleCaptions, scale: scale, compact: compact)",
        "AIAnswerColumn(answers: sampleAnswers, scale: scale, compact: compact)",
        "StageLayout.axis(",
        "StageLayout.captionExtent(total: Double(geometry.size.width))",
        "StageLayout.captionExtent(total: Double(geometry.size.height))",
        "DisplayStyle.paper",
        "全屏字幕预览",
    ))
    and "URLSession" not in preview_file
    and "LLMClient" not in preview_file,
)
home_file = read(ROOT / "JingYi/UI/Settings/SettingsHomeView.swift")
check(
    "SettingsHomeView: status summary, start button, subpages, clear-all-keys confirm",
    all(token in home_file for token in (
        "struct SettingsHomeView: View",
        "NavigationStack",
        "状态摘要",
        "讯飞同传：",
        "AI 回答：",
        "备课知识库：",
        "麦克风权限：",
        "麦克风灵敏度",
        "Slider(",
        "model.setAudioInputGain($0)",
        "model.audioInputGain",
        "Button(\"开始全自动字幕\")",
        "model.enterRuntime()",
        "XunfeiSettingsView(model: model)",
        "LLMSettingsView(model: model)",
        "KnowledgeBaseView(store: model.knowledgeStore, embedded: true)",
        "AutoAnswerRulesView(model: model)",
        "DisplaySettingsView(store: model.displaySettings, embedded: true)",
        "PrivacySettingsView(model: model)",
        "UsageInstructionsView()",
        "清除全部密钥",
        "清除全部密钥？",
        "model.clearAllCredentials()",
        "showExitAppAlert",
        'Button("退出程序", role: .destructive)',
        'alert("退出程序？"',
        "model.exitApplication()",
    )),
)
xunfei_settings = read(ROOT / "JingYi/UI/Settings/XunfeiSettingsView.swift")
llm_settings = read(ROOT / "JingYi/UI/Settings/LLMSettingsView.swift")
rules_view = read(ROOT / "JingYi/UI/Settings/AutoAnswerRulesView.swift")
privacy_view = read(ROOT / "JingYi/UI/Settings/PrivacySettingsView.swift")
usage_view = read(ROOT / "JingYi/UI/Settings/UsageInstructionsView.swift")
check(
    "Settings subpages: Xunfei/LLM save + rules + privacy/clear + usage instructions",
    all(token in xunfei_settings for token in (
        "XunfeiCredentialsFormSection(model: model, allowsMicrophonePrompt: false)",
        "Button(\"保存讯飞凭证\")",
        "model.saveXunfeiCredentials()",
    ))
    and all(token in llm_settings for token in (
        "LLMConfigurationFormSection(model: model)",
        "Button(\"保存 AI 配置\")",
        "model.saveLLMConfiguration()",
    ))
    and "AutoAnswerRulesSection(model: model)" in rules_view
    and all(token in privacy_view for token in (
        "隐私说明",
        "清空当前会话",
        "model.resetCurrentSession()",
        "清除全部密钥",
        "model.clearAllCredentials()",
        "top 8",
    ))
    and all(token in usage_view for token in (
        "退出字幕与进入设置",
        "四指长按屏幕任意位置约 2.5 秒",
        "退出程序",
        "该自行退出方式仅适合个人侧载使用，不适合 App Store 上架",
        "引导式访问与专注模式",
        "建议打开「专注模式」并开启「引导式访问」锁定静译",
        "已知限制",
        "锁屏、切到其他 App 或设备重启后",
        "不申请后台音频",
        "删除 App 后钥匙串可能保留旧凭证",
    )),
)
base_view = read(ROOT / "JingYi/UI/Settings/KnowledgeBaseView.swift")
display_view = read(ROOT / "JingYi/UI/Settings/DisplaySettingsView.swift")
check(
    "KnowledgeBaseView/DisplaySettingsView support embedded without removing NavigationStack defaults",
    "var embedded: Bool = false" in base_view
    and "NavigationStack" in base_view
    and "if embedded" in base_view
    and "var embedded: Bool = false" in display_view
    and "NavigationStack" in display_view
    and "if embedded" in display_view,
)

# ---------------------------------------------------------------- 9. Runtime / hidden gesture / RootView
runtime_files = [
    read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift"),
    read(ROOT / "JingYi/UI/Runtime/LiveCaptionColumn.swift"),
    read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift"),
]
forbidden_runtime_ui = ["Button", "TextField", "SecureField", "NavigationStack", "TabView", "Slider(", "Stepper(", "Toggle(", "Link(", "Menu", "toolbar"]
stage_file = runtime_files[0]
column_text = runtime_files[1] + "\n" + runtime_files[2]
found_runtime_ui = [token for token in forbidden_runtime_ui if token in column_text]
check("runtime columns still have no interactive controls", not found_runtime_ui, repr(found_runtime_ui))
stage_forbidden_ui = [token for token in forbidden_runtime_ui if token != "Button"]
found_stage_ui = [token for token in stage_forbidden_ui if token in stage_file]
check(
    "runtime stage only exposes visible exit subtitle button",
    not found_stage_ui and stage_file.count('Button("退出字幕")') == 1,
    repr(found_stage_ui),
)
check(
    "SubtitleStageView: visible 44pt exit button + confirmation + full-screen backup gesture + StageLayout iPhone compact safe area + hidden system UI + coordinator.start()",
    all(token in stage_file for token in (
        "let coordinator: AutoSessionCoordinator",
        "let displaySettings: DisplaySettingsStore",
        "var onExitRequested: () -> Void = {}",
        "var onTerminateRequested: () -> Void = {}",
        "@State private var showExitConfirmation = false",
        'Button("退出字幕")',
        "frame(minWidth: 44, minHeight: 44)",
        "DisplayStyle.ink.opacity(0.5)",
        "RuntimeExitGestureView",
        "showExitConfirmation = true",
        ".allowsHitTesting(!showExitConfirmation)",
        "RuntimeExitConfirmationOverlay(",
        "onExitRequested()",
        "onTerminate:",
        "onTerminateRequested()",
        "import UIKit",
        "UIDevice.current.userInterfaceIdiom == .phone",
        "geometry.safeAreaInsets",
        "StageLayout.axis(",
        "StageLayout.captionExtent(total: Double(contentWidth))",
        "StageLayout.captionExtent(total: Double(contentHeight))",
        "LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)",
        "AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale, compact: compact)",
        ".statusBarHidden(true)",
        ".persistentSystemOverlays(.hidden)",
        "await coordinator.start()",
        'Text("演示模式")',
    ))
    and all(token not in stage_file for token in ("size: 30", "size: 32", "size: 26", "size: 25", "geometry.size.width * 0.45", "geometry.size.height * 0.45")),
)
gesture_view = read(ROOT / "JingYi/UI/Runtime/RuntimeExitGestureView.swift")
check(
    "RuntimeExitGestureView: full-screen four-finger 2.5s backup + confirmation overlay (暂停字幕并进入设置？/继续字幕/退出并进入设置) with ViewThatFits and 44pt buttons",
    all(token in gesture_view for token in (
        "struct RuntimeExitGestureView: View",
        "FourFingerLongPressView",
        "UILongPressGestureRecognizer",
        "numberOfTouchesRequired = 4",
        "minimumPressDuration = 2.5",
        "frame(maxWidth: .infinity, maxHeight: .infinity)",
        "struct RuntimeExitConfirmationOverlay: View",
        "暂停字幕并进入设置？",
        'Button("继续字幕")',
        'Button("退出并进入设置")',
        'Button("退出程序")',
        "onContinue()",
        "onExit()",
        "onTerminate()",
        "onTrigger()",
        "ViewThatFits(in: .horizontal)",
        "frame(minWidth: 44, minHeight: 44)",
    ))
    and gesture_view.count("frame(minWidth: 44, minHeight: 44)") >= 3
    and "width: 64" not in gesture_view
    and "height: 64" not in gesture_view
    and "URLSession" not in gesture_view,
)
root_file = read(ROOT / "JingYi/App/RootView.swift")
check(
    "RootView: AppModel-driven loading/setup/runtime/settings + scenePhase + DEBUG-only demo routes",
    all(token in root_file for token in (
        "@State private var model: AppModel",
        "AppModel()",
        "SetupFlowView(model: model)",
        "SettingsHomeView(model: model)",
        "SubtitleStageView(",
        "onExitRequested",
        "onTerminateRequested",
        "showSettingsFromRuntime",
        "exitApplication",
        "AppScenePhase(phase)",
        "await model.bootstrap()",
        "-showDemoStage",
        "-showKnowledgeBase",
        "-showDisplaySettings",
        "DisplaySettingsView(store: displaySettings)",
        "KnowledgeBaseView(store: knowledgeStore)",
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
    and root_file.index("-showDemoStage") < root_file.index("#else")
    and root_file.index("-showKnowledgeBase") < root_file.index("#else")
    and root_file.index("-showDisplaySettings") < root_file.index("#else"),
)
app_entry = read(ROOT / "JingYi/App/JingYiApp.swift")
check(
    "JingYiApp remains the single @main entry with WindowGroup { RootView() }",
    app_entry.count("@main") == 1
    and "WindowGroup {" in app_entry
    and "RootView()" in app_entry
    and app_text.count("@main") == 1,
)
pbx = read(ROOT / "JingYi.xcodeproj/project.pbxproj")
check(
    "project still locks full screen and has no background audio mode",
    "INFOPLIST_KEY_UIRequiresFullScreen = YES;" in pbx
    and "UIBackgroundModes" not in pbx,
)

# ---------------------------------------------------------------- 10. tests presence / counts
REQUIRED_TEST_METHODS = {
    "JingYiTests/KeychainStoreTests.swift": [
        "testServiceAndAccountsMatchSpec",
        "testSaveReadUpdateDeleteRoundTripWithFakeBackend",
        "testReadNotFoundReturnsNilAndOtherErrorThrows",
        "testDeleteNotFoundIsSuccessAndDeleteAllRemovesFourAccounts",
        "testHasAnyCredentialsAndResidualDetection",
        "testLoadSaveXunfeiCredentialsAndLLMKey",
        "testErrorDescriptionDoesNotContainSecretValue",
        "testWriteAndDeleteErrorsPropagate",
    ],
    "JingYiTests/AppConfigStoreTests.swift": [
        "testDefaultsWhenFileMissing",
        "testRoundTripPersistsSetupCompletedLLMAndPolicy",
        "testMissingFieldsDecodeWithDefaults",
        "testCorruptFileFallsBackToDefaultWithoutCrash",
        "testPolicySanitizationClampsAndRejectsNonFinite",
        "testAudioInputGainSanitizationClampsAndRejectsNonFinite",
        "testUpdateWritesAtomicallyAndReplacesMemoryOnlyOnSuccess",
        "testPersistenceFailureThrowsAndKeepsOldConfig",
    ],
    "JingYiTests/ConnectionTestingTests.swift": [
        "testLLMTesterSendsSystemReplyWithOKUserPingAndMaxTokens8",
        "testLLMTesterSucceedsOnNonEmptyDelta",
        "testLLMTesterFailsOnEmptyStreamAndMapsErrorsWithoutSecrets",
        "testLLMTesterDoesNotTouchKnowledgeRetriever",
        "testLLMTesterValidatesBeforeCallingClient",
        "testXunfeiTesterSucceedsAfterHandshakeAndBilingualCaption",
        "testXunfeiTesterFailsOnHandshakeErrorWithoutFallback",
        "testXunfeiTesterFailsOnTimeoutWithoutTranslation",
        "testXunfeiTesterTimeoutDiagnosticsReportCountsAndFragments",
        "testXunfeiTesterDefaultDurationsAreSixSecondsCaptureAndFifteenSecondsTimeout",
        "testXunfeiTesterRequestsPermissionOnlyWhenAllowedAndHandlesDenied",
        "testXunfeiTesterAlwaysStopsAudioAndFinishesEngine",
        "testXunfeiTesterRejectsIncompleteCredentialsWithoutEngine",
        "testConnectionResultsNeverContainSecretsOrFullQuery",
    ],
    "JingYiTests/AppModelTests.swift": [
        "testBootstrapWithSetupCompletedAndValidConfigEntersRuntimeAndStarts",
        "testBootstrapWhenSetupIncompleteEntersWelcome",
        "testSetAudioInputGainPersistsClampsAndUpdatesAudioService",
        "testBootstrapResidualKeychainShowsExplicitChoiceStep",
        "testUseResidualCredentialsPrefillsAndClearDeletesAll",
        "testBootstrapMissingXunfeiOrLLMOrMicrophoneRoutesToCorrectStep",
        "testBootstrapKeychainReadErrorRoutesToSetupWithoutCrash",
        "testBootstrapCorruptConfigFallsBackToSetup",
        "testSetupAdvanceRequiresXunfeiAndLLMTestSuccessAndInvalidatesOnEdit",
        "testSaveKeychainFailureBlocksAdvanceAndShowsMessage",
        "testLLMProviderPresetsFillBaseURLAndModel",
        "testPolicyUpdatePersistsAndClamps",
        "testRuntimeStartsAudioForwardsChunksAndConnectsEngine",
        "testSceneBackgroundSuspendsAudioCoordinatorAndKeepsMode",
        "testSceneActiveResumesAudioAndCoordinatorWithoutReplaying",
        "testIdleTimerEnabledOnlyInRuntime",
        "testAudioInterruptionSetsNoticeAndResumes",
        "testAudioRouteChangeReconnectsEngineWithoutClearingCaptions",
        "testShowSettingsFromRuntimeStopsComponentsAndRestartRebuildsAndEmitsCaptions",
        "testAudioResumeErrorsAreSurfacedInsteadOfSwallowed",
        "testClearAllCredentialsDeletesKeysResetsSetupCompletedAndReturnsToSetup",
        "testResetCurrentSessionClearsCaptionsAndAnswersOnly",
        "testExitApplicationStopsAudioEngineAndTasksBeforeTerminating",
    ],
    "JingYiTests/AutoSessionCoordinatorTests.swift": [
        "testAudioNoticeOverridesRuntimeNoticeUntilCleared",
        "testReconnectEngineForAudioChangeFinishesAndConnectsWithoutClearingCaptions",
    ],
}
missing_tests: list[str] = []
for rel, methods in REQUIRED_TEST_METHODS.items():
    text = read(ROOT / rel)
    for method in methods:
        if not re.search(rf"\bfunc\s+{re.escape(method)}\s*\(", text):
            missing_tests.append(f"{rel}: {method}")
check("M5 required test methods exist", not missing_tests, repr(missing_tests))

total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes M5 tests", total_test_methods >= 450, f"count={total_test_methods}")

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL M5 STATIC CHECKS PASSED (static only; Xcode build / XCTest / real Keychain / mic / network NOT run)")
