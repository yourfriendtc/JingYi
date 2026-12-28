import XCTest
@testable import JingYi

final class XunfeiV2AuthTests: XCTestCase {

    private let dummyAppId = "test-app-id"
    private let dummyAccessKeyId = "test-access-key-id"
    private let dummySecret = "test-api-secret"
    private let dummyUUID = "00000000-0000-0000-0000-000000000000"
    private let dummyUTC = "2026-01-02T03:04:05+0000"

    private let expectedCanonical = "accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000"
    private let expectedSignature = "XzpqXhhIaSjPRJz30xAxhPBHe5A="
    private let expectedSignedURL = "wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si?accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D"

    private func dummyParams() -> XunfeiV2AuthParams {
        XunfeiV2AuthParams.defaultParams(
            appId: dummyAppId,
            accessKeyId: dummyAccessKeyId,
            uuid: dummyUUID,
            utc: dummyUTC
        )
    }

    private func fixedDate() -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 2026
        components.month = 1
        components.day = 2
        components.hour = 3
        components.minute = 4
        components.second = 5
        return components.date ?? Date(timeIntervalSince1970: 0)
    }

    func testDummyVectorCanonicalQueryOrderAndEncoding() {
        let params = dummyParams()
        XCTAssertEqual(XunfeiV2Auth.canonicalQuery(for: params), expectedCanonical)
        XCTAssertEqual(XunfeiV2Auth.percentEncode("a+b c/中文"), "a%2Bb%20c%2F%E4%B8%AD%E6%96%87")
        XCTAssertEqual(
            XunfeiV2Auth.queryItems(for: params).map { $0.name },
            ["accessKeyId", "appId", "codec", "lang", "samplerate", "target_lang", "trans_type", "use_tts", "utc", "uuid"]
        )
    }

    func testDummyVectorSignatureAndSignedURL() throws {
        let params = dummyParams()
        XCTAssertEqual(
            XunfeiV2Auth.signature(canonicalQuery: expectedCanonical, apiSecret: dummySecret),
            expectedSignature
        )

        let url = try XunfeiV2Auth.signedURL(params: params, apiSecret: dummySecret)
        XCTAssertEqual(url.absoluteString, expectedSignedURL)
        XCTAssertTrue(url.absoluteString.contains("&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D"))
        XCTAssertFalse(url.absoluteString.contains("signature=XzpqXhhIaSjPRJz30xAxhPBHe5A="))
        XCTAssertFalse(url.absoluteString.contains("+0000"))
        XCTAssertTrue(url.absoluteString.contains("utc=2026-01-02T03%3A04%3A05%2B0000"))
    }

    func testDefaultsMatchConfirmedParams() {
        let params = dummyParams()
        XCTAssertEqual(params.lang, "en")
        XCTAssertEqual(params.targetLang, "cn")
        XCTAssertEqual(params.codec, "pcm")
        XCTAssertEqual(params.sampleRate, 16_000)
        XCTAssertEqual(params.transType, "normal")
        XCTAssertFalse(params.useTTS)
        XCTAssertNil(params.transStrategy)

        let names = XunfeiV2Auth.queryItems(for: params).map { $0.name }
        XCTAssertFalse(names.contains("trans_strategy"))
        XCTAssertFalse(names.contains("audio_encode"))

        let canonical = XunfeiV2Auth.canonicalQuery(for: params)
        XCTAssertTrue(canonical.contains("lang=en"))
        XCTAssertTrue(canonical.contains("target_lang=cn"))
        XCTAssertTrue(canonical.contains("codec=pcm"))
        XCTAssertTrue(canonical.contains("samplerate=16000"))
        XCTAssertTrue(canonical.contains("trans_type=normal"))
        XCTAssertTrue(canonical.contains("use_tts=false"))
    }

    func testEmptyParamsFilteredAndTransStrategyOmitted() {
        let params = XunfeiV2AuthParams(
            appId: "  ",
            accessKeyId: dummyAccessKeyId,
            uuid: "u-1",
            utc: dummyUTC,
            lang: "en",
            targetLang: "   ",
            codec: "",
            sampleRate: 16_000,
            transType: "normal",
            useTTS: false,
            transStrategy: "  "
        )
        let names = XunfeiV2Auth.queryItems(for: params).map { $0.name }
        XCTAssertFalse(names.contains("appId"))
        XCTAssertFalse(names.contains("target_lang"))
        XCTAssertFalse(names.contains("codec"))
        XCTAssertFalse(names.contains("trans_strategy"))

        let canonical = XunfeiV2Auth.canonicalQuery(for: params)
        XCTAssertFalse(canonical.contains("appId="))
        XCTAssertFalse(canonical.contains("target_lang="))
        XCTAssertFalse(canonical.contains("codec="))
        XCTAssertFalse(canonical.contains("trans_strategy="))
    }

    func testUTCFormatUsesPlusZeroZeroZeroZero() {
        XCTAssertEqual(XunfeiV2Auth.utcString(fixedDate()), "2026-01-02T03:04:05+0000")
    }

    func testSignedURLUsesDistinctUUIDAndUTCValues() throws {
        let first = XunfeiV2AuthParams.defaultParams(
            appId: dummyAppId,
            accessKeyId: dummyAccessKeyId,
            uuid: "uuid-one",
            utc: "2026-01-02T03:04:05+0000"
        )
        let second = XunfeiV2AuthParams.defaultParams(
            appId: dummyAppId,
            accessKeyId: dummyAccessKeyId,
            uuid: "uuid-two",
            utc: "2026-01-02T03:04:06+0000"
        )
        let firstURL = try XunfeiV2Auth.signedURL(params: first, apiSecret: dummySecret)
        let secondURL = try XunfeiV2Auth.signedURL(params: second, apiSecret: dummySecret)

        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertTrue(firstURL.absoluteString.contains("uuid=uuid-one"))
        XCTAssertTrue(secondURL.absoluteString.contains("uuid=uuid-two"))
        XCTAssertTrue(firstURL.absoluteString.contains("utc=2026-01-02T03%3A04%3A05%2B0000"))
        XCTAssertTrue(secondURL.absoluteString.contains("utc=2026-01-02T03%3A04%3A06%2B0000"))
    }

    func testInvalidEndpointAndSchemeRejected() {
        let params = dummyParams()

        XCTAssertThrowsError(
            try XunfeiV2Auth.signedURL(
                endpoint: URL(string: "https://office-api-ast-dx.iflyaisol.com/ast/communicate/si"),
                params: params,
                apiSecret: dummySecret
            )
        ) { error in
            XCTAssertEqual(error as? XunfeiV2AuthError, .unsupportedScheme("https"))
        }

        XCTAssertThrowsError(
            try XunfeiV2Auth.signedURL(
                endpoint: URL(string: "wss://office-api-ast-dx.iflyaisol.com/"),
                params: params,
                apiSecret: dummySecret
            )
        ) { error in
            XCTAssertEqual(error as? XunfeiV2AuthError, .missingPath)
        }

        XCTAssertThrowsError(
            try XunfeiV2Auth.signedURL(
                endpoint: URL(string: "http://office-api-ast-dx.iflyaisol.com/ast/communicate/si"),
                params: params,
                apiSecret: dummySecret
            )
        ) { error in
            XCTAssertEqual(error as? XunfeiV2AuthError, .unsupportedScheme("http"))
        }
    }

    func testRedactedDescriptionHidesKeysAndQuery() throws {
        let signed = try XunfeiV2Auth.signedURL(params: dummyParams(), apiSecret: dummySecret)
        let description = XunfeiV2Auth.redactedURLDescription(endpoint: signed)

        XCTAssertTrue(description.contains("wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"))
        XCTAssertTrue(description.contains("（参数已脱敏）"))
        XCTAssertFalse(description.contains(dummyAccessKeyId))
        XCTAssertFalse(description.contains(dummySecret))
        XCTAssertFalse(description.contains(dummyUUID))
        XCTAssertFalse(description.contains("signature="))
        XCTAssertFalse(description.contains("accessKeyId="))
        XCTAssertFalse(description.contains("utc="))

        let defaultDescription = XunfeiV2Auth.redactedURLDescription()
        XCTAssertTrue(defaultDescription.contains("wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"))
        XCTAssertFalse(defaultDescription.contains("?"))
    }
}
