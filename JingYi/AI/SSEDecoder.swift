import Foundation

/// DeepSeek/OpenAI 兼容流式 usage（缺失字段为 nil，绝不写 0）。
struct LLMUsage: Codable, Equatable, Sendable {
    let promptTokens: Int?
    let completionTokens: Int?
    let promptCacheHitTokens: Int?

    init(promptTokens: Int? = nil, completionTokens: Int? = nil, promptCacheHitTokens: Int? = nil) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.promptCacheHitTokens = promptCacheHitTokens
    }
}

enum SSEEvent: Equatable, Sendable {
    case delta(String)
    case usage(LLMUsage)
    case serverError(String)
    case done
}

enum SSEStreamError: Error, Equatable, LocalizedError {
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .serverError(let message):
            return message
        }
    }
}

/// OpenAI 兼容 Chat Completions 的 SSE 增量解码器（docs/03 §3.2）。
/// 纯值类型、同步状态机：可接收任意分片的 String chunk；另通过 `deltas(from:contentType:)`
/// 适配为 `AsyncThrowingStream<String, Error>`。
struct SSEDecoder {
    static let maxLineLength = 262_144

    private enum Mode {
        case undecided
        case sse
        case json
    }

    private var mode: Mode
    private var lineBuffer: String = ""
    private var lineLength: Int = 0
    private var dataLines: [String] = []
    private var sawCarriageReturn = false
    private var jsonBuffer: String = ""
    private var finished = false
    private var failed = false
    private var doneEmitted = false

    init(contentType: String? = nil) {
        let lowered = contentType?.lowercased() ?? ""
        if lowered.contains("text/event-stream") {
            mode = .sse
        } else if lowered.contains("json") {
            mode = .json
        } else {
            mode = .undecided
        }
    }

    mutating func consume(_ chunk: String) -> [SSEEvent] {
        guard !finished, !failed, !doneEmitted else { return [] }
        var events: [SSEEvent] = []

        switch mode {
        case .undecided:
            // 自动检测：首个非空白字符为 { → 非流式 JSON；否则按 SSE 处理。
            let trimmedStart = chunk.drop(while: { $0.isWhitespace })
            guard let first = trimmedStart.first else { return [] }
            if first == "{" {
                mode = .json
                jsonBuffer = String(trimmedStart)
            } else {
                mode = .sse
                processSSEChunk(String(trimmedStart), events: &events)
            }
        case .sse:
            processSSEChunk(chunk, events: &events)
        case .json:
            jsonBuffer += chunk
        }

        return events
    }

    mutating func finish() -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        if failed || doneEmitted { return [] }

