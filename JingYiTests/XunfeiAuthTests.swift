import XCTest
@testable import JingYi

final class XunfeiAuthTests: XCTestCase {

    // Fixed dummy values only (never real credentials).
    private let dummyAPIKey = "test-api-key"
    private let dummySecret = "test-api-secret"
    private let fixedDate = Date(timeIntervalSince1970: 1639366643) // Mon, 13 Dec 2021 03:37:23 GMT
    private let zeroPaddedDate = Date(timeIntervalSince1970: 1638675443) // Sun, 05 Dec 2021 03:37:23 GMT

    // Expected values independently computed with Python hmac/hashlib/base64 (see spec compute_xunfei_expected.py).
    private let expectedSignature = "c03tsIoiNlH0ygKlqzqS04g9NEvQRNSSlu2XsUGFP8I="
    private let expectedAuthorization = "YXBpX2tleT0idGVzdC1hcGkta2V5IiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig=="
    private let expectedZeroPaddedSignature = "CO/Mrux9gh5vHgqXfBZsSMX1IGm8pPOmuPXuKTKcqg0="
    private let expectedCustomPathSignature = "fZDe6SBkO2c8IihrgfSgZxGHd55r3meVfEEWziAsQmU="

    // Raw URL vectors independently computed with Python (compute_rework_vectors.py -> vectors.json).
    private let expectedDummyRawURL = "wss://ws-api.xf-yun.com/v1/private/simult_interpretation?authorization=YXBpX2tleT0idGVzdC1hcGkta2V5IiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig%3D%3D&date=Mon%2C%2013%20Dec%202021%2003%3A37%3A23%20GMT&host=ws-api.xf-yun.com&serviceId=simult_interpretation"
    // Dummy credential containing "~" makes base64(authorizationOrigin) contain "+" (no real key material).
    private let dummyWithPlusKey = "test-key~"
    private let expectedPlusAuthorization = "YXBpX2tleT0idGVzdC1rZXl+IiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig=="
    private let expectedPlusRawURL = "wss://ws-api.xf-yun.com/v1/private/simult_interpretation?authorization=YXBpX2tleT0idGVzdC1rZXl%2BIiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig%3D%3D&date=Mon%2C%2013%20Dec%202021%2003%3A37%3A23%20GMT&host=ws-api.xf-yun.com&serviceId=simult_interpretation"

    private var expectedSignatureOrigin: String {
        "host: ws-api.xf-yun.com\ndate: Mon, 13 Dec 2021 03:37:23 GMT\nGET /v1/private/simult_interpretation HTTP/1.1"
    }

    // MARK: - RFC1123 date

    func testRFC1123DateFixedValue() {
        XCTAssertEqual(XunfeiAuth.rfc1123Date(fixedDate), "Mon, 13 Dec 2021 03:37:23 GMT")
    }

    func testRFC1123DateZeroPadsSingleDigitDay() {
        XCTAssertEqual(XunfeiAuth.rfc1123Date(zeroPaddedDate), "Sun, 05 Dec 2021 03:37:23 GMT")
    }

    func testRFC1123DateUsesUTC() {
        // 2021-12-13 11:37:23 +08:00 == 03:37:23 UTC
        let chinaTime = ISO8601DateFormatter().date(from: "2021-12-13T11:37:23+08:00")!
        XCTAssertEqual(XunfeiAuth.rfc1123Date(chinaTime), "Mon, 13 Dec 2021 03:37:23 GMT")
    }

    // MARK: - Signature origin / signature / authorization

    func testRequestLine() {
        XCTAssertEqual(
            XunfeiAuth.requestLine(path: "/v1/private/simult_interpretation"),
            "GET /v1/private/simult_interpretation HTTP/1.1"
        )
    }

    func testSignatureOriginMatchesSpec() {
        let date = XunfeiAuth.rfc1123Date(fixedDate)
        let origin = XunfeiAuth.signatureOrigin(
            host: "ws-api.xf-yun.com",
            date: date,
            requestLine: XunfeiAuth.requestLine(path: "/v1/private/simult_interpretation")
        )
        XCTAssertEqual(origin, expectedSignatureOrigin)
    }

    func testSignatureMatchesIndependentDummyVector() {
        let signature = XunfeiAuth.signature(apiSecret: dummySecret, signatureOrigin: expectedSignatureOrigin)
        XCTAssertEqual(signature, expectedSignature)
    }

