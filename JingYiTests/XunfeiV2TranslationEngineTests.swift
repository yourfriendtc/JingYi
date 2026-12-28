import XCTest
@testable import JingYi

@MainActor
final class XunfeiV2TranslationEngineTests: XCTestCase {

    private let dummyAPIKey = "test-api-key"

    private func makeConfiguration() -> XunfeiV2EngineConfiguration {
        XunfeiV2EngineConfiguration(
            appId: "test-app-id",
            apiKey: dummyAPIKey,
            apiSecret: "test-api-secret",
            handshakeTimeout: 10,
            finishTimeout: 0
        )
    }

    private func makeEngine(
        factory: FakeXunfeiV2SocketFactory,
        uuidProvider: @escaping () -> String = { "test-uuid" },
        clock: FakeXunfeiV2Clock = FakeXunfeiV2Clock(),
        audioSleeper: RecordingXunfeiV2Sleeper = RecordingXunfeiV2Sleeper(),
        pingSleeper: ManualXunfeiV2Sleeper = ManualXunfeiV2Sleeper(),
        reconnectSleeper: RecordingXunfeiV2Sleeper = RecordingXunfeiV2Sleeper()
    ) -> XunfeiV2TranslationEngine {
        XunfeiV2TranslationEngine(
            configuration: makeConfiguration(),
            socketFactory: { _ in factory.makeSocket() },
            uuidProvider: uuidProvider,
            now: { clock.now },
            audioSleep: { await audioSleeper.sleep($0) },
            pingSleep: { await pingSleeper.sleep($0) },
            reconnectSleep: { await reconnectSleeper.sleep($0) },
            finishSleep: { _ in },
            jitterProvider: { 0 }
        )
    }

    private func startCollector(
        _ engine: XunfeiV2TranslationEngine
    ) -> (recorder: XunfeiV2EventRecorder, task: Task<Void, Never>) {
        let recorder = XunfeiV2EventRecorder()
        let task = Task {
            for await event in engine.events {
                recorder.append(event)
            }
        }
        return (recorder, task)
    }

