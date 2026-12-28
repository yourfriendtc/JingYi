import XCTest
@testable import JingYi

/// Gated live smoke test for Xunfei V2.
/// Default: skipped. Provide credentials/audio via local environment variables only (never commit secrets):
///   XUNFEI_V2_APP_ID, XUNFEI_V2_API_KEY, XUNFEI_V2_API_SECRET, XUNFEI_V2_TEST_PCM_PATH
/// PCM format: 16 kHz, 16-bit signed LE, mono raw PCM; short English speech.
final class XunfeiV2LiveSmokeTests: XCTestCase {

    func testLiveShortEnglishAudioReceivesASRAndTransFrames() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let appId = environment["XUNFEI_V2_APP_ID"], !appId.isEmpty,
              let apiKey = environment["XUNFEI_V2_API_KEY"], !apiKey.isEmpty,
              let apiSecret = environment["XUNFEI_V2_API_SECRET"], !apiSecret.isEmpty,
              let pcmPath = environment["XUNFEI_V2_TEST_PCM_PATH"], !pcmPath.isEmpty else {
            throw XCTSkip("未提供真实讯飞 V2 凭证/测试音频（XUNFEI_V2_APP_ID / XUNFEI_V2_API_KEY / XUNFEI_V2_API_SECRET / XUNFEI_V2_TEST_PCM_PATH），跳过真实冒烟测试")
        }

        let pcmURL = URL(fileURLWithPath: pcmPath)
        let pcmData: Data
        do {
            pcmData = try Data(contentsOf: pcmURL)
        } catch {
            throw XCTSkip("无法读取测试 PCM 文件：\(pcmURL.lastPathComponent)")
        }
        guard !pcmData.isEmpty else {
            throw XCTSkip("测试 PCM 文件为空")
        }

        let configuration = XunfeiV2EngineConfiguration(
            appId: appId,
            apiKey: apiKey,
            apiSecret: apiSecret,
            lang: "en",
            targetLang: "cn",
            codec: "pcm",
            sampleRate: 16_000,
            transType: "normal",
            useTTS: false,
            transStrategy: nil,
            audioInterval: 0.04,
            pingInterval: 5.0,
            maxQueuedAudioChunks: 38,
            handshakeTimeout: 15,
            finishTimeout: 1.0
        )
        let engine = XunfeiV2TranslationEngine(configuration: configuration)
        let recorder = XunfeiV2EventRecorder()
        let collector = Task {
            for await event in engine.events {
                recorder.append(event)
            }
        }
        defer {
            collector.cancel()
            Task { await engine.disconnect() }
        }

        do {
            try await engine.connect()
        } catch let error as XunfeiV2EngineError {
            XCTFail("真实握手失败：\(error.userMessage)。若英文→中文返回额外错误，停止并报告，不切换其他方案。")
            return
        } catch {
            XCTFail("真实握手失败（已脱敏）")
            return
        }

        var offset = 0
        var sequence: UInt64 = 0
        while offset < pcmData.count {
            let end = min(offset + AudioChunk.bytesPerChunk, pcmData.count)
            var chunkData = pcmData.subdata(in: offset..<end)
            if chunkData.count < AudioChunk.bytesPerChunk {
                chunkData.append(Data(count: AudioChunk.bytesPerChunk - chunkData.count))
            }
            await engine.push(AudioChunk(
                sequence: sequence,
                pcm16kLE: chunkData,
                capturedAt: Date()
            ))
            sequence += 1
            offset = end
            try? await Task.sleep(nanoseconds: 40_000_000)
        }

        await engine.finish()
        try? await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(recorder.states.contains(.listening), "握手应成功（extra_func.trans.code == 0）")
        XCTAssertGreaterThanOrEqual(engine.receivedASRFrameCount, 1, "真实接口应至少返回一条 res_type=asr 帧")
        XCTAssertGreaterThanOrEqual(engine.receivedTransFrameCount, 1, "真实接口应至少返回一条 res_type=trans 帧；若始终没有 trans 帧，请停止并报告，不切换方案")
    }
}