    func testAuthorizationOriginAndBase64() {
        let authOrigin = XunfeiAuth.authorizationOrigin(apiKey: dummyAPIKey, signature: expectedSignature)
        XCTAssertEqual(
            authOrigin,
            "api_key=\"test-api-key\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(expectedSignature)\""
        )
        let authorization = XunfeiAuth.authorization(
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            host: "ws-api.xf-yun.com",
            path: "/v1/private/simult_interpretation",
            date: fixedDate
        )
        XCTAssertEqual(authorization, expectedAuthorization)
        let decoded = String(data: Data(base64Encoded: authorization) ?? Data(), encoding: .utf8)
        XCTAssertEqual(decoded, authOrigin)
    }

    func testZeroPaddedDateSignatureMatchesIndependentVector() {
        let origin = XunfeiAuth.signatureOrigin(
            host: "ws-api.xf-yun.com",
            date: XunfeiAuth.rfc1123Date(zeroPaddedDate),
            requestLine: XunfeiAuth.requestLine(path: "/v1/private/simult_interpretation")
        )
        let signature = XunfeiAuth.signature(apiSecret: dummySecret, signatureOrigin: origin)
        XCTAssertEqual(signature, expectedZeroPaddedSignature)
    }

    func testDifferentPathOrDateChangesSignature() {
        let otherPathOrigin = XunfeiAuth.signatureOrigin(
            host: "ws-api.xf-yun.com",
            date: XunfeiAuth.rfc1123Date(zeroPaddedDate),
            requestLine: XunfeiAuth.requestLine(path: "/v1/private/other")
        )
        let otherPathSignature = XunfeiAuth.signature(apiSecret: dummySecret, signatureOrigin: otherPathOrigin)
        XCTAssertEqual(otherPathSignature, expectedCustomPathSignature)
        XCTAssertNotEqual(otherPathSignature, expectedSignature)

        let otherDateOrigin = XunfeiAuth.signatureOrigin(
            host: "ws-api.xf-yun.com",
            date: XunfeiAuth.rfc1123Date(fixedDate.addingTimeInterval(1)),
            requestLine: XunfeiAuth.requestLine(path: "/v1/private/simult_interpretation")
        )
        let otherDateSignature = XunfeiAuth.signature(apiSecret: dummySecret, signatureOrigin: otherDateOrigin)
        XCTAssertNotEqual(otherDateSignature, expectedSignature)
    }

    func testDifferentSecretChangesSignature() {
        let signature = XunfeiAuth.signature(apiSecret: "another-secret", signatureOrigin: expectedSignatureOrigin)
        XCTAssertNotEqual(signature, expectedSignature)
    }

    // MARK: - Signed URL

    func testSignedURLContainsExpectedQueryItemsAndEncoding() throws {
        let url = try XunfeiAuth.signedURL(
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            date: fixedDate
        )
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "ws-api.xf-yun.com")
        XCTAssertEqual(url.path, "/v1/private/simult_interpretation")

        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        let map = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(map["authorization"], expectedAuthorization)
        XCTAssertEqual(map["date"], "Mon, 13 Dec 2021 03:37:23 GMT")
        XCTAssertEqual(map["host"], "ws-api.xf-yun.com")
        XCTAssertEqual(map["serviceId"], "simult_interpretation")

