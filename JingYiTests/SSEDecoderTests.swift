import XCTest
@testable import JingYi

final class SSEDecoderTests: XCTestCase {

    // MARK: - Helpers

    private func deltaFrame(_ content: String) -> String {
        "data: {\"choices\":[{\"delta\":{\"content\":\"\(content)\"}}]}\n\n"
    }

    private func chunks(of text: String, size: Int) -> [String] {
        let characters = Array(text)
        var result: [String] = []
        var index = 0
        while index < characters.count {
            let end = min(index + size, characters.count)
            result.append(String(characters[index..<end]))
            index = end
        }
        return result
    }

    private func run(_ raw: String, chunkSize: Int, contentType: String? = nil) -> (events: [SSEEvent], decoderFinish: [SSEEvent]) {
        var decoder = SSEDecoder(contentType: contentType)
        var events: [SSEEvent] = []
        for chunk in chunks(of: raw, size: chunkSize) {
            events.append(contentsOf: decoder.consume(chunk))
        }
        let finish = decoder.finish()
        return (events, finish)
    }

    // MARK: - Basic SSE

    func testSingleDeltaAndDone() {
        // 显式拼接 "\n\n"：确保 [DONE] 后有空行终止，done 在 consume 阶段派发，而不是留到 finish()。
        let raw = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n"
            + "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"}}]}\n\n"
            + "data: [DONE]\n\n"
        let result = run(raw, chunkSize: 1000)
        XCTAssertEqual(result.events, [.delta("Hello"), .done])
        XCTAssertEqual(result.decoderFinish, [])
    }

    func testMultipleDeltasChunkStability() {
        let raw = deltaFrame("Hel") + deltaFrame("lo") + deltaFrame("!") + "data: [DONE]\n\n"
        let expected: [SSEEvent] = [.delta("Hel"), .delta("lo"), .delta("!"), .done]

        for chunkSize in 1...7 {
            let result = run(raw, chunkSize: chunkSize)
            XCTAssertEqual(result.events, expected, "chunkSize=\(chunkSize)")
            XCTAssertEqual(result.decoderFinish, [], "chunkSize=\(chunkSize)")
        }
    }

    func testCRLFHandledAcrossChunks() {
        let lfRaw = deltaFrame("A") + "data: [DONE]\n\n"
        let crlfRaw = lfRaw.replacingOccurrences(of: "\n", with: "\r\n")
        let result = run(crlfRaw, chunkSize: 1)
        XCTAssertEqual(result.events, [.delta("A"), .done])
        XCTAssertEqual(result.decoderFinish, [])
    }

    func testCRLFSplitAcrossConsumeCalls() {
        // 真实网络分片可能把 "\r" 与 "\n" 拆到两次 consume 调用里：跨调用仍按一个 CRLF 处理。
        var decoder = SSEDecoder()
        var events: [SSEEvent] = []
        events += decoder.consume("data: {\"choices\":[{\"delta\":{\"content\":\"A\"}}]}\r")
        events += decoder.consume("\n\r")
        events += decoder.consume("\ndata: [DONE]\r")
        events += decoder.consume("\n\r\n")
        XCTAssertEqual(events, [.delta("A"), .done])
        XCTAssertEqual(decoder.finish(), [])
    }

    func testLoneCarriageReturnLineEndings() {
        let lfRaw = deltaFrame("B") + "data: [DONE]\n\n"
        let crRaw = lfRaw.replacingOccurrences(of: "\n", with: "\r")
        let result = run(crRaw, chunkSize: 1)
        XCTAssertEqual(result.events, [.delta("B"), .done])
        XCTAssertEqual(result.decoderFinish, [])
    }

    func testCommentsKeepAliveAndEmptyLinesIgnored() {
        let raw = ": keep-alive\n\n: another comment\n\n" + deltaFrame("Hi") + "data: [DONE]\n\n"
        let result = run(raw, chunkSize: 3)
        XCTAssertEqual(result.events, [.delta("Hi"), .done])
        XCTAssertEqual(result.decoderFinish, [])
    }

    func testMultiLineDataFieldIsJoined() {
        let raw = "data: {\"choices\":[{\"delta\":\ndata: {\"content\":\"Split\"}}]}\n\ndata: [DONE]\n\n"
        let result = run(raw, chunkSize: 2)
        XCTAssertEqual(result.events, [.delta("Split"), .done])
    }

    func testDataFieldWithoutSpaceAfterColon() {
        let raw = "data:{\"choices\":[{\"delta\":{\"content\":\"X\"}}]}\n\ndata:[DONE]\n\n"
        let result = run(raw, chunkSize: 5)
        XCTAssertEqual(result.events, [.delta("X"), .done])
    }

    // MARK: - Ignored / empty content

    func testNullContentEmptyDeltaAndReasoningOnlyAreIgnored() {
        let raw = """
        data: {"choices":[{"delta":{"content":null}}]}

        data: {"choices":[{"delta":{}}]}

        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"reasoning_content":"thinking"}}]}

        data: {"id":"x","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"Answer"},"finish_reason":null}],"usage":{"total_tokens":3}}

        data: {"choices":[]}

        """
        let result = run(raw, chunkSize: 4)
        XCTAssertEqual(result.events, [.delta("Answer")])
        XCTAssertEqual(result.decoderFinish, [.done])
    }

    func testUnknownFieldsAndNumericFieldsAreIgnored() {
        let raw = "data: {\"id\":123,\"created\":1700000000,\"model\":\"deepseek-flash\",\"system_fingerprint\":\"fp\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Ok\"},\"logprobs\":null}],\"extra\":{\"nested\":[1,2,3]}}\n\ndata: [DONE]\n\n"
        let result = run(raw, chunkSize: 3)
        XCTAssertEqual(result.events, [.delta("Ok"), .done])
    }

    func testDoneStopsFurtherFrames() {
        var decoder = SSEDecoder()
        let first = decoder.consume(deltaFrame("A") + "data: [DONE]\n\n" + deltaFrame("B"))
        XCTAssertEqual(first, [.delta("A"), .done])
        XCTAssertEqual(decoder.consume(deltaFrame("C")), [])
        XCTAssertEqual(decoder.finish(), [])
    }

    // MARK: - EOF handling

    func testEOFWithoutDoneAfterBlankLine() {
        let result = run(deltaFrame("Hi"), chunkSize: 100)
        XCTAssertEqual(result.events, [.delta("Hi")])
        XCTAssertEqual(result.decoderFinish, [.done])
    }

    func testEOFWithoutBlankLineFlushesBufferedData() {
        var decoder = SSEDecoder()
        let noNewline = "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}"
        XCTAssertEqual(decoder.consume(noNewline), [])
        XCTAssertEqual(decoder.finish(), [.delta("Hi"), .done])
    }

    func testEOFWithSingleNewlineFlushesBufferedData() {
        var decoder = SSEDecoder()
        let singleNewline = "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n"
        XCTAssertEqual(decoder.consume(singleNewline), [])
        XCTAssertEqual(decoder.finish(), [.delta("Hi"), .done])
    }

    // MARK: - Errors / malformed

    func testServerErrorFrameTerminates() {
        var decoder = SSEDecoder()
        let raw = "data: {\"error\":{\"message\":\"rate limited\",\"type\":\"rate_limit_error\"}}\n\n"
            + deltaFrame("ignored")
            + "data: [DONE]\n\n"
        let events = decoder.consume(raw)
        XCTAssertEqual(events, [.serverError("rate limited")])
        XCTAssertEqual(decoder.consume(deltaFrame("more")), [])
        XCTAssertEqual(decoder.finish(), [])
    }

    func testMalformedJSONFrameIsIgnored() {
        let raw = "data: {not json}\n\n" + deltaFrame("Ok") + "data: [DONE]\n\n"
        let result = run(raw, chunkSize: 4)
        XCTAssertEqual(result.events, [.delta("Ok"), .done])
    }

    func testErrorFrameWithoutBlankLineIsSurfacedOnFinish() {
        var decoder = SSEDecoder()
        XCTAssertEqual(decoder.consume("data: {\"error\":{\"message\":\"boom\"}}"), [])
        XCTAssertEqual(decoder.finish(), [.serverError("boom")])
    }

    // MARK: - Non-streaming JSON fallback

    func testNonStreamingJSONFallback() {
        let body = "{\"id\":\"chatcmpl-1\",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"Non-stream answer\"}}],\"usage\":{\"total_tokens\":5}}"
        var decoder = SSEDecoder(contentType: "application/json; charset=utf-8")
        var events: [SSEEvent] = []
        for chunk in chunks(of: body, size: 3) {
            events.append(contentsOf: decoder.consume(chunk))
        }
        XCTAssertEqual(events, [])
        XCTAssertEqual(decoder.finish(), [.delta("Non-stream answer"), .done])
    }

    func testNonStreamingJSONError() {
        var decoder = SSEDecoder(contentType: "application/json")
        let body = "{\"error\":{\"message\":\"invalid api key\",\"type\":\"authentication_error\"}}"
        XCTAssertEqual(decoder.consume(body), [])
        XCTAssertEqual(decoder.finish(), [.serverError("invalid api key")])
    }

    func testAutoDetectNonStreamingJSONFromLeadingWhitespace() {
        let body = "\n  {\"choices\":[{\"message\":{\"content\":\"Auto JSON\"}}]}"
        let result = run(body, chunkSize: 2, contentType: nil)
        XCTAssertEqual(result.events, [])
        XCTAssertEqual(result.decoderFinish, [.delta("Auto JSON"), .done])
    }

    func testAutoDetectSSE() {
        let raw = "\n\n" + deltaFrame("Auto SSE") + "data: [DONE]\n\n"
        let result = run(raw, chunkSize: 3, contentType: nil)
        XCTAssertEqual(result.events, [.delta("Auto SSE"), .done])
    }

    func testNonStreamingInvalidOrEmptyJSONEmitsDoneOnly() {
        var invalid = SSEDecoder(contentType: "application/json")
        XCTAssertEqual(invalid.consume("not json"), [])
        XCTAssertEqual(invalid.finish(), [.done])

        var empty = SSEDecoder(contentType: "application/json")
        XCTAssertEqual(empty.finish(), [.done])
    }

    func testNonStreamingEmptyContentEmitsDoneOnly() {
        var decoder = SSEDecoder(contentType: "application/json")
        _ = decoder.consume("{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"\"}}]}")
        XCTAssertEqual(decoder.finish(), [.done])
    }

    // MARK: - Line length guard

    func testOverlongLineTerminatesDecoder() {
        var decoder = SSEDecoder()
        let overlong = "data: " + String(repeating: "a", count: SSEDecoder.maxLineLength + 1)
        XCTAssertEqual(decoder.consume(overlong), [.serverError("SSE line too long")])
        XCTAssertEqual(decoder.consume(deltaFrame("X")), [])
        XCTAssertEqual(decoder.finish(), [])
    }

    // MARK: - Async adapter

    func testAsyncStreamDeliversDeltasUntilDone() async throws {
        let input = AsyncStream<String> { continuation in
            continuation.yield("data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}\n\n")
            continuation.yield("data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}\n\n")
            continuation.yield("data: [DONE]\n\n")
            continuation.finish()
        }

        var output = ""
        for try await delta in SSEDecoder.deltas(from: input) {
            output += delta
        }
        XCTAssertEqual(output, "Hello")
    }

    func testAsyncStreamFlushesEOFWithoutDone() async throws {
        let input = AsyncStream<String> { continuation in
            continuation.yield("data: {\"choices\":[{\"delta\":{\"content\":\"EOF\"}}]}")
            continuation.finish()
        }

        var output = ""
        for try await delta in SSEDecoder.deltas(from: input) {
            output += delta
        }
        XCTAssertEqual(output, "EOF")
    }

    func testAsyncStreamThrowsOnServerError() async {
        let input = AsyncStream<String> { continuation in
            continuation.yield("data: {\"error\":{\"message\":\"boom\"}}\n\n")
            continuation.finish()
        }

        do {
            for try await delta in SSEDecoder.deltas(from: input) {
                XCTFail("不应收到正文：\(delta)")
            }
            XCTFail("应抛出 SSEStreamError")
        } catch let error as SSEStreamError {
            XCTAssertEqual(error, .serverError("boom"))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func testAsyncStreamCancellationTerminatesConsumer() async {
        // 源流永不产出；取消消费任务后必须能结束，不能悬挂。
        let input = AsyncStream<String> { _ in }
        let stream = SSEDecoder.deltas(from: input)
        let consumer = Task<Int, Error> {
            var count = 0
            for try await delta in stream {
                _ = delta
                count += 1
            }
            return count
        }
        consumer.cancel()

        let finished = expectation(description: "consumer finishes after cancellation")
        Task {
            _ = await consumer.result
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2.0)
    }

    // MARK: - Usage

    func testUsageParsingIncludesPromptCacheHitTokens() {
        // 显式拼接 "\n\n"：多行字符串字面量会吃掉结束定界符前的最后一个换行，
        // 导致 [DONE] 后没有空行终止，done 被推迟到 finish()。
        let raw = "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\n"
            + "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":4,\"prompt_cache_hit_tokens\":7}}\n\n"
            + "data: [DONE]\n\n"
        let result = run(raw, chunkSize: 1000)
        XCTAssertEqual(
            result.events,
            [
                .delta("Hi"),
                .usage(LLMUsage(promptTokens: 12, completionTokens: 4, promptCacheHitTokens: 7)),
                .done
            ]
        )
    }

    func testUsageParsingFallsBackToPromptTokensDetailsCachedTokensAndKeepsMissingNil() {
        let raw = "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":10,\"prompt_tokens_details\":{\"cached_tokens\":3}}}\n\ndata: [DONE]\n\n"
        let result = run(raw, chunkSize: 1)
        XCTAssertEqual(
            result.events,
            [
                .usage(LLMUsage(promptTokens: 10, completionTokens: nil, promptCacheHitTokens: 3)),
                .done
            ]
        )
    }

    func testUsageWithOnlyTotalTokensProducesNoUsageEvent() {
        let raw = "data: {\"choices\":[],\"usage\":{\"total_tokens\":5}}\n\ndata: [DONE]\n\n"
        let result = run(raw, chunkSize: 1000)
        XCTAssertEqual(result.events, [.done])
    }
}
