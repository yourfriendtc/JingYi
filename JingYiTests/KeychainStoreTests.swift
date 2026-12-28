import XCTest
@testable import JingYi

final class KeychainStoreTests: XCTestCase {
    private func makeStore() -> (KeychainStore, FakeKeychainBackend) {
        let backend = FakeKeychainBackend()
        return (KeychainStore(backend: backend), backend)
    }

    func testServiceAndAccountsMatchSpec() {
        XCTAssertEqual(KeychainStore.service, "com.jingyi.ipad")
        XCTAssertEqual(KeychainAccount.allCases.map { $0.rawValue }, [
            "xunfei.appId",
            "xunfei.apiKey",
            "xunfei.apiSecret",
            "llm.apiKey"
        ])
    }

    func testSaveReadUpdateDeleteRoundTripWithFakeBackend() throws {
        let (store, backend) = makeStore()

        XCTAssertNil(try store.read(.xunfeiAppId))
        try store.save("app-1", for: .xunfeiAppId)
        XCTAssertEqual(try store.read(.xunfeiAppId), "app-1")

        try store.save("app-2", for: .xunfeiAppId)
        XCTAssertEqual(try store.read(.xunfeiAppId), "app-2")
        XCTAssertEqual(backend.value(account: "xunfei.appId"), "app-2")

        try store.delete(.xunfeiAppId)
        XCTAssertNil(try store.read(.xunfeiAppId))
        XCTAssertTrue(backend.recordedWriteCalls.allSatisfy { $0.service == "com.jingyi.ipad" })
        XCTAssertTrue(backend.recordedReadCalls.allSatisfy { $0.service == "com.jingyi.ipad" })
    }

    func testReadNotFoundReturnsNilAndOtherErrorThrows() throws {
        let (store, backend) = makeStore()
        XCTAssertNil(try store.read(.llmAPIKey))

        backend.readError = KeychainError.unexpectedStatus(-25300)
        XCTAssertThrowsError(try store.read(.llmAPIKey)) { error in
            XCTAssertEqual(error as? KeychainError, .unexpectedStatus(-25300))
        }
    }

    func testDeleteNotFoundIsSuccessAndDeleteAllRemovesFourAccounts() throws {
        let (store, backend) = makeStore()
        XCTAssertNoThrow(try store.delete(.llmAPIKey))

        try store.save("a", for: .xunfeiAppId)
        try store.save("b", for: .xunfeiAPIKey)
        try store.save("c", for: .xunfeiAPISecret)
        try store.save("d", for: .llmAPIKey)
        XCTAssertEqual(backend.storedCount, 4)

        try store.deleteAll()
        XCTAssertEqual(backend.storedCount, 0)
        for account in KeychainAccount.allCases {
            XCTAssertNil(try store.read(account))
        }
    }

    func testHasAnyCredentialsAndResidualDetection() throws {
        let (store, _) = makeStore()
        XCTAssertFalse(try store.hasAnyCredentials())

        try store.save("   ", for: .xunfeiAPIKey)
        XCTAssertFalse(try store.hasAnyCredentials())

        try store.save("value", for: .llmAPIKey)
        XCTAssertTrue(try store.hasAnyCredentials())
    }

    func testLoadSaveXunfeiCredentialsAndLLMKey() throws {
        let (store, _) = makeStore()
        let emptyKey = ""
        let partial = XunfeiCredentials(appId: "app", apiKey: emptyKey, apiSecret: "secret")
        XCTAssertFalse(partial.isComplete)
        XCTAssertNil(try store.loadXunfeiCredentials())

        let appId = "app-id"
        let dummyAPIKey = "key-value"
        let apiSecret = "secret-value"
        let credentials = XunfeiCredentials(appId: appId, apiKey: dummyAPIKey, apiSecret: apiSecret)
        XCTAssertTrue(credentials.isComplete)
        try store.saveXunfeiCredentials(credentials)
        XCTAssertEqual(try store.loadXunfeiCredentials(), credentials)

        try store.saveLLMAPIKey("llm-key-value")
        XCTAssertEqual(try store.loadLLMAPIKey(), "llm-key-value")
    }

    func testErrorDescriptionDoesNotContainSecretValue() throws {
        let (store, backend) = makeStore()
        let secret = "dummy-secret-value-for-test"
        backend.writeError = KeychainError.unexpectedStatus(-34018)
        XCTAssertThrowsError(try store.save(secret, for: .xunfeiAPISecret)) { error in
            let description = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertFalse(description.contains(secret))
            XCTAssertTrue(description.contains("-34018"))
        }
    }

    func testWriteAndDeleteErrorsPropagate() throws {
        let (store, backend) = makeStore()
        backend.writeError = KeychainError.unexpectedStatus(-1)
        XCTAssertThrowsError(try store.save("v", for: .llmAPIKey))

        backend.writeError = nil
        try store.save("v", for: .llmAPIKey)
        backend.deleteError = KeychainError.unexpectedStatus(-2)
        XCTAssertThrowsError(try store.delete(.llmAPIKey))
    }
}