        let decodedAuth = String(data: Data(base64Encoded: map["authorization"] ?? "") ?? Data(), encoding: .utf8)
        let expectedAuthOrigin = XunfeiAuth.authorizationOrigin(apiKey: dummyAPIKey, signature: expectedSignature)
        XCTAssertEqual(decodedAuth, expectedAuthOrigin)
        XCTAssertTrue(expectedAuthOrigin.hasPrefix("api_key=\"test-api-key\""))
        XCTAssertTrue(expectedAuthOrigin.hasSuffix("signature=\"\(expectedSignature)\""))
    }

    func testSignedURLRawStringMatchesDummyVector() throws {
        let url = try XunfeiAuth.signedURL(
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            date: fixedDate
        )
        XCTAssertEqual(url.absoluteString, expectedDummyRawURL)
    }

    func testSignedURLPercentEncodesPlusAs2BInRawURL() throws {
        // Dummy 凭证生成的 authorization base64 本身含 "+"（无真实密钥）。
        let url = try XunfeiAuth.signedURL(
            apiKey: dummyWithPlusKey,
            apiSecret: dummySecret,
            date: fixedDate
        )
        let raw = url.absoluteString
        let query = raw.components(separatedBy: "?").last ?? ""

        XCTAssertTrue(expectedPlusAuthorization.contains("+"))
        XCTAssertTrue(raw.contains("%2B"), "query 中的 + 必须编码为 %2B")
        XCTAssertFalse(query.contains("+"), "原始 URL 的 query 中不得出现未编码的 +")
        XCTAssertEqual(raw, expectedPlusRawURL, "原始 URL 必须与 Python 独立计算的向量一致")

        // URLComponents 解码后应还原出含 "+" 的 authorization。
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let authValue = components.queryItems?.first(where: { $0.name == "authorization" })?.value
        XCTAssertEqual(authValue, expectedPlusAuthorization)
        XCTAssertTrue(authValue?.contains("+") ?? false)
    }

    func testPercentEncodeQueryComponentEncodesPlusAndReservedCharacters() {
        XCTAssertEqual(XunfeiAuth.percentEncodeQueryComponent("a+b/c=d e"), "a%2Bb%2Fc%3Dd%20e")
        XCTAssertEqual(XunfeiAuth.percentEncodeQueryComponent("AZaz09-._~"), "AZaz09-._~")
        XCTAssertEqual(
            XunfeiAuth.percentEncodeQueryComponent("Mon, 13 Dec 2021 03:37:23 GMT"),
            "Mon%2C%2013%20Dec%202021%2003%3A37%3A23%20GMT"
        )
        XCTAssertEqual(XunfeiAuth.percentEncodeQueryComponent("中"), "%E4%B8%AD")
    }

    func testSignedURLUsesEndpointPathInSignature() throws {
        let endpoint = try XCTUnwrap(URL(string: "wss://ws-api.xf-yun.com/v1/private/other"))
        let url = try XunfeiAuth.signedURL(
            endpoint: endpoint,
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            date: zeroPaddedDate
        )
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        let auth = items.first(where: { $0.name == "authorization" })?.value ?? ""
        let decoded = String(data: Data(base64Encoded: auth) ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(decoded.contains("signature=\"\(expectedCustomPathSignature)\""))
        XCTAssertEqual(components.path, "/v1/private/other")
    }

    func testSignedURLPreservesExistingQueryAndReplacesManagedItems() throws {
        let endpoint = try XCTUnwrap(URL(string: "wss://ws-api.xf-yun.com/v1/private/simult_interpretation?foo=bar&authorization=stale"))
        let url = try XunfeiAuth.signedURL(
            endpoint: endpoint,
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            date: fixedDate
        )
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        XCTAssertEqual(items.filter { $0.name == "authorization" }.count, 1)
        XCTAssertEqual(items.first(where: { $0.name == "foo" })?.value, "bar")
        XCTAssertEqual(items.first(where: { $0.name == "authorization" })?.value, expectedAuthorization)
        XCTAssertEqual(items.first(where: { $0.name == "serviceId" })?.value, "simult_interpretation")
    }

    func testSignedURLCustomServiceId() throws {
        let url = try XunfeiAuth.signedURL(
            apiKey: dummyAPIKey,
            apiSecret: dummySecret,
            date: fixedDate,
            serviceId: "custom_service"
        )
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "serviceId" })?.value, "custom_service")
    }

    // MARK: - Invalid endpoints

    func testSignedURLRejectsNonWebSocketScheme() {
        let cases: [(String, String)] = [
            ("https://ws-api.xf-yun.com/v1/private/simult_interpretation", "https"),
            ("http://ws-api.xf-yun.com/v1/private/simult_interpretation", "http")
        ]
        for (string, scheme) in cases {
            let endpoint = URL(string: string)!
            XCTAssertThrowsError(
                try XunfeiAuth.signedURL(endpoint: endpoint, apiKey: dummyAPIKey, apiSecret: dummySecret, date: fixedDate)
            ) { error in
                XCTAssertEqual(error as? XunfeiAuthError, .unsupportedScheme(scheme))
            }
        }
    }

    func testSignedURLRejectsMissingPath() {
        let endpoint = URL(string: "wss://ws-api.xf-yun.com")!
        XCTAssertThrowsError(
            try XunfeiAuth.signedURL(endpoint: endpoint, apiKey: dummyAPIKey, apiSecret: dummySecret, date: fixedDate)
        ) { error in
            XCTAssertEqual(error as? XunfeiAuthError, .missingPath)
        }
    }

    func testDefaultEndpointConstantsMatchDocsPendingVerification() {
        // 规格文档值；真实控制台文档待 M2 验证
        XCTAssertEqual(XunfeiAuth.endpointURLString, "wss://ws-api.xf-yun.com/v1/private/simult_interpretation")
        XCTAssertEqual(XunfeiAuth.serviceId, "simult_interpretation")
    }
}
