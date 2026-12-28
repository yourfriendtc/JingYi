import XCTest
@testable import JingYi

final class XunfeiV2WireModelsTests: XCTestCase {

    func testActionStartedWithTransCodeZero() throws {
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionStartedOfficial),
            .actionStarted(transCode: 0)
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionStarted),
            .actionStarted(transCode: 0)
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionStartedViaMsgType),
            .actionStarted(transCode: 0)
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionOther),
            .actionOther(msgType: "action", action: "heartbeat")
        )
    }

    func testActionStartedNonZeroOrMissingTransCode() throws {
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionStartedTransError),
            .actionStarted(transCode: 10101)
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionStartedMissingCode),
            .actionStarted(transCode: nil)
        )
    }

    func testActionEndedCarriesServerCode() throws {
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionEndedIdleTimeout),
            .actionEnded(code: "37005")
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.actionEndedTransUnavailable),
            .actionEnded(code: "35020")
        )
    }

    func testASRFinalAndIntermediateStringAndNumericTypes() throws {
        let officialIntermediate = try XunfeiV2WireModels.decode(
            text: XunfeiV2SyntheticFixtures.asrOfficialIntermediate
        )
        XCTAssertEqual(
            officialIntermediate,
            .asr(XunfeiV2ASRFragment(sentenceKey: "seg-1", text: "What is", isFinal: false, isEnd: false))
        )
        let officialFinal = try XunfeiV2WireModels.decode(
            text: XunfeiV2SyntheticFixtures.asrOfficialFinal
        )
        XCTAssertEqual(
            officialFinal,
            .asr(XunfeiV2ASRFragment(
                sentenceKey: "seg-1",
                text: "What is mitosis?",
                isFinal: true,
                isEnd: true
            ))
        )

        let intermediate = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrIntermediate)
        XCTAssertEqual(
            intermediate,
            .asr(XunfeiV2ASRFragment(sentenceKey: "seg-1", text: "What is", isFinal: false, isEnd: false))
        )

        let finalNumeric = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrFinalNumeric)
        XCTAssertEqual(
            finalNumeric,
            .asr(XunfeiV2ASRFragment(sentenceKey: "seg-1", text: "What is mitosis?", isFinal: true, isEnd: true))
        )

        let finalString = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrFinalStringType)
        XCTAssertEqual(
            finalString,
            .asr(XunfeiV2ASRFragment(
                sentenceKey: "seg-2",
                text: "Mitosis produces body cells.",
                isFinal: true,
                isEnd: true
            ))
        )

        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrInvalidType),
            .ignored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrEmptyIntermediate),
            .ignored
        )
    }

    func testTransFinalIntermediateAndSegIDMatchesASRKey() throws {
        let asr = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrFinalNumeric)
        guard case .asr(let asrFragment) = asr else {
            return XCTFail("expected asr fragment")
        }

        let intermediate = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transIntermediate)
        XCTAssertEqual(
            intermediate,
            .trans(XunfeiV2TransFragment(
                sentenceKey: "seg-1",
                src: "What is",
                dst: "什么是",
                isFinal: false,
                isEnd: false
            ))
        )

        let officialFinal = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transOfficialFinal)
        guard case .trans(let officialTransFragment) = officialFinal else {
            return XCTFail("expected official trans fragment")
        }
        XCTAssertEqual(officialTransFragment.sentenceKey, "seg-1")
        XCTAssertEqual(officialTransFragment.dst, "什么是有丝分裂？")
        XCTAssertTrue(officialTransFragment.isFinal)
        XCTAssertFalse(officialTransFragment.isEnd)

        let final = try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transFinal)
        guard case .trans(let transFragment) = final else {
            return XCTFail("expected trans fragment")
        }
        XCTAssertEqual(transFragment.sentenceKey, "seg-1")
        XCTAssertEqual(transFragment.sentenceKey, asrFragment.sentenceKey)
        XCTAssertEqual(transFragment.dst, "什么是有丝分裂？")
        XCTAssertEqual(transFragment.src, "What is mitosis?")
        XCTAssertTrue(transFragment.isFinal)
        XCTAssertFalse(transFragment.isEnd)
        XCTAssertEqual(XunfeiV2WireModels.sentenceKey(segID: " 1 "), "seg-1")
    }

    func testCompletionMarkerEndTrueWithEmptyDstIsIgnored() throws {
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transCompletionMarker),
            .completionMarkerIgnored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transCompletionMarkerWhitespace),
            .completionMarkerIgnored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transOfficialCompletionMarker),
            .completionMarkerIgnored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transEmptyDst),
            .ignored
        )
    }

    func testTTSFrameIsIgnoredWithoutReadingAudio() throws {
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.ttsFrameWithInvalidAudio),
            .ttsIgnored
        )
        let data = try XCTUnwrap(XunfeiV2SyntheticFixtures.ttsFrameWithInvalidAudio.data(using: .utf8))
        XCTAssertEqual(try XunfeiV2WireModels.decode(data: data), .ttsIgnored)
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.ttsOfficialFrameWithInvalidAudio),
            .ttsIgnored
        )
    }

    func testInvalidJSONAndMissingSegIDIgnoredOrThrow() throws {
        XCTAssertThrowsError(try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.invalidJSON)) { error in
            XCTAssertEqual(error as? XunfeiV2WireError, .invalidMessage)
        }
        XCTAssertThrowsError(try XunfeiV2WireModels.decode(text: "")) { error in
            XCTAssertEqual(error as? XunfeiV2WireError, .invalidMessage)
        }
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.asrMissingSeg),
            .ignored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.transMissingSeg),
            .ignored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.unknownResType),
            .ignored
        )
        XCTAssertEqual(
            try XunfeiV2WireModels.decode(text: XunfeiV2SyntheticFixtures.emptyObject),
            .ignored
        )
    }

    func testControlMessageEndOnly() {
        XCTAssertEqual(XunfeiV2WireRequest.endMessage, "{\"end\":true}")
    }

    func testFlexibleTypeEndParsing() throws {
        let numericEnd = #"{"res_type":"asr","data":{"seg_id":10,"type":0,"end":1,"text":"Numeric end"}}"#
        let parsedNumeric = try XunfeiV2WireModels.decode(text: numericEnd)
        XCTAssertEqual(
            parsedNumeric,
            .asr(XunfeiV2ASRFragment(sentenceKey: "seg-10", text: "Numeric end", isFinal: true, isEnd: true))
        )

        let stringEnd = #"{"res_type":"trans","data":{"segId":10,"type":"1","end":"true","dst":"字符串结束"}}"#
        let parsedString = try XunfeiV2WireModels.decode(text: stringEnd)
        XCTAssertEqual(
            parsedString,
            .trans(XunfeiV2TransFragment(
                sentenceKey: "seg-10",
                src: nil,
                dst: "字符串结束",
                isFinal: false,
                isEnd: true
            ))
        )

        let falseEnd = #"{"res_type":"asr","data":{"seg_id":10,"type":"0","end":"0","text":"False end"}}"#
        let parsedFalse = try XunfeiV2WireModels.decode(text: falseEnd)
        XCTAssertEqual(
            parsedFalse,
            .asr(XunfeiV2ASRFragment(sentenceKey: "seg-10", text: "False end", isFinal: true, isEnd: false))
        )
    }

    func testEngineConfigurationDefaultsAndRedactedDescription() {
        let dummyAPIKey = "test-api-key"
        let configuration = XunfeiV2EngineConfiguration(
            appId: "test-app-id",
            apiKey: dummyAPIKey,
            apiSecret: "test-api-secret"
        )
        XCTAssertEqual(configuration.endpointURLString, "wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si")
        XCTAssertEqual(configuration.lang, "en")
        XCTAssertEqual(configuration.targetLang, "cn")
        XCTAssertEqual(configuration.codec, "pcm")
        XCTAssertEqual(configuration.sampleRate, 16_000)
        XCTAssertEqual(configuration.transType, "normal")
        XCTAssertFalse(configuration.useTTS)
        XCTAssertNil(configuration.transStrategy)
        XCTAssertEqual(configuration.audioInterval, 0.04, accuracy: 0.0001)
        XCTAssertEqual(configuration.pingInterval, 5.0, accuracy: 0.0001)
        XCTAssertEqual(configuration.maxQueuedAudioChunks, 38)

        let description = configuration.redactedDescription
        XCTAssertTrue(description.contains("wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"))
        XCTAssertFalse(description.contains("test-app-id"))
        XCTAssertFalse(description.contains("test-api-key"))
        XCTAssertFalse(description.contains("test-api-secret"))
        XCTAssertFalse(description.contains("signature="))
        XCTAssertFalse(description.contains("?"))
    }
}