        var events: [SSEEvent] = []
        switch mode {
        case .sse:
            if !lineBuffer.isEmpty {
                let line = lineBuffer
                lineBuffer = ""
                lineLength = 0
                processLine(line, events: &events)
            }
            if !failed && !doneEmitted {
                dispatchData(events: &events)
            }
            if !failed && !doneEmitted {
                doneEmitted = true
                events.append(.done)
            }
        case .json:
            parseNonStreamingJSON(events: &events)
        case .undecided:
            doneEmitted = true
            events.append(.done)
        }
        return events
    }

    // MARK: - SSE line handling

    private mutating func processSSEChunk(_ chunk: String, events: inout [SSEEvent]) {
        // 必须按 Unicode 标量遍历：Swift 会把 "\r\n" 视为单个 Character（扩展字素簇），
        // 按 Character 比较永远匹配不到单独的 CR/LF，CRLF 流会整体失效。
        for scalar in chunk.unicodeScalars {
            if failed || doneEmitted { break }

            if scalar.value == 0x0D {
                handleLineEnd(events: &events)
                sawCarriageReturn = true
                continue
            }

            if scalar.value == 0x0A {
                if sawCarriageReturn {
                    sawCarriageReturn = false
                    continue
                }
                handleLineEnd(events: &events)
                continue
            }

            sawCarriageReturn = false
            lineBuffer.unicodeScalars.append(scalar)
            lineLength += 1
            if lineLength > Self.maxLineLength {
                failed = true
                events.append(.serverError("SSE line too long"))
                break
            }
        }
    }

    private mutating func handleLineEnd(events: inout [SSEEvent]) {
        let line = lineBuffer
        lineBuffer = ""
        lineLength = 0
        processLine(line, events: &events)
    }

    private mutating func processLine(_ line: String, events: inout [SSEEvent]) {
        guard !failed, !doneEmitted else { return }

        // 空行：派发当前事件
        if line.isEmpty {
            dispatchData(events: &events)
            return
        }

        // 注释 / keep-alive
        if line.hasPrefix(":") {
            return
        }

        guard let colonIndex = line.firstIndex(of: ":") else {
            // 没有冒号的字段名：只关心 data（空值）
            if line == "data" {
                dataLines.append("")
            }
            return
        }

        let field = String(line[..<colonIndex])
        var value = String(line[line.index(after: colonIndex)...])
        if value.hasPrefix(" ") {
            value.removeFirst()
        }
        if field == "data" {
            dataLines.append(value)
        }
        // event/id/retry 与未知字段忽略
    }

    private mutating func dispatchData(events: inout [SSEEvent]) {
        guard !dataLines.isEmpty else { return }
        let payload = dataLines.joined(separator: "\n")
        dataLines.removeAll()
        handleDataPayload(payload, events: &events)
    }

    private mutating func handleDataPayload(_ payload: String, events: inout [SSEEvent]) {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed == "[DONE]" {
            doneEmitted = true
            events.append(.done)
            return
        }

        guard let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            // 不能识别的 JSON 帧：忽略，不让流崩溃
            return
        }
        extractEvents(from: object, events: &events)
    }

    private mutating func extractEvents(from object: [String: Any], events: inout [SSEEvent]) {
        if let errorObject = object["error"] as? [String: Any] {
            let message = (errorObject["message"] as? String) ?? "AI 服务返回错误"
            failed = true
            events.append(.serverError(message))
            return
        }

        if let usage = Self.parseUsage(from: object) {
            events.append(.usage(usage))
        }

        guard let choices = object["choices"] as? [[String: Any]],
              let first = choices.first else {
            return
        }

        if let delta = first["delta"] as? [String: Any] {
            if let content = delta["content"] as? String, !content.isEmpty {
                events.append(.delta(content))
            }
            // role-only、content=null、reasoning_content、tool_calls 均忽略
        } else if let message = first["message"] as? [String: Any],
                  let content = message["content"] as? String,
                  !content.isEmpty {
            events.append(.delta(content))
        }
    }

    // MARK: - Non-streaming JSON fallback

    private mutating func parseNonStreamingJSON(events: inout [SSEEvent]) {
        let trimmed = jsonBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            doneEmitted = true
            events.append(.done)
            return
        }

        if let errorObject = object["error"] as? [String: Any] {
            let message = (errorObject["message"] as? String) ?? "AI 服务返回错误"
            failed = true
            events.append(.serverError(message))
            return
        }

        if let usage = Self.parseUsage(from: object) {
            events.append(.usage(usage))
        }

        if let choices = object["choices"] as? [[String: Any]], let first = choices.first {
            if let message = first["message"] as? [String: Any],
               let content = message["content"] as? String,
               !content.isEmpty {
                events.append(.delta(content))
            } else if let delta = first["delta"] as? [String: Any],
                      let content = delta["content"] as? String,
                      !content.isEmpty {
                events.append(.delta(content))
            }
        }

        doneEmitted = true
        events.append(.done)
    }

    private static func parseUsage(from object: [String: Any]) -> LLMUsage? {
        guard let usage = object["usage"] as? [String: Any] else { return nil }
        func intValue(_ value: Any?) -> Int? {
            guard let value else { return nil }
            if let number = value as? NSNumber { return number.intValue }
            if let int = value as? Int { return int }
            return nil
        }
        let prompt = intValue(usage["prompt_tokens"])
        let completion = intValue(usage["completion_tokens"])
        var cacheHit = intValue(usage["prompt_cache_hit_tokens"])
        if cacheHit == nil, let details = usage["prompt_tokens_details"] as? [String: Any] {
            cacheHit = intValue(details["cached_tokens"])
        }
        guard prompt != nil || completion != nil || cacheHit != nil else { return nil }
        return LLMUsage(
            promptTokens: prompt,
            completionTokens: completion,
            promptCacheHitTokens: cacheHit
        )
    }
}

// MARK: - Async sequence adapter

extension SSEDecoder {
    /// 把任意 String 分片序列解码为正文 delta 流。服务端错误帧抛出 `SSEStreamError`。
    static func deltas<S: AsyncSequence>(
        from chunks: S,
        contentType: String? = nil
    ) -> AsyncThrowingStream<String, Error> where S.Element == String {
        AsyncThrowingStream { continuation in
            let task = Task {
                var decoder = SSEDecoder(contentType: contentType)
                do {
                    for try await chunk in chunks {
                        if Task.isCancelled {
                            continuation.finish(throwing: CancellationError())
                            return
                        }
                        let events = decoder.consume(chunk)
                        if Self.handle(events, continuation: continuation) {
                            return
                        }
                    }

                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }

                    let finalEvents = decoder.finish()
                    if !Self.handle(finalEvents, continuation: continuation) {
                        continuation.finish()
                    }
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 返回 true 表示流已结束（收到 done 或错误帧）。
    private static func handle(
        _ events: [SSEEvent],
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) -> Bool {
        for event in events {
            switch event {
            case .delta(let text):
                continuation.yield(text)
            case .usage:
                break
            case .serverError(let message):
                continuation.finish(throwing: SSEStreamError.serverError(message))
                return true
            case .done:
                continuation.finish()
                return true
            }
        }
        return false
    }
}