    func testConnectHandshakeTransCodeZeroEmitsListening() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.listening) }

        XCTAssertEqual(factory.createdCount, 1)
        XCTAssertEqual(socket.connectedURLs.count, 1)
        let url = try XCTUnwrap(socket.connectedURLs.first)
        let string = url.absoluteString
        XCTAssertTrue(string.hasPrefix("wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si?"))
        XCTAssertTrue(string.contains("uuid=test-uuid"))
        XCTAssertTrue(string.contains("lang=en"))
        XCTAssertTrue(string.contains("target_lang=cn"))
        XCTAssertTrue(string.contains("codec=pcm"))
        XCTAssertTrue(string.contains("samplerate=16000"))
        XCTAssertTrue(string.contains("trans_type=normal"))
        XCTAssertTrue(string.contains("use_tts=false"))
        XCTAssertTrue(string.contains("signature="))
        XCTAssertFalse(string.contains("trans_strategy"))
        XCTAssertFalse(string.contains("audio_encode"))
        XCTAssertTrue(recorder.states.contains(.connecting))
        XCTAssertTrue(socket.sentBinaries.isEmpty)
        XCTAssertTrue(socket.sentTexts.isEmpty)

        await engine.disconnect()
    }

    func testConnectTransCodeNonZeroFailsWithoutFallback() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStartedTransError)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        do {
            try await engine.connect()
            XCTFail("trans code 非 0 应失败")
        } catch let error as XunfeiV2EngineError {
            XCTAssertEqual(error, .transNotAvailable(code: 10101))
            XCTAssertEqual(error.userMessage, "同声传译服务不可用（code 10101）")
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        await waitUntilCondition {
            recorder.states.contains(.failed("同声传译服务不可用（code 10101）"))
        }
        XCTAssertEqual(factory.createdCount, 1)
        XCTAssertTrue(socket.sentTexts.isEmpty)
        XCTAssertTrue(socket.sentBinaries.isEmpty)
        XCTAssertGreaterThanOrEqual(socket.cancelCount, 1)
    }

    func testActionEndedDuringHandshakeFailsWithServerCode() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionEndedTransUnavailable)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        do {
            try await engine.connect()
            XCTFail("异常首帧 action=end 应失败")
        } catch let error as XunfeiV2EngineError {
            XCTAssertEqual(error, .serverError(code: "35020"))
            XCTAssertEqual(error.userMessage, "同声传译服务返回错误（code 35020）")
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        await waitUntilCondition {
            recorder.states.contains(.failed("同声传译服务返回错误（code 35020）"))
        }
        XCTAssertNil(engine.lastTransportDiagnostic)
        XCTAssertEqual(factory.createdCount, 1)
        XCTAssertTrue(socket.sentTexts.isEmpty)
        XCTAssertTrue(socket.sentBinaries.isEmpty)
        XCTAssertGreaterThanOrEqual(socket.cancelCount, 1)
    }

    func testActionEndedDuringListeningFailsWithServerCode() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStartedOfficial)
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionEndedIdleTimeout)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition {
            recorder.states.contains(.failed("同声传译服务返回错误（code 37005）"))
        }
        XCTAssertEqual(factory.createdCount, 1, "服务端 action=end 不应触发重连或降级")
        XCTAssertNil(engine.lastTransportDiagnostic)

        await engine.disconnect()
    }

    func testOfficialHandshakeAndASRTransFramesEmitCaptions() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStartedOfficial)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrOfficialIntermediate)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transIntermediate)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrOfficialFinal)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transOfficialFinal)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition {
            socket.receiveCallCount >= 5 && recorder.captions.contains(where: { $0.isFinal })
        }
        XCTAssertEqual(engine.receivedASRFrameCount, 2)
        XCTAssertEqual(engine.receivedTransFrameCount, 2)

        let captions = recorder.captions
        let finals = captions.filter(\.isFinal)
        XCTAssertEqual(finals.count, 1)
        let final = try XCTUnwrap(finals.first)
        XCTAssertEqual(final.english, "What is mitosis?")
        XCTAssertEqual(final.chinese, "什么是有丝分裂？")
        XCTAssertEqual(Set(captions.map(\.id)).count, 1)

        await engine.disconnect()
    }

    func testCredentialsAreTrimmedBeforeSigning() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStartedOfficial)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let clock = FakeXunfeiV2Clock()
        let paddedAppId = "  test-app-id\n"
        let paddedAPIKey = "\ttest-api-key "
        let paddedAPISecret = " test-api-secret\n"
        let configuration = XunfeiV2EngineConfiguration(
            appId: paddedAppId,
            apiKey: paddedAPIKey,
            apiSecret: paddedAPISecret,
            handshakeTimeout: 10,
            finishTimeout: 0
        )
        let engine = XunfeiV2TranslationEngine(
            configuration: configuration,
            socketFactory: { _ in factory.makeSocket() },
            uuidProvider: { "test-uuid" },
            now: { clock.now },
            pingSleep: { await pingSleeper.sleep($0) },
            finishSleep: { _ in },
            jitterProvider: { 0 }
        )
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.listening) }
        let url = try XCTUnwrap(socket.connectedURLs.first)
        let expectedParams = XunfeiV2AuthParams.defaultParams(
            appId: "test-app-id",
            accessKeyId: "test-api-key",
            uuid: "test-uuid",
            utc: XunfeiV2Auth.utcString(clock.now),
            lang: "en",
            targetLang: "cn",
            codec: "pcm",
            sampleRate: 16_000,
            transType: "normal",
            useTTS: false,
            transStrategy: nil
        )
        let expectedURL = try XunfeiV2Auth.signedURL(
            params: expectedParams,
            apiSecret: "test-api-secret"
        )
        XCTAssertEqual(url, expectedURL)
        XCTAssertFalse(url.absoluteString.contains("%0A"))
        XCTAssertFalse(url.absoluteString.contains("%09"))
        XCTAssertFalse(url.absoluteString.contains("%20"))

        await engine.disconnect()
    }

    func testSocketDiagnosticIsCapturedOnHandshakeFailure() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.setConnectionDiagnostic("open=false,httpStatus=nil,closeCode=nil,complete=true,URLError(-1001)")
        socket.enqueueError(URLError(.timedOut))
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (_, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        do {
            try await engine.connect()
            XCTFail("应超时失败")
        } catch let error as XunfeiV2EngineError {
            XCTAssertEqual(error, .transport)
            XCTAssertEqual(engine.lastTransportDiagnostic, "URLError(-1001)")
            XCTAssertEqual(
                engine.lastSocketDiagnostic,
                "open=false,httpStatus=nil,closeCode=nil,complete=true,URLError(-1001)"
            )
            XCTAssertFalse(engine.lastSocketDiagnostic?.contains("?") ?? true)
            XCTAssertFalse(engine.lastSocketDiagnostic?.contains("signature") ?? true)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testSendsBinaryPCMAt40msCadence() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let audioSleeper = RecordingXunfeiV2Sleeper()
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(
            factory: factory,
            audioSleeper: audioSleeper,
            pingSleeper: pingSleeper
        )
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.listening) }

        let chunks = (0..<3).map { index in
            makeXunfeiV2AudioChunk(sequence: UInt64(index), fill: UInt8(index + 1))
        }
        for chunk in chunks {
            await engine.push(chunk)
        }

        await waitUntilCondition { socket.sentBinaries.count == 3 }
        XCTAssertEqual(socket.sentBinaries, chunks.map(\.pcm16kLE))
        XCTAssertTrue(socket.sentBinaries.allSatisfy { $0.count == 1280 })
        await waitUntilCondition { audioSleeper.calls.count >= 3 }
        XCTAssertTrue(audioSleeper.calls.prefix(3).allSatisfy { abs($0 - 0.04) < 0.0001 })
        XCTAssertTrue(socket.sentTexts.isEmpty)
        XCTAssertEqual(socket.pingCount, 0, "正常发送音频期间不应发 ping")

        await engine.disconnect()
    }

    func testIdlePingEveryFiveSeconds() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let clock = FakeXunfeiV2Clock()
        let audioSleeper = RecordingXunfeiV2Sleeper()
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(
            factory: factory,
            clock: clock,
            audioSleeper: audioSleeper,
            pingSleeper: pingSleeper
        )
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.listening) }
        await waitUntilCondition { pingSleeper.calls.count == 1 }
        XCTAssertEqual(pingSleeper.calls, [5.0])

        clock.advance(5.0)
        pingSleeper.releaseNext()
        await waitUntilCondition { socket.pingCount == 1 }
        await waitUntilCondition { pingSleeper.calls.count == 2 }

        clock.advance(4.0)
        pingSleeper.releaseNext()
        await waitUntilCondition { pingSleeper.calls.count == 3 }
        XCTAssertEqual(socket.pingCount, 1)

        clock.advance(1.0)
        pingSleeper.releaseNext()
        await waitUntilCondition { socket.pingCount == 2 }
        XCTAssertTrue(socket.sentTexts.isEmpty, "ping 应为 WebSocket 协议级 ping，不得发送业务 JSON 文本")

        await engine.disconnect()
    }

    func testFinishSendsEndMessageAndCloses() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.listening) }
        await engine.finish()

        XCTAssertTrue(socket.sentTexts.contains(XunfeiV2WireRequest.endMessage))
        XCTAssertEqual(socket.sentTexts, [XunfeiV2WireRequest.endMessage])
        XCTAssertEqual(socket.pingCount, 0)
        XCTAssertGreaterThanOrEqual(socket.cancelCount, 1)
        await waitUntilCondition { recorder.states.contains(.idle) }

        let endCount = socket.sentTexts.filter { $0 == XunfeiV2WireRequest.endMessage }.count
        await engine.finish()
        XCTAssertEqual(
            socket.sentTexts.filter { $0 == XunfeiV2WireRequest.endMessage }.count,
            endCount,
            "finish 应幂等"
        )
    }

    func testASRAndTransFramesEmitCaptionsWithMatchingSegIdentity() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrIntermediate)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transIntermediate)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrFinalNumeric)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transFinal)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrFinalNumeric)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transFinal)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition {
            socket.receiveCallCount >= 8 && recorder.captions.contains(where: { $0.isFinal })
        }
        XCTAssertEqual(engine.receivedASRFrameCount, 3)
        XCTAssertEqual(engine.receivedTransFrameCount, 3)

        let captions = recorder.captions
        let finals = captions.filter(\.isFinal)
        XCTAssertEqual(finals.count, 1)
        let final = try XCTUnwrap(finals.first)
        XCTAssertEqual(final.english, "What is mitosis?")
        XCTAssertEqual(final.chinese, "什么是有丝分裂？")
        XCTAssertTrue(captions.contains(where: { !$0.isFinal && $0.english == "What is" }))
        XCTAssertTrue(captions.contains(where: { !$0.isFinal && $0.chinese == "什么是" }))
        XCTAssertEqual(Set(captions.map(\.id)).count, 1, "同一 seg 的中间帧与最终帧必须共享 caption id")
        XCTAssertEqual(captions.first?.id, final.id)

        await engine.disconnect()
    }

    func testTTSFramesProduceNoCaptionOrEvents() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        socket.enqueueText(XunfeiV2SyntheticFixtures.ttsFrameWithInvalidAudio)
        socket.enqueueText(XunfeiV2SyntheticFixtures.unknownResType)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { socket.receiveCallCount >= 4 }
        XCTAssertTrue(recorder.captions.isEmpty)
        XCTAssertEqual(engine.receivedASRFrameCount, 0)
        XCTAssertEqual(engine.receivedTransFrameCount, 0)
        XCTAssertFalse(recorder.events.contains { event in
            if case .caption = event { return true }
            return false
        })

        await engine.disconnect()
    }

    func testCompletionMarkerDoesNotProduceEmptyFinal() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        socket.enqueueText(XunfeiV2SyntheticFixtures.asrFinalNumeric)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transFinal)
        socket.enqueueText(XunfeiV2SyntheticFixtures.transCompletionMarker)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.captions.contains(where: { $0.isFinal }) }
        await waitUntilCondition { socket.receiveCallCount >= 5 }

        let finals = recorder.captions.filter(\.isFinal)
        XCTAssertEqual(finals.count, 1)
        XCTAssertEqual(finals.first?.english, "What is mitosis?")
        XCTAssertEqual(finals.first?.chinese, "什么是有丝分裂？")
        XCTAssertEqual(engine.receivedTransFrameCount, 1, "完成标记不计入 trans 帧计数")

        await engine.disconnect()
    }

    func testTransportErrorReconnectsWithNewSignedURLAndUUID() async throws {
        let firstSocket = FakeXunfeiV2Socket()
        firstSocket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        firstSocket.enqueueError(URLError(.networkConnectionLost))
        let secondSocket = FakeXunfeiV2Socket()
        secondSocket.enqueueText(XunfeiV2SyntheticFixtures.actionStarted)
        let factory = FakeXunfeiV2SocketFactory([firstSocket, secondSocket])
        let uuidProvider = SequentialXunfeiV2UUIDProvider(["uuid-first", "uuid-second"])
        let reconnectSleeper = RecordingXunfeiV2Sleeper()
        let pingSleeper = ManualXunfeiV2Sleeper()
        let engine = makeEngine(
            factory: factory,
            uuidProvider: { uuidProvider.next() },
            pingSleeper: pingSleeper,
            reconnectSleeper: reconnectSleeper
        )
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        try await engine.connect()
        await waitUntilCondition { recorder.states.contains(.reconnecting(attempt: 1)) }
        await waitUntilCondition { recorder.states.filter { $0 == .listening }.count >= 2 }

        XCTAssertEqual(factory.createdCount, 2)
        XCTAssertEqual(firstSocket.connectedURLs.count, 1)
        XCTAssertEqual(secondSocket.connectedURLs.count, 1)
        let firstURL = try XCTUnwrap(firstSocket.connectedURLs.first)
        let secondURL = try XCTUnwrap(secondSocket.connectedURLs.first)
        XCTAssertTrue(firstURL.absoluteString.contains("uuid=uuid-first"))
        XCTAssertTrue(secondURL.absoluteString.contains("uuid=uuid-second"))
        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertEqual(reconnectSleeper.calls, [0.5])
        XCTAssertGreaterThanOrEqual(firstSocket.cancelCount, 1)

        await engine.disconnect()
    }

    func testErrorsAndDiagnosticsNeverContainSecretsOrFullQuery() async throws {
        let socket = FakeXunfeiV2Socket()
        socket.enqueueText(XunfeiV2SyntheticFixtures.actionStartedTransError)
        let factory = FakeXunfeiV2SocketFactory([socket])
        let pingSleeper = ManualXunfeiV2Sleeper()
        let configuration = makeConfiguration()
        let engine = makeEngine(factory: factory, pingSleeper: pingSleeper)
        let (recorder, collector) = startCollector(engine)
        defer {
            collector.cancel()
            pingSleeper.releaseAll()
        }

        do {
            try await engine.connect()
            XCTFail("应失败")
        } catch let error as XunfeiV2EngineError {
            let message = error.userMessage
            XCTAssertEqual(message, "同声传译服务不可用（code 10101）")
            assertNoSecretsOrQuery(in: message)
            assertNoSecretsOrQuery(in: error.errorDescription ?? "")
        }

        await waitUntilCondition {
            recorder.states.contains(.failed("同声传译服务不可用（code 10101）"))
        }
        for state in recorder.states {
            if case .failed(let message) = state {
                assertNoSecretsOrQuery(in: message)
            }
        }
        assertNoSecretsOrQuery(in: configuration.redactedDescription)
    }

    private func assertNoSecretsOrQuery(in text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.contains("test-app-id"), file: file, line: line)
        XCTAssertFalse(text.contains("test-api-key"), file: file, line: line)
        XCTAssertFalse(text.contains("test-api-secret"), file: file, line: line)
        XCTAssertFalse(text.contains("signature="), file: file, line: line)
        XCTAssertFalse(text.contains("accessKeyId="), file: file, line: line)
        XCTAssertFalse(text.contains("utc="), file: file, line: line)
        XCTAssertFalse(text.contains("?"), file: file, line: line)
    }
}
