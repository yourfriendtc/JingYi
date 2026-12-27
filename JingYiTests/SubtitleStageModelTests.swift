import XCTest
@testable import JingYi

private final class FakeTranslationEngine: SpeechTranslationEngine {
    let events: AsyncStream<TranslationEngineEvent>
    private let continuation: AsyncStream<TranslationEngineEvent>.Continuation

    private(set) var connectCount = 0
    private(set) var disconnectCount = 0
    private(set) var finishCount = 0
    private(set) var pushedChunks: [AudioChunk] = []
    var connectError: Error?

    init() {
        let (stream, cont) = AsyncStream<TranslationEngineEvent>.makeStream()
        self.events = stream
        self.continuation = cont
    }

    func connect() async throws {
        connectCount += 1
        if let connectError {
            throw connectError
        }
    }

    func push(_ chunk: AudioChunk) async {
        pushedChunks.append(chunk)
    }

    func finish() async {
        finishCount += 1
    }

    func disconnect() async {
        disconnectCount += 1
        continuation.yield(.state(.idle))
    }

    func send(_ event: TranslationEngineEvent) {
        continuation.yield(event)
    }

    func finishStream() {
        continuation.finish()
    }
}

@MainActor
final class SubtitleStageModelTests: XCTestCase {

    func testStartSubscribesToEventsAndStopDisconnects() async {
        let engine = FakeTranslationEngine()
        let model = SubtitleStageModel(engine: engine, isDemo: true)

        await model.start()
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertTrue(model.isDemo)
        XCTAssertEqual(model.connectionState, .connecting)

        let id = UUID()
        engine.send(.caption(CaptionSnapshot(id: id, english: "Hello", chinese: "", isFinal: false)))
        var attempts = 0
        while model.captions.isEmpty && attempts < 50 {
            await Task.yield()
            attempts += 1
        }
        XCTAssertEqual(model.captions.count, 1)
        XCTAssertEqual(model.captions[0].english, "Hello")

        await model.stop()
        XCTAssertEqual(engine.disconnectCount, 1)
        engine.finishStream()
    }

    func testCaptionUpsertAndFinalImmutability() {
        let model = SubtitleStageModel(engine: FakeTranslationEngine())
        let id = UUID()

        model.handle(.caption(CaptionSnapshot(id: id, english: "Hello", chinese: "", isFinal: false)))
        model.handle(.caption(CaptionSnapshot(id: id, english: "Hello world", chinese: "你好", isFinal: false)))
        XCTAssertEqual(model.captions.count, 1)
        XCTAssertEqual(model.captions[0].english, "Hello world")
        XCTAssertEqual(model.captions[0].chinese, "你好")
        XCTAssertFalse(model.captions[0].isFinal)

        model.handle(.caption(CaptionSnapshot(id: id, english: "Hello world.", chinese: "你好。", isFinal: true)))
        XCTAssertTrue(model.captions[0].isFinal)
        XCTAssertEqual(model.captions[0].english, "Hello world.")
        XCTAssertEqual(model.captions[0].chinese, "你好。")

        // final 后同一 id 的更新必须忽略
        model.handle(.caption(CaptionSnapshot(id: id, english: "Late overwrite", chinese: "迟到的修改", isFinal: false)))
        XCTAssertEqual(model.captions[0].english, "Hello world.")
        XCTAssertEqual(model.captions[0].chinese, "你好。")
        XCTAssertTrue(model.captions[0].isFinal)
    }

    func testVisibleCaptionsAreLastThree() {
        let model = SubtitleStageModel(engine: FakeTranslationEngine())
        for index in 0..<4 {
            let id = UUID()
            model.handle(.caption(CaptionSnapshot(id: id, english: "Sentence \(index)", chinese: "句子 \(index)", isFinal: true)))
        }
        XCTAssertEqual(model.captions.count, 4)
        XCTAssertEqual(model.visibleCaptions.map(\.english), ["Sentence 1", "Sentence 2", "Sentence 3"])
    }

    func testStoredCaptionsAreBounded() {
        let model = SubtitleStageModel(engine: FakeTranslationEngine())
        for index in 0..<55 {
            model.handle(.caption(CaptionSnapshot(id: UUID(), english: "Sentence \(index)", chinese: "句子", isFinal: true)))
        }
        XCTAssertEqual(model.captions.count, 50)
        XCTAssertEqual(model.visibleCaptions.map(\.english), ["Sentence 52", "Sentence 53", "Sentence 54"])
    }

    func testRuntimeNoticeMapping() {
        let model = SubtitleStageModel(engine: FakeTranslationEngine())
        XCTAssertNil(model.runtimeNotice)

        model.handle(.state(.connecting))
        XCTAssertEqual(model.runtimeNotice, "正在连接…")

        model.handle(.state(.listening))
        XCTAssertEqual(model.runtimeNotice, "正在聆听…")

        model.handle(.state(.reconnecting(attempt: 2)))
        XCTAssertEqual(model.runtimeNotice, "正在恢复字幕连接…")

        model.handle(.state(.failed("讯飞鉴权失败，请重新设置")))
        XCTAssertEqual(model.runtimeNotice, "讯飞鉴权失败，请重新设置")

        model.handle(.state(.listening))
        model.handle(.caption(CaptionSnapshot(id: UUID(), english: "Hi", chinese: "你好", isFinal: true)))
        XCTAssertNil(model.runtimeNotice, "正常聆听且有字幕时保持安静")
    }

    func testDiagnosticEventsAreNotShown() {
        let model = SubtitleStageModel(engine: FakeTranslationEngine())
        model.handle(.diagnostic("debug only"))
        XCTAssertTrue(model.captions.isEmpty)
        XCTAssertNil(model.runtimeNotice)
    }

    func testStartFailureSetsFailedNotice() async {
        let engine = FakeTranslationEngine()
        engine.connectError = AudioCaptureError.engineStartFailed
        let model = SubtitleStageModel(engine: engine)

        await model.start()
        XCTAssertEqual(model.connectionState, .failed("字幕连接失败"))
        XCTAssertEqual(model.runtimeNotice, "字幕连接失败")
    }
}
