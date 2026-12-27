#if DEBUG
import XCTest
@testable import JingYi

final class MockLLMClientTests: XCTestCase {

    private func makeHit() -> KnowledgeHit {
        KnowledgeHit(
            chunk: KnowledgeChunk(
                id: "bio-q12",
                documentID: UUID(),
                documentTitle: "生物笔记",
                itemTitle: "细胞分裂",
                question: "What is the difference between mitosis and meiosis?",
                aliases: [],
                keywords: ["mitosis", "meiosis"],
                answerZh: "有丝分裂产生两个体细胞；减数分裂产生四个生殖细胞。",
                answerEn: "Mitosis produces two body cells; meiosis produces four gametes.",
                body: "有丝分裂...",
                order: 0
            ),
            fusedScore: 1.0,
            promptID: "P1"
        )
    }

    private func makeMessages(
        kind: AnswerKind,
        english: String,
        chinese: String,
        candidates: [KnowledgeHit] = []
    ) -> [ChatMessage] {
        AnswerPromptBuilder.build(AnswerPromptInput(
            kind: kind,
            targetEnglish: english,
            targetChinese: chinese,
            context: [],
            candidates: candidates
        ))
    }

    private func collect(_ stream: AsyncThrowingStream<String, Error>) async -> (chunks: [String], error: Error?) {
        var chunks: [String] = []
        do {
            for try await chunk in stream {
                chunks.append(chunk)
            }
            return (chunks, nil)
        } catch {
            return (chunks, error)
        }
    }

    func testScriptedAnswerCoversPreparedMixedAndGeneral() {
        let prepared = MockLLMClient.scriptedAnswer(for: makeMessages(
            kind: .question,
            english: "What is the difference between mitosis and meiosis?",
            chinese: "有丝分裂和减数分裂有什么区别？",
            candidates: [makeHit()]
        ))
        XCTAssertTrue(prepared.contains("<use>prepared</use>"))
        XCTAssertTrue(prepared.contains("<sources>P1</sources>"))
        XCTAssertTrue(prepared.contains("<zh>"))
        XCTAssertTrue(prepared.contains("<en>"))

        let mixed = MockLLMClient.scriptedAnswer(for: makeMessages(
            kind: .question,
            english: "What is ATP?",
            chinese: "什么是 ATP？",
            candidates: [makeHit()]
        ))
        XCTAssertTrue(mixed.contains("<use>mixed</use>"))
        XCTAssertTrue(mixed.contains("<sources>P1</sources>"))

        let generalQuestion = MockLLMClient.scriptedAnswer(for: makeMessages(
            kind: .question,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？"
        ))
        XCTAssertTrue(generalQuestion.contains("<use>general</use>"))
        XCTAssertTrue(generalQuestion.contains("<sources>none</sources>"))
        XCTAssertTrue(generalQuestion.contains("睡眠"))

        let generalStatement = MockLLMClient.scriptedAnswer(for: makeMessages(
            kind: .statement,
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。"
        ))
        XCTAssertTrue(generalStatement.contains("<use>general</use>"))
        XCTAssertTrue(generalStatement.contains("<sources>none</sources>"))
        XCTAssertTrue(generalStatement.contains("要点"))

        for output in [prepared, mixed, generalQuestion, generalStatement] {
            XCTAssertTrue(output.contains("<use>"))
            XCTAssertTrue(output.contains("</use>"))
            XCTAssertTrue(output.contains("<sources>"))
            XCTAssertTrue(output.contains("</sources>"))
            XCTAssertTrue(output.contains("<zh>"))
            XCTAssertTrue(output.contains("</zh>"))
            XCTAssertTrue(output.contains("<en>"))
            XCTAssertTrue(output.contains("</en>"))
        }
    }

    func testStreamReassemblesChunkedScriptedOutputAndRecordsRequests() async {
        let messages = makeMessages(
            kind: .question,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？"
        )
        let client = MockLLMClient(chunkSize: 3, chunkDelay: 0, sleep: { _ in })
        let result = await collect(client.stream(messages: messages))

        XCTAssertNil(result.error)
        XCTAssertGreaterThan(result.chunks.count, 1, "应分块流式产出")
        XCTAssertEqual(result.chunks.joined(), MockLLMClient.scriptedAnswer(for: messages))
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.requests[0], messages)
    }

    func testFixedModeStreamsCustomScript() async {
        let fixed = "<use>general</use><sources>none</sources><zh>固定回答</zh><en>Fixed answer</en>"
        let client = MockLLMClient(mode: .fixed(fixed), chunkSize: 4, chunkDelay: 0, sleep: { _ in })
        let messages = [ChatMessage(role: .user, content: "TASK: QUESTION\nanything")]
        let result = await collect(client.stream(messages: messages))

        XCTAssertNil(result.error)
        XCTAssertEqual(result.chunks.joined(), fixed)
        XCTAssertEqual(client.requests.count, 1)
    }

    func testChunkedHelperSplitsByCharacterSize() {
        XCTAssertEqual(MockLLMClient.chunked("abcdef", size: 2), ["ab", "cd", "ef"])
        XCTAssertEqual(MockLLMClient.chunked("abc", size: 5), ["abc"])
        XCTAssertEqual(MockLLMClient.chunked("", size: 3), [])
        XCTAssertEqual(MockLLMClient.chunked("你好世界", size: 2), ["你好", "世界"])
    }

    func testMockOutputFlowsThroughAnswerTagParser() async throws {
        // prepared
        let preparedMessages = makeMessages(
            kind: .question,
            english: "What is the difference between mitosis and meiosis?",
            chinese: "有丝分裂和减数分裂有什么区别？",
            candidates: [makeHit()]
        )
        let preparedClient = MockLLMClient(chunkSize: 2, chunkDelay: 0, sleep: { _ in })
        var preparedParser = AnswerTagParser()
        var lastPrepared = ParsedAnswer()
        for try await chunk in preparedClient.stream(messages: preparedMessages) {
            lastPrepared = preparedParser.ingest(chunk)
        }
        let preparedFinal = preparedParser.finish(validSourceIDs: ["P1"], titles: ["P1": "细胞分裂"])
        XCTAssertEqual(preparedFinal.mode, .prepared)
        XCTAssertEqual(preparedFinal.sourceIDs, ["P1"])
        XCTAssertEqual(preparedFinal.sourceTitles, ["细胞分裂"])
        XCTAssertFalse(preparedFinal.chinese.isEmpty)
        XCTAssertFalse(preparedFinal.english.isEmpty)
        XCTAssertFalse(lastPrepared.chinese.contains("<"))
        XCTAssertFalse(preparedFinal.chinese.contains("<use>"))
        XCTAssertFalse(preparedFinal.english.contains("</en>"))

        // general
        let generalMessages = makeMessages(
            kind: .question,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？"
        )
        let generalClient = MockLLMClient(chunkSize: 4, chunkDelay: 0, sleep: { _ in })
        var generalParser = AnswerTagParser()
        for try await chunk in generalClient.stream(messages: generalMessages) {
            _ = generalParser.ingest(chunk)
        }
        let generalFinal = generalParser.finish(validSourceIDs: [], titles: [:])
        XCTAssertEqual(generalFinal.mode, .general)
        XCTAssertEqual(generalFinal.sourceIDs, [])
        XCTAssertEqual(generalFinal.sourceTitles, [])
        XCTAssertFalse(generalFinal.chinese.isEmpty)
        XCTAssertFalse(generalFinal.english.isEmpty)
        XCTAssertFalse(generalFinal.chinese.contains("<"))
    }
}
#endif
