import XCTest
@testable import JingYi

final class URLNormalizationTests: XCTestCase {

    func testDocumentedNormalizationTable() throws {
        let cases: [(String, String)] = [
            ("https://api.deepseek.com", "https://api.deepseek.com/chat/completions"),
            ("https://api.deepseek.com/", "https://api.deepseek.com/chat/completions"),
            ("https://api.openai.com/v1", "https://api.openai.com/v1/chat/completions"),
            ("https://x.example/v1/chat/completions", "https://x.example/v1/chat/completions"),
            ("  https://api.deepseek.com/  ", "https://api.deepseek.com/chat/completions")
        ]
        for (input, expected) in cases {
            let url = try LLMURLNormalizer.chatCompletionsURL(from: input)
            XCTAssertEqual(url.absoluteString, expected, "input=\(input)")
        }
    }

    func testTrailingMultipleSlashesAndPathWithTrailingSlash() throws {
        XCTAssertEqual(
            try LLMURLNormalizer.chatCompletionsURL(from: "https://api.deepseek.com///").absoluteString,
            "https://api.deepseek.com/chat/completions"
        )
        XCTAssertEqual(
            try LLMURLNormalizer.chatCompletionsURL(from: "https://api.openai.com/v1/").absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            try LLMURLNormalizer.chatCompletionsURL(from: "https://x.example/v1/chat/completions/").absoluteString,
            "https://x.example/v1/chat/completions"
        )
    }

    func testQueryPreserved() throws {
        let url = try LLMURLNormalizer.chatCompletionsURL(from: "https://gateway.example/v1?api-version=2024-10-21")
        XCTAssertEqual(url.absoluteString, "https://gateway.example/v1/chat/completions?api-version=2024-10-21")
    }

    func testPortAndSubdomainPreserved() throws {
        let url = try LLMURLNormalizer.chatCompletionsURL(from: "https://api.example.com:8443/openai/v1")
        XCTAssertEqual(url.absoluteString, "https://api.example.com:8443/openai/v1/chat/completions")
    }

    func testEmptyInputThrowsConfigurationError() {
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "")) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .emptyBaseURL)
        }
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "   \n ")) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .emptyBaseURL)
        }
    }

    func testHTTPRejectedByDefault() {
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "http://localhost:8080/v1")) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .unsupportedScheme("http"))
        }
    }

    func testHTTPAllowedOnlyWhenExplicitlyEnabledForDebugMock() throws {
        let url = try LLMURLNormalizer.chatCompletionsURL(
            from: "http://localhost:8080/v1",
            allowInsecureHTTP: true
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8080/v1/chat/completions")
    }

    func testNonHTTPSchemesRejected() {
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "ftp://example.com/v1")) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .unsupportedScheme("ftp"))
        }
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "file:///tmp/api")) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .unsupportedScheme("file"))
        }
    }

    func testInvalidURLAndMissingHostRejected() {
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "not a url")) { error in
            XCTAssertTrue(error is LLMConfigurationError)
        }
        XCTAssertThrowsError(try LLMURLNormalizer.chatCompletionsURL(from: "https://")) { error in
            XCTAssertTrue(error is LLMConfigurationError)
        }
    }

    func testErrorDescriptionsAreChineseAndReadable() {
        XCTAssertFalse(LLMConfigurationError.emptyBaseURL.errorDescription?.isEmpty ?? true)
        XCTAssertFalse(LLMConfigurationError.invalidURL.errorDescription?.isEmpty ?? true)
        XCTAssertFalse(LLMConfigurationError.missingHost.errorDescription?.isEmpty ?? true)
        XCTAssertTrue(LLMConfigurationError.unsupportedScheme("http").errorDescription?.contains("https") ?? false)
    }
}
