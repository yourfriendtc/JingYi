import AVFoundation
import XCTest
@testable import JingYi

final class AudioCaptureTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - AudioChunk / constants

    func testAudioChunkConstants() {
        XCTAssertEqual(AudioChunk.sampleRate, 16_000)
        XCTAssertEqual(AudioChunk.samplesPerChunk, 640)
        XCTAssertEqual(AudioChunk.bytesPerChunk, 1_280)

        let chunk = AudioChunk(sequence: 3, pcm16kLE: Data([1, 2]), capturedAt: t0)
        XCTAssertEqual(chunk.sequence, 3)
        XCTAssertEqual(chunk.pcm16kLE, Data([1, 2]))
        XCTAssertEqual(chunk.capturedAt, t0)
    }

    func testPCM16ChunkLittleEndianEncoding() {
        let data = PCM16Chunker.pcm16LEData(from: [-2, 0x0102, Int16.min, Int16.max])
        XCTAssertEqual(Array(data), [0xFE, 0xFF, 0x02, 0x01, 0x00, 0x80, 0xFF, 0x7F])
    }

    // MARK: - Input gain

    func testPCM16GainProcessorAmplifiesQuietSamplesAndSaturatesWithoutOverflow() {
        let quiet: [Int16] = [-100, -10, 0, 10, 100]
        XCTAssertEqual(PCM16GainProcessor.apply(quiet, gain: 2.0), [-200, -20, 0, 20, 200])
        XCTAssertEqual(PCM16GainProcessor.apply(quiet, gain: 2.5), [-250, -25, 0, 25, 250])

        let extremes: [Int16] = [Int16.min, Int16.max, 20_000, -20_000]
        XCTAssertEqual(
            PCM16GainProcessor.apply(extremes, gain: 4.0),
            [Int16.min, Int16.max, Int16.max, Int16.min]
        )
        XCTAssertEqual(PCM16GainProcessor.apply(extremes, gain: 1.0), extremes)
    }

    func testPCM16GainProcessorClampsBoundsAndInvalidValues() {
        XCTAssertEqual(PCM16GainProcessor.clamp(-5), 1.0)
        XCTAssertEqual(PCM16GainProcessor.clamp(0.5), 1.0)
        XCTAssertEqual(PCM16GainProcessor.clamp(9), 4.0)
        XCTAssertEqual(PCM16GainProcessor.clamp(.nan), 2.0)
        XCTAssertEqual(PCM16GainProcessor.clamp(.infinity), 2.0)
        XCTAssertEqual(PCM16GainProcessor.clamp(-Double.infinity), 2.0)

        XCTAssertEqual(AudioCaptureConfiguration.default.inputGain, 2.0)
        XCTAssertEqual(AudioCaptureConfiguration(inputGain: 0.2).effectiveInputGain, 1.0)
        XCTAssertEqual(AudioCaptureConfiguration(inputGain: 99).effectiveInputGain, 4.0)
        XCTAssertEqual(AudioCaptureConfiguration(inputGain: .nan).effectiveInputGain, 2.0)
    }

    func testAudioCaptureServiceClampsInputGain() {
        let service = AudioCaptureService(configuration: AudioCaptureConfiguration(inputGain: 99))
        XCTAssertEqual(service.currentInputGain, 4.0)

        service.setInputGain(0.1)
        XCTAssertEqual(service.currentInputGain, 1.0)

        service.setInputGain(.nan)
        XCTAssertEqual(service.currentInputGain, 2.0)

        service.setInputGain(3.2)
        XCTAssertEqual(service.currentInputGain, 3.2)
    }

    func testAudioConversionPipelineAppliesInputGainBeforeChunking() throws {
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ))
        let frameCount = AVAudioFrameCount(AudioChunk.samplesPerChunk)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: frameCount
        ))
        buffer.frameLength = frameCount
        guard let channel = buffer.int16ChannelData?[0] else {
            XCTFail("expected int16 channel data")
            return
        }
        for index in 0..<Int(frameCount) {
            channel[index] = 100
        }

        let pipeline = try XCTUnwrap(AudioConversionPipeline(
            inputFormat: format,
            targetSampleRate: 16_000,
            inputGain: 2.0
        ))
        let chunks = pipeline.convert(buffer, capturedAt: t0)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].sequence, 0)
        XCTAssertEqual(chunks[0].pcm16kLE.count, AudioChunk.bytesPerChunk)
        let bytes = Array(chunks[0].pcm16kLE)
        XCTAssertEqual(bytes[0], 0xC8) // 100 × 2.0 = 200
        XCTAssertEqual(bytes[1], 0x00)
        XCTAssertEqual(bytes[1_278], 0xC8)
        XCTAssertEqual(bytes[1_279], 0x00)
    }

    // MARK: - PCM16Chunker

    func testPCM16ChunkerSplitsSingleChunkWithSequenceZero() {
        var chunker = PCM16Chunker()
        let samples = (0..<640).map { Int16($0) }

        let chunks = chunker.append(samples, capturedAt: t0)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunker.pendingSampleCount, 0)
        let chunk = chunks[0]
        XCTAssertEqual(chunk.sequence, 0)
        XCTAssertEqual(chunk.capturedAt, t0)
        XCTAssertEqual(chunk.pcm16kLE.count, 1_280)

        let bytes = Array(chunk.pcm16kLE)
        XCTAssertEqual(bytes[0], 0x00)
        XCTAssertEqual(bytes[1], 0x00)
        XCTAssertEqual(bytes[2], 0x01)
        XCTAssertEqual(bytes[3], 0x00)
        // 最后一个采样 639 = 0x027F → 小端 7F 02
        XCTAssertEqual(bytes[1_278], 0x7F)
        XCTAssertEqual(bytes[1_279], 0x02)
    }

    func testPCM16ChunkerAccumulatesAcrossAppendsAndIncrementsSequence() {
        var chunker = PCM16Chunker()
        XCTAssertTrue(chunker.append([], capturedAt: t0).isEmpty)
        XCTAssertEqual(chunker.pendingSampleCount, 0)
        XCTAssertEqual(chunker.nextSequence, 0)

        XCTAssertTrue(chunker.append(Array(repeating: 5, count: 100), capturedAt: t0).isEmpty)
        XCTAssertEqual(chunker.pendingSampleCount, 100)

        let firstChunks = chunker.append(Array(repeating: 7, count: 540), capturedAt: t0.addingTimeInterval(0.1))
        XCTAssertEqual(firstChunks.count, 1)
        XCTAssertEqual(firstChunks[0].sequence, 0)
        let firstBytes = Array(firstChunks[0].pcm16kLE)
        XCTAssertEqual(firstBytes[0], 5)
        XCTAssertEqual(firstBytes[1], 0)
        XCTAssertEqual(firstBytes[200], 7) // 第 101 个采样起始字节 = 100 * 2
        XCTAssertEqual(firstBytes[201], 0)
        XCTAssertEqual(chunker.pendingSampleCount, 0)

        let moreChunks = chunker.append(Array(repeating: 9, count: 1_280), capturedAt: t0.addingTimeInterval(0.2))
        XCTAssertEqual(moreChunks.map(\.sequence), [1, 2])
        XCTAssertTrue(moreChunks.allSatisfy { $0.pcm16kLE.count == 1_280 })
        XCTAssertEqual(chunker.pendingSampleCount, 0)
        XCTAssertEqual(chunker.nextSequence, 3)
    }

    func testPCM16ChunkerKeepsRemainderAndZeroPadsOnFlush() {
        var chunker = PCM16Chunker()
        let samples = (0..<650).map { Int16($0 + 1) }

        let chunks = chunker.append(samples, capturedAt: t0)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].sequence, 0)
        XCTAssertEqual(chunker.pendingSampleCount, 10)

        let remainder = chunker.flushRemainderByZeroPadding(capturedAt: t0.addingTimeInterval(0.1))
        XCTAssertNotNil(remainder)
        guard let remainder else { return }
        XCTAssertEqual(remainder.sequence, 1)
        XCTAssertEqual(remainder.pcm16kLE.count, 1_280)
        let bytes = Array(remainder.pcm16kLE)
        // 剩余第 1 个采样值为 641 = 0x0281 → 小端 81 02
        XCTAssertEqual(bytes[0], 0x81)
        XCTAssertEqual(bytes[1], 0x02)
        XCTAssertEqual(bytes[18], 0x8A) // 650 = 0x028A
        XCTAssertEqual(bytes[19], 0x02)
        // 第 11 个采样起应为补零（10 个剩余采样 = 20 字节）
        XCTAssertTrue(bytes[20..<1_280].allSatisfy { $0 == 0 })
        XCTAssertEqual(chunker.pendingSampleCount, 0)
        XCTAssertNil(chunker.flushRemainderByZeroPadding(capturedAt: t0))
    }

    func testPCM16ChunkerResetClearsPendingAndSequence() {
        var chunker = PCM16Chunker()
        _ = chunker.append(Array(repeating: 1, count: 700), capturedAt: t0)
        XCTAssertEqual(chunker.pendingSampleCount, 60)
        XCTAssertEqual(chunker.nextSequence, 1)

        chunker.reset()
        XCTAssertEqual(chunker.pendingSampleCount, 0)
        XCTAssertEqual(chunker.nextSequence, 0)

        let chunks = chunker.append(Array(repeating: 3, count: 640), capturedAt: t0)
        XCTAssertEqual(chunks.map(\.sequence), [0])
        XCTAssertEqual(chunks[0].pcm16kLE.count, 1_280)
    }

    // MARK: - Configuration / service / errors

    func testAudioCaptureConfigurationIsCaptureOnly() {
        let config = AudioCaptureConfiguration.default
        XCTAssertEqual(config.sampleRate, 16_000)
        XCTAssertEqual(config.ioBufferDuration, 0.04, accuracy: 0.0001)
        XCTAssertEqual(config.tapBufferSize, 1024)
        XCTAssertEqual(config.maxBufferedChunks, 50)
        XCTAssertEqual(config.inputGain, 2.0)
        XCTAssertEqual(config.effectiveInputGain, 2.0)
        XCTAssertEqual(config.sessionCategory.rawValue, AVAudioSession.Category.playAndRecord.rawValue)
        XCTAssertEqual(config.sessionMode.rawValue, AVAudioSession.Mode.default.rawValue)
        XCTAssertTrue(config.sessionOptions.contains(.mixWithOthers))
        #if compiler(>=6.2)
        XCTAssertTrue(config.sessionOptions.contains(.allowBluetoothHFP))
        #else
        XCTAssertTrue(config.sessionOptions.contains(.allowBluetooth))
        #endif
        XCTAssertFalse(config.sessionOptions.contains(.defaultToSpeaker))
    }

    func testAudioCaptureServiceInitialStateIsIdle() {
        let service = AudioCaptureService()
        XCTAssertEqual(service.state, .idle)
    }

    func testAudioCaptureErrorDescriptionsAreNonEmptyChinese() {
        let errors: [AudioCaptureError] = [
            .permissionDenied,
            .invalidInputFormat,
            .sessionConfigurationFailed,
            .converterUnavailable,
            .engineStartFailed
        ]
        for error in errors {
            let description = error.errorDescription ?? ""
            XCTAssertFalse(description.isEmpty)
            XCTAssertTrue(description.contains("麦克风") || description.contains("音频"), description)
        }
    }
}
