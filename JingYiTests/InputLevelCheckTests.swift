import XCTest
@testable import JingYi

final class InputLevelCheckTests: XCTestCase {
    private func sineSamples(
        amplitude: Double,
        frequency: Double = 440,
        sampleRate: Double = 16_000,
        count: Int = 8_000
    ) -> [Int16] {
        (0..<count).map { index in
            let phase = 2 * Double.pi * frequency * Double(index) / sampleRate
            return Int16((amplitude * sin(phase)).rounded())
        }
    }

    // MARK: - Silence / good / full-scale

    func testSilenceIsTooQuietWithSilentFloor() {
        var accumulator = InputLevelAccumulator()
        accumulator.append(Array(repeating: Int16(0), count: 1_000))
        let metrics = accumulator.metrics

        XCTAssertEqual(metrics.sampleCount, 1_000)
        XCTAssertEqual(metrics.rmsDBFS, InputLevelThresholds.silenceFloorDBFS, accuracy: 0.0001)
        XCTAssertEqual(metrics.peakDBFS, InputLevelThresholds.silenceFloorDBFS, accuracy: 0.0001)
        XCTAssertEqual(metrics.peakFraction, 0, accuracy: 0.0001)
        XCTAssertEqual(metrics.clippingRatio, 0, accuracy: 0.0001)
        XCTAssertEqual(metrics.levelFraction, 0, accuracy: 0.0001)
        XCTAssertFalse(metrics.isClipping)
        XCTAssertEqual(metrics.classification, .tooQuiet)
        XCTAssertEqual(metrics.classification.title, "太小")
        XCTAssertTrue(metrics.classification.suggestion.contains("靠近麦克风"))
    }

    func testGoodAmplitudeSineIsClassifiedGood() {
        var accumulator = InputLevelAccumulator()
        accumulator.append(sineSamples(amplitude: 16_384))
        let metrics = accumulator.metrics

        XCTAssertEqual(metrics.sampleCount, 8_000)
        XCTAssertEqual(metrics.classification, .good)
        XCTAssertEqual(metrics.classification.title, "合适")
        XCTAssertFalse(metrics.isClipping)
        XCTAssertEqual(metrics.clippingRatio, 0, accuracy: 0.0001)
        XCTAssertLessThan(metrics.rmsDBFS, -6)
        XCTAssertGreaterThan(metrics.rmsDBFS, -12)
        XCTAssertGreaterThan(metrics.levelFraction, 0.5)
        XCTAssertLessThan(metrics.levelFraction, 1.0)
        XCTAssertTrue(metrics.rmsText.hasSuffix(" dBFS"))
        XCTAssertTrue(metrics.peakText.hasSuffix(" dBFS"))
        XCTAssertEqual(metrics.clippingRatioText, "0.00%")
        XCTAssertTrue(metrics.classification.suggestion.contains("绿色"))
        XCTAssertTrue(metrics.classification.suggestion.contains("不频繁变红"))
    }

