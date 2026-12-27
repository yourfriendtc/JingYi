#if DEBUG
import XCTest
@testable import JingYi

final class MockTranslationEngineTests: XCTestCase {

    private struct EventReader {
        var iterator: AsyncStream<TranslationEngineEvent>.AsyncIterator

        init(_ engine: MockTranslationEngine) {
            iterator = engine.events.makeAsyncIterator()
        }

        mutating func read(_ count: Int) async -> [TranslationEngineEvent] {
            var result: [TranslationEngineEvent] = []
            result.reserveCapacity(count)
            for _ in 0..<count {
                if let event = await iterator.next() {
                    result.append(event)
                }
            }
            return result
        }
    }

    private func makeEngine(simulateReconnect: Bool = false) -> MockTranslationEngine {
        MockTranslationEngine(stepDelay: 0, simulateReconnect: simulateReconnect, sleep: { _ in })
    }

    private func states(in events: [TranslationEngineEvent]) -> [EngineConnectionState] {
        events.compactMap { event in
            if case .state(let state) = event { return state }
            return nil
        }
    }

    private func captions(in events: [TranslationEngineEvent]) -> [CaptionSnapshot] {
        events.compactMap { event in
            if case .caption(let snapshot) = event { return snapshot }
            return nil
        }
    }

    func testProducesQuestionAndTwoStatementsWithChinese() async throws {
        let engine = makeEngine()
        var reader = EventReader(engine)

        try await engine.connect()
        await engine.waitForCompletion()
        let events = await reader.read(9)

        XCTAssertEqual(states(in: events), [.connecting, .listening])
        let allCaptions = captions(in: events)
        let finals = allCaptions.filter(\.isFinal)
        XCTAssertEqual(finals.count, 3, "应产出 1 条问句 + 2 条陈述的 final")
        XCTAssertEqual(finals[0].english, "Why does sleep matter for memory?")
        XCTAssertEqual(finals[0].chinese, "为什么睡眠对记忆很重要？")
        XCTAssertTrue(finals[1].english.contains("Sleep supports"))
        XCTAssertTrue(finals[2].english.hasPrefix("During slow-wave sleep"))
        XCTAssertTrue(finals.allSatisfy { !$0.english.isEmpty && !$0.chinese.isEmpty })
        XCTAssertEqual(Set(finals.map(\.id)).count, 3, "每句必须有独立 id")

        // 问句：英文 partial → 中英 partial → final
        let questionEvents = allCaptions.filter { $0.id == finals[0].id }
        XCTAssertEqual(questionEvents.count, 3)
        XCTAssertFalse(questionEvents[0].isFinal)
        XCTAssertEqual(questionEvents[0].chinese, "")
        XCTAssertFalse(questionEvents[1].isFinal)
        XCTAssertEqual(questionEvents[1].chinese, finals[0].chinese)
        XCTAssertTrue(questionEvents[2].isFinal)

        // 两条陈述：各有 partial + final
        for final in finals.dropFirst() {
            let eventsForID = allCaptions.filter { $0.id == final.id }
            XCTAssertEqual(eventsForID.count, 2)
            XCTAssertFalse(eventsForID[0].isFinal)
            XCTAssertTrue(eventsForID[1].isFinal)
        }
    }

    func testSimulatedReconnectEmitsReconnectingAndListeningAgain() async throws {
        let engine = makeEngine(simulateReconnect: true)
        var reader = EventReader(engine)

        try await engine.connect()
        await engine.waitForCompletion()
        let events = await reader.read(11)

        let statesList = states(in: events)
        XCTAssertEqual(statesList.first, .connecting)
        XCTAssertTrue(statesList.contains(.reconnecting(attempt: 1)))
        XCTAssertEqual(statesList.filter { $0 == .listening }.count, 2)
        let finals = captions(in: events).filter(\.isFinal)
        XCTAssertEqual(finals.count, 3)
    }

    func testNewSessionDoesNotReuseFinalCaptionIDs() async throws {
        let engine = makeEngine()
        var reader = EventReader(engine)

        try await engine.connect()
        await engine.waitForCompletion()
        let firstFinals = captions(in: await reader.read(9)).filter(\.isFinal)
        XCTAssertEqual(firstFinals.count, 3)

        try await engine.connect()
        await engine.waitForCompletion()
        let secondFinals = captions(in: await reader.read(9)).filter(\.isFinal)
        XCTAssertEqual(secondFinals.count, 3)

        let firstIDs = Set(firstFinals.map(\.id))
        let secondIDs = Set(secondFinals.map(\.id))
        XCTAssertTrue(firstIDs.isDisjoint(with: secondIDs), "新会话不得复用旧字幕 id")
        XCTAssertEqual(firstFinals.map(\.english), secondFinals.map(\.english))
    }

    func testFinishAndDisconnectEmitIdleAndAreIdempotent() async throws {
        let engine = makeEngine()
        var reader = EventReader(engine)

        try await engine.connect()
        await engine.waitForCompletion()
        _ = await reader.read(9)

        await engine.finish()
        await engine.finish()
        await engine.disconnect()
        await engine.disconnect()
        let idleEvents = await reader.read(4)
        XCTAssertEqual(idleEvents, [.state(.idle), .state(.idle), .state(.idle), .state(.idle)])
    }

    func testPushIsNoOpForMock() async {
        let engine = makeEngine()
        let chunk = AudioChunk(sequence: 0, pcm16kLE: Data(repeating: 0, count: 1_280), capturedAt: Date())
        await engine.push(chunk)
        await engine.finish()
    }
}
#endif
