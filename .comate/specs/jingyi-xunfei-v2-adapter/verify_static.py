"""Static verification for JingYi Xunfei V2.0 independent adapter.

Static only: does NOT compile or run Swift/XCTest; does NOT connect to real Xunfei; does NOT use real keys.
Checks:
  1. Required V2 source/test/fixture files exist; V1 placeholder files remain intact.
  2. Swift structure scan (comments / strings / balanced delimiters).
  3. Import / silent / network whitelist / secret audits.
  4. XunfeiV2Auth assertions (endpoint, params, sorting/encoding, HMAC-SHA1 Insecure.SHA1, Base64, utc +0000, redaction, dummy vector tests).
  5. XunfeiV2WireModels assertions (handshake, extra_func.trans.code, asr/trans/tts, seg_id/segId, type 0/1, end+dst empty, ping/end constants).
  6. XunfeiV2TranslationEngine assertions (40ms binary send, 5s idle ping, finish end, assembler mapping, reconnect, URLSessionWebSocketTask).
  7. Tests presence / total count; SYNTHETIC fixture labeling; gated live smoke test.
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
    "JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift",
    "JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift",
    "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift",
    "JingYi/Engines/Xunfei/XunfeiAuth.swift",
    "JingYi/Engines/Xunfei/XunfeiWireModels.swift",
    "JingYi/Engines/Xunfei/XunfeiResultAssembler.swift",
    "JingYiTests/XunfeiV2AuthTests.swift",
    "JingYiTests/XunfeiV2WireModelsTests.swift",
    "JingYiTests/XunfeiV2TranslationEngineTests.swift",
    "JingYiTests/XunfeiV2LiveSmokeTests.swift",
    "JingYiTests/Helpers/XunfeiV2TestDoubles.swift",
    "JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift",
]
missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
check("Xunfei V2 source/test/fixture files exist", not missing, repr(missing))

v1_auth = read(ROOT / "JingYi/Engines/Xunfei/XunfeiAuth.swift")
v1_wire = read(ROOT / "JingYi/Engines/Xunfei/XunfeiWireModels.swift")
check(
    "V1 placeholder files remain intact (not renamed/rewritten to fake V2 compatibility)",
    "wss://ws-api.xf-yun.com/v1/private/simult_interpretation" in v1_auth
    and "enum XunfeiAuth" in v1_auth
    and "struct XunfeiRequestConfig" in v1_wire
    and "同声传译 V2.0" in v1_wire,
)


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

check("Swift files discovered", len(swift_files) >= 85, f"found {len(swift_files)}")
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
    "network audit: URLSession only in LLMClient.swift and XunfeiV2TranslationEngine.swift; WebSocket only in V2 engine; no Speech/old V1 engine",
    all(token not in app_text for token in ("import Speech", "XunfeiTranslationEngine"))
    and set(network_files) <= {"JingYi/AI/LLMClient.swift", "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and set(websocket_files) == {"JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift"}
    and "URLSession.shared" not in all_text,
    repr(network_files),
)

secret_hits = []
for pattern in (r"sk-[A-Za-z0-9]{16,}", r"\b[0-9a-fA-F]{40,}\b", r"AKID[A-Za-z0-9]{16,}"):
    if re.search(pattern, all_text):
        secret_hits.append(pattern)
check("secret audit: no secret-like literals in sources/tests", not secret_hits, repr(secret_hits))

# ---------------------------------------------------------------- 4. XunfeiV2Auth assertions
auth_file = read(ROOT / "JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift")
check(
    "XunfeiV2Auth: independent endpoint + confirmed query params + default en->cn / pcm / 16000 / normal / use_tts=false",
    all(token in auth_file for token in (
        "import CryptoKit",
        "enum XunfeiV2Auth",
        'static let endpointURLString = "wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"',
        'static let signatureParameterName = "signature"',
        "struct XunfeiV2AuthParams",
        'add("appId", params.appId)',
        'add("accessKeyId", params.accessKeyId)',
        'add("uuid", params.uuid)',
        'add("utc", params.utc)',
        'add("lang", params.lang)',
        'add("target_lang", params.targetLang)',
        'add("codec", params.codec)',
        'add("samplerate", String(params.sampleRate))',
        'add("trans_type", params.transType)',
        'add("use_tts", params.useTTS ? "true" : "false")',
        'add("trans_strategy", transStrategy)',
        "lang: String = \"en\"",
        "targetLang: String = \"cn\"",
        "codec: String = \"pcm\"",
        "sampleRate: Int = 16_000",
        "transType: String = \"normal\"",
        "useTTS: Bool = false",
        "transStrategy: String? = nil",
    ))
    and "audio_encode" not in auth_file,
)
check(
    "XunfeiV2Auth: filter empty -> ASCII sort -> strict RFC3986 encode -> HMAC<Insecure.SHA1> -> Base64 -> signature",
    all(token in auth_file for token in (
        "lhs.name.utf8.lexicographicallyPrecedes(rhs.name.utf8)",
        "percentEncode($0.name)",
        "percentEncode($0.value)",
        "HMAC<Insecure.SHA1>.authenticationCode",
        "Data(code).base64EncodedString()",
        'components.percentEncodedQuery = canonical',
        'percentEncode(signatureValue)',
        "guard !value.isEmpty else { return }",
        "static func percentEncode(_ value: String) -> String",
        "queryUnreservedBytes",
    )),
)
check(
    "XunfeiV2Auth: utc +0000 format, wss validation, redacted description hides secrets/query",
    all(token in auth_file for token in (
        "static func utcString(_ date: Date) -> String",
        'formatter.locale = Locale(identifier: "en_US_POSIX")',
        "formatter.timeZone = TimeZone(secondsFromGMT: 0)",
        'formatter.dateFormat = "yyyy-MM-dd\'T\'HH:mm:ssZ"',
        'scheme == "wss"',
        "static func redactedURLDescription",
        "（参数已脱敏）",
        "components.percentEncodedQuery = nil",
    )),
)

auth_tests = read(ROOT / "JingYiTests/XunfeiV2AuthTests.swift")
check(
    "XunfeiV2Auth tests: independent dummy vector canonical/signature/URL + defaults/utc/redaction",
    all(token in auth_tests for token in (
        "testDummyVectorCanonicalQueryOrderAndEncoding",
        "testDummyVectorSignatureAndSignedURL",
        "testDefaultsMatchConfirmedParams",
        "testEmptyParamsFilteredAndTransStrategyOmitted",
        "testUTCFormatUsesPlusZeroZeroZeroZero",
        "testSignedURLUsesDistinctUUIDAndUTCValues",
        "testInvalidEndpointAndSchemeRejected",
        "testRedactedDescriptionHidesKeysAndQuery",
        "accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000",
        "XzpqXhhIaSjPRJz30xAxhPBHe5A=",
        "XzpqXhhIaSjPRJz30xAxhPBHe5A%3D",
        'XCTAssertEqual(XunfeiV2Auth.utcString(fixedDate()), "2026-01-02T03:04:05+0000")',
    )),
)

# ---------------------------------------------------------------- 5. wire model assertions
wire_file = read(ROOT / "JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift")
check(
    "XunfeiV2WireModels: config defaults, end constant only, no V1 wire reuse",
    all(token in wire_file for token in (
        "struct XunfeiV2EngineConfiguration: Equatable, Sendable",
        "var audioInterval: TimeInterval",
        "var pingInterval: TimeInterval",
        "var maxQueuedAudioChunks: Int",
        "var redactedDescription: String",
        "enum XunfeiV2WireRequest",
        'static let endMessage = "{\\"end\\":true}"',
        "enum XunfeiV2DecodedMessage: Equatable, Sendable",
        "case actionStarted(transCode: Int?)",
        "case actionEnded(code: String?)",
        "case asr(XunfeiV2ASRFragment)",
        "case trans(XunfeiV2TransFragment)",
        "case ttsIgnored",
        "case completionMarkerIgnored",
    ))
    and "pingMessage" not in wire_file
    and "XunfeiResponseEnvelope" not in wire_file
    and "XunfeiRequestFrame" not in wire_file
    and "XunfeiResponsePayload" not in wire_file,
)
check(
    "XunfeiV2WireModels: official handshake data.action=started + data.extra_func.trans.code, abnormal data.action=end",
    all(token in wire_file for token in (
        'let msgType = stringValue(root["msg_type"])',
        'let dataObject = root["data"] as? [String: Any]',
        'let action = stringValue(dataObject?["action"]) ?? stringValue(root["action"])',
        'if action == "started"',
        'let extra = dataObject?["extra_func"] ?? root["extra_func"]',
        'transCode(from: extra)',
        'if action == "end"',
        'return .actionEnded(code: code)',
        'if msgType == "started"',
        'extra["trans"] as? [String: Any]',
        'intValue(trans["code"])',
    )),
)
check(
    "XunfeiV2WireModels: official ASR cn.st.rt[].ws[].cw[].w + cn.st.type + ls; trans decode, seg_id/segId -> seg-<id>, type 0 final / 1 intermediate, end+dst empty ignored, tts ignored before data without reading audio",
    all(token in wire_file for token in (
        'if resType == "tts"',
        "return .ttsIgnored",
        'case "asr":',
        'dataObject["seg_id"]',
        'let cn = dataObject["cn"] as? [String: Any]',
        'let st = cn?["st"] as? [String: Any]',
        'st?["type"] ?? dataObject["type"]',
        'boolValue(dataObject["ls"]) ?? boolValue(dataObject["end"])',
        'asrText(from: st?["rt"])',
        'cwItem["w"]',
        'case "trans":',
        'dataObject["segId"]',
        'dataObject["type"]',
        'dataObject["end"]',
        'dataObject["dst"]',
        'dataObject["src"]',
        'dataObject["text"]',
        "if isEnd && dst.isEmpty {",
        "return .completionMarkerIgnored",
        "if dst.isEmpty {",
        "return .ignored",
        'static func sentenceKey(segID: String) -> String',
        '"seg-\\(segID.trimmingCharacters(in: .whitespacesAndNewlines))"',
        "private static func segmentFinalFlag",
        "case 0:",
        "return true",
        "case 1:",
        "return false",
        "private static func boolValue",
        "private static func normalizedSegID",
    ))
    and '"audio"' not in wire_file
    and '["audio"]' not in wire_file
    and wire_file.index('if resType == "tts"') < wire_file.index('guard let dataObject = dataObject else'),
)

wire_tests = read(ROOT / "JingYiTests/XunfeiV2WireModelsTests.swift")
synthetic = read(ROOT / "JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift")
check(
    "XunfeiV2WireModels tests + SYNTHETIC fixtures cover handshake/seg/type/end/tts/invalid",
    all(token in wire_tests for token in (
        "testActionStartedWithTransCodeZero",
        "testActionEndedCarriesServerCode",
        "testActionStartedNonZeroOrMissingTransCode",
        "testASRFinalAndIntermediateStringAndNumericTypes",
        "testTransFinalIntermediateAndSegIDMatchesASRKey",
        "testCompletionMarkerEndTrueWithEmptyDstIsIgnored",
        "testTTSFrameIsIgnoredWithoutReadingAudio",
        "testInvalidJSONAndMissingSegIDIgnoredOrThrow",
        "testControlMessageEndOnly",
        "testFlexibleTypeEndParsing",
        "testEngineConfigurationDefaultsAndRedactedDescription",
    ))
    and all(token in synthetic for token in (
        "SYNTHETIC fixtures",
        "NOT real Xunfei responses",
        "actionStarted",
        "actionStartedOfficial",
        "actionEndedIdleTimeout",
        "actionEndedTransUnavailable",
        "actionStartedTransError",
        "asrOfficialIntermediate",
        "asrOfficialFinal",
        "asrIntermediate",
        "asrFinalNumeric",
        "transIntermediate",
        "transFinal",
        "transOfficialFinal",
        "transCompletionMarker",
        "ttsFrameWithInvalidAudio",
        "asrMissingSeg",
        "invalidJSON",
    )),
)

# ---------------------------------------------------------------- 6. engine assertions
engine_file = read(ROOT / "JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift")
check(
    "XunfeiV2TranslationEngine: socket abstraction + real URLSessionWebSocketTask implementation",
    all(token in engine_file for token in (
        "protocol XunfeiV2Socket: AnyObject",
        "func sendPing() async throws",
        "enum XunfeiV2SocketMessage",
        "final class URLSessionXunfeiV2Socket: XunfeiV2Socket",
        "URLSessionWebSocketTask",
        "session.webSocketTask(with: url)",
        "task.resume()",
        "try await task.send(.string(text))",
        "try await task.send(.data(data))",
        "task.sendPing { error in",
        "withCheckedThrowingContinuation",
        "try await task.receive()",
        "task.cancel(with: .goingAway, reason: nil)",
        "URLSessionWebSocketDelegate",
        "XunfeiV2WebSocketDelegate",
        "didOpenWithProtocol",
        "didCloseWith",
        "didCompleteWithError",
        "connectionDiagnostic",
        "httpStatusCode",
        "closeCode",
        "delegate: webSocketDelegate",
        "final class XunfeiV2TranslationEngine: SpeechTranslationEngine",
        "func connect() async throws",
        "func push(_ chunk: AudioChunk) async",
        "func finish() async",
        "func disconnect() async",
    )),
)
check(
    "XunfeiV2TranslationEngine: handshake trans.code==0, 40ms binary PCM send, 5s idle ping, finish {end:true}",
    all(token in engine_file for token in (
        "XunfeiV2Auth.signedURL(",
        "uuidProvider()",
        "XunfeiV2Auth.utcString(now())",
        "receiveHandshake(socket:",
        "guard let code, code == 0 else {",
        "XunfeiV2EngineError.transNotAvailable(code: code)",
        "case .actionEnded(let code):",
        "throw XunfeiV2EngineError.serverError(code: code)",
        "try await socket.sendBinary(data)",
        "await audioSleep(configuration.audioInterval)",
        "maxQueuedAudioChunks",
        "await pingSleep(configuration.pingInterval)",
        "idle >= configuration.pingInterval",
        "try await socket.sendPing()",
        "try? await socket.sendText(XunfeiV2WireRequest.endMessage)",
        "finishTimeout",
        "XunfeiV2WireRequest.endMessage",
    ))
    and "pingMessage" not in engine_file,
)
check(
    "XunfeiV2TranslationEngine: assembler mapping, tts/completion ignored, reconnect with new signed URL, no fallback",
    all(token in engine_file for token in (
        "XunfeiResultAssembler",
        "assembler.ingestRecognition(normalized, now: now)",
        "assembler.ingestTranslation(normalized, now: now)",
        "XunfeiRecognitionFragment(",
        "XunfeiTranslationFragment(",
        "case .ttsIgnored, .completionMarkerIgnored, .ignored, .actionOther:",
        "await reconnect(oldSocket: socket, generation: generation)",
        "emit(.state(.reconnecting(attempt: attempt)))",
        "let url = try makeSignedURL()",
        "await reconnectSleep(delay)",
        "reconnectBackoff(attempt:",
        "resetAssembler()",
        "guard let code, code == 0 else {",
        "XunfeiV2EngineError.transNotAvailable(code: code)",
        "var userMessage: String",
        "同声传译服务不可用",
        "（code ",
    ))
    and "URLSessionWebSocketTask" in engine_file
    and "XunfeiV2Auth.percentEncode" not in engine_file,
)
check(
    "XunfeiV2TranslationEngine: redacted handshake/socket diagnostics and trimmed credentials before signing",
    all(token in engine_file for token in (
        "var lastSocketDiagnostic: String?",
        "var receivedHandshakeMessageCount: Int",
        "var ignoredHandshakeMessageCount: Int",
        "rememberSocketDiagnostic(socket)",
        "connectionDiagnostic",
        "configuration.appId.trimmingCharacters(in: .whitespacesAndNewlines)",
        "configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)",
        "configuration.apiSecret.trimmingCharacters(in: .whitespacesAndNewlines)",
        "handshakeMessageCount += 1",
        "handshakeIgnoredMessageCount += 1",
    ))
    and "absoluteString" not in engine_file,
)
check(
    "XunfeiV2EngineError messages avoid server body/sid/secrets and no fallback translation path",
    all(token not in engine_file for token in (
        "XunfeiAuth.signedURL",
        "XunfeiWireDecoder",
        "OpenAICompatibleLLMClient",
        "URLSession.shared",
    )),
)

engine_tests = read(ROOT / "JingYiTests/XunfeiV2TranslationEngineTests.swift")
doubles = read(ROOT / "JingYiTests/Helpers/XunfeiV2TestDoubles.swift")
check(
    "XunfeiV2TranslationEngine tests: fake socket handshake/40ms/ping/finish/captions/tts/completion/reconnect/redaction",
    all(token in engine_tests for token in (
        "testConnectHandshakeTransCodeZeroEmitsListening",
        "testConnectTransCodeNonZeroFailsWithoutFallback",
        "testActionEndedDuringHandshakeFailsWithServerCode",
        "testActionEndedDuringListeningFailsWithServerCode",
        "testOfficialHandshakeAndASRTransFramesEmitCaptions",
        "testCredentialsAreTrimmedBeforeSigning",
        "testSocketDiagnosticIsCapturedOnHandshakeFailure",
        "testSendsBinaryPCMAt40msCadence",
        "testIdlePingEveryFiveSeconds",
        "testFinishSendsEndMessageAndCloses",
        "testASRAndTransFramesEmitCaptionsWithMatchingSegIdentity",
        "testTTSFramesProduceNoCaptionOrEvents",
        "testCompletionMarkerDoesNotProduceEmptyFinal",
        "testTransportErrorReconnectsWithNewSignedURLAndUUID",
        "testErrorsAndDiagnosticsNeverContainSecretsOrFullQuery",
        "FakeXunfeiV2SocketFactory",
        "ManualXunfeiV2Sleeper",
        "socket.pingCount",
        "XunfeiV2WireRequest.endMessage",
        "reconnecting(attempt: 1)",
        "uuid=uuid-first",
        "uuid=uuid-second",
    ))
    and all(token in doubles for token in (
        "final class FakeXunfeiV2Socket: XunfeiV2Socket",
        "func sendPing() async throws",
        "var pingCount: Int",
        "var connectionDiagnostic: String?",
        "func setConnectionDiagnostic",
        "_pingCount += 1",
        "final class FakeXunfeiV2SocketFactory",
        "final class ManualXunfeiV2Sleeper",
        "final class RecordingXunfeiV2Sleeper",
        "final class FakeXunfeiV2Clock",
        "final class SequentialXunfeiV2UUIDProvider",
        "final class XunfeiV2EventRecorder",
        "func makeXunfeiV2AudioChunk",
    )),
)

live_tests = read(ROOT / "JingYiTests/XunfeiV2LiveSmokeTests.swift")
check(
    "XunfeiV2LiveSmokeTests gated by env vars (XCTSkip when absent), asserts asr + trans frames, no secrets/query logs",
    all(token in live_tests for token in (
        "testLiveShortEnglishAudioReceivesASRAndTransFrames",
        "XUNFEI_V2_APP_ID",
        "XUNFEI_V2_API_KEY",
        "XUNFEI_V2_API_SECRET",
        "XUNFEI_V2_TEST_PCM_PATH",
        "throw XCTSkip(",
        "XunfeiV2TranslationEngine(configuration:",
        "receivedASRFrameCount",
        "receivedTransFrameCount",
        "extra_func.trans.code == 0",
        "XCTAssertGreaterThanOrEqual(engine.receivedTransFrameCount, 1",
        "不切换方案",
        "rawAppId",
        "rawApiKey",
        "rawApiSecret",
        "trimmingCharacters(in: .whitespacesAndNewlines)",
        "credentials rawAppIdLen=",
        "runSameHostHTTPPreflight",
        "preflight=",
        "lastSocketDiagnostic",
        "socket=",
        "handshakeMessages=",
        "ignoredHandshake=",
        "URLSession(configuration: configuration)",
        "rawUpgrade=",
        "runRawWebSocketUpgradeProbe",
        "blockingRawWebSocketUpgradeProbe",
        "Sec-WebSocket-Key",
        "rawProbeStatusLabel",
        "NWConnection",
        "import Network",
    ))
    and "XUNFEI_V2_APP_ID" in live_tests
    and "absoluteString" not in live_tests
    and "test-api-key" not in live_tests
    and "test-api-secret" not in live_tests,
)

# ---------------------------------------------------------------- 7. test counts
total_test_methods = 0
for path in swift_files:
    if path.relative_to(ROOT).parts[0] == "JingYiTests":
        total_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check("total Swift test method count includes V2 tests", total_test_methods >= 450, f"count={total_test_methods}")

# ---------------------------------------------------------------- result
print(f"\n{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {total_test_methods}, Swift files: {len(swift_files)})")
if FAIL:
    print("FAILED CHECKS:")
    for item in FAIL:
        print(f"  - {item}")
    sys.exit(1)
print("ALL XUNFEI V2 ADAPTER STATIC CHECKS PASSED (static only; Xcode build / XCTest / real Xunfei NOT run)")