    func testFullScaleSamplesAreTooLoudWithClipping() {
        var accumulator = InputLevelAccumulator()
        let fullScale: [Int16] = (0..<1_000).map { $0 % 2 == 0 ? Int16.max : Int16.min }
        accumulator.append(fullScale)
        let metrics = accumulator.metrics

        XCTAssertEqual(metrics.sampleCount, 1_000)
        XCTAssertEqual(metrics.peakFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(metrics.peakDBFS, 0, accuracy: 0.0001)
        XCTAssertEqual(metrics.clippingRatio, 1.0, accuracy: 0.0001)
        XCTAssertTrue(metrics.isClipping)
        XCTAssertEqual(metrics.classification, .tooLoud)
        XCTAssertEqual(metrics.classification.title, "过响（削波）")
        XCTAssertEqual(metrics.levelFraction, 1.0, accuracy: 0.0001)
        XCTAssertTrue(metrics.classification.suggestion.contains("调低麦克风灵敏度"))
        XCTAssertTrue(metrics.classification.suggestion.contains("1.0×–1.5×"))
        XCTAssertTrue(metrics.classification.suggestion.contains("2.0×"))
    }

    func testTooQuietSineIsClassifiedTooQuiet() {
        var accumulator = InputLevelAccumulator()
        accumulator.append(sineSamples(amplitude: 100))
        let metrics = accumulator.metrics

        XCTAssertLessThan(metrics.rmsDBFS, InputLevelThresholds.quietRmsDBFS)
        XCTAssertFalse(metrics.isClipping)
        XCTAssertEqual(metrics.classification, .tooQuiet)
        XCTAssertGreaterThan(metrics.levelFraction, 0)
    }

    func testGainSaturationAfterGainProcessorIsTooLoud() {
        let input = sineSamples(amplitude: 20_000)
        var baseAccumulator = InputLevelAccumulator()
        baseAccumulator.append(input)
        XCTAssertEqual(baseAccumulator.metrics.classification, .good)
        XCTAssertFalse(baseAccumulator.metrics.isClipping)

        let amplified = PCM16GainProcessor.apply(input, gain: 2.0)
        var amplifiedAccumulator = InputLevelAccumulator()
        amplifiedAccumulator.append(amplified)
        let metrics = amplifiedAccumulator.metrics

        XCTAssertTrue(metrics.isClipping)
        XCTAssertGreaterThan(metrics.clippingRatio, InputLevelThresholds.clippingRatioThreshold)
        XCTAssertEqual(metrics.classification, .tooLoud)
    }

    // MARK: - PCM16 decoding / thresholds / reset

    func testAccumulatorDecodesLittleEndianPCM16Chunk() {
        let samples: [Int16] = [0, 1, -2, 16_384, -16_384, Int16.min, Int16.max]
        let data = PCM16Chunker.pcm16LEData(from: samples)

        var fromSamples = InputLevelAccumulator()
        fromSamples.append(samples)
        var fromData = InputLevelAccumulator()
        fromData.append(pcm16LEData: data)

        XCTAssertEqual(fromData.metrics, fromSamples.metrics)
        XCTAssertEqual(fromData.sampleCount, samples.count)

        var withOddTail = InputLevelAccumulator()
        withOddTail.append(pcm16LEData: data + Data([0x7F]))
        XCTAssertEqual(withOddTail.metrics, fromSamples.metrics)

        var oddOnly = InputLevelAccumulator()
        oddOnly.append(pcm16LEData: Data([0x7F]))
        XCTAssertEqual(oddOnly.sampleCount, 0)
        XCTAssertEqual(oddOnly.metrics, InputLevelAccumulator().metrics)
    }

    func testThresholdsAreCentralizedAndConsistent() {
        XCTAssertEqual(InputLevelThresholds.checkDuration, 5.0, accuracy: 0.0001)
        XCTAssertLessThan(InputLevelThresholds.meterFloorDBFS, InputLevelThresholds.quietRmsDBFS)
        XCTAssertLessThan(InputLevelThresholds.quietRmsDBFS, InputLevelThresholds.tooLoudRmsDBFS)
        XCTAssertLessThan(InputLevelThresholds.tooLoudRmsDBFS, 0)
        XCTAssertGreaterThan(InputLevelThresholds.clippingRatioThreshold, 0)
        XCTAssertLessThan(InputLevelThresholds.clippingRatioThreshold, 1)
        XCTAssertGreaterThan(InputLevelThresholds.clipWarningPeakFraction, 0)
        XCTAssertLessThanOrEqual(InputLevelThresholds.clipWarningPeakFraction, 1)
        XCTAssertLessThan(InputLevelThresholds.silenceFloorDBFS, InputLevelThresholds.meterFloorDBFS)

        let allSuggestions = [
            InputLevelClassification.tooQuiet.suggestion,
            InputLevelClassification.good.suggestion,
            InputLevelClassification.tooLoud.suggestion
        ]
        XCTAssertTrue(allSuggestions.contains { $0.contains("1.0×–1.5×") && $0.contains("2.0×") })
        XCTAssertTrue(InputLevelClassification.good.suggestion.contains("绿色"))
        XCTAssertTrue(InputLevelClassification.good.suggestion.contains("不频繁变红"))
    }

    func testResetClearsAccumulator() {
        var accumulator = InputLevelAccumulator()
        accumulator.append(sineSamples(amplitude: 16_384))
        XCTAssertGreaterThan(accumulator.sampleCount, 0)

        accumulator.reset()
        XCTAssertEqual(accumulator.sampleCount, 0)
        XCTAssertEqual(accumulator.metrics, InputLevelAccumulator().metrics)
        XCTAssertEqual(accumulator.metrics.classification, .tooQuiet)
        XCTAssertEqual(accumulator.metrics.rmsDBFS, InputLevelThresholds.silenceFloorDBFS, accuracy: 0.0001)
    }

    func testCheckStateExposesMetricsOnlyWhileRunningOrFinished() {
        let metrics = InputLevelAccumulator().metrics
        let running = InputLevelCheckState.running(metrics)
        let finished = InputLevelCheckState.finished(metrics)

        XCTAssertTrue(running.isRunning)
        XCTAssertEqual(running.metrics, metrics)
        XCTAssertFalse(finished.isRunning)
        XCTAssertEqual(finished.metrics, metrics)
        XCTAssertFalse(InputLevelCheckState.idle.isRunning)
        XCTAssertNil(InputLevelCheckState.idle.metrics)
        XCTAssertNil(InputLevelCheckState.failed("测试失败").metrics)
    }
}
