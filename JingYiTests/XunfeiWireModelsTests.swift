import XCTest
@testable import JingYi

final class XunfeiWireModelsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func base64JSON(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        return data.base64EncodedString()
    }

    private func envelopeData(header: [String: Any], payload: [String: Any]? = nil) throws -> Data {
        var root: [String: Any] = ["header": header]
        if let payload {
            root["payload"] = payload
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    // MARK: - Request config / frames

    func testRequestConfigDefaultsAreCentralizedAndPendingVerification() {
        let config = XunfeiRequestConfig.default
        XCTAssertEqual(config.language, "en_us")
        XCTAssertEqual(config.accent, "mandarin")
        XCTAssertEqual(config.domain, "ist_ed_open")
        XCTAssertEqual(config.vto, 15_000)
        XCTAssertEqual(config.eos, 150_000)
        XCTAssertEqual(config.streamtransFrom, "en")
        XCTAssertEqual(config.streamtransTo, "cn")
        XCTAssertFalse(config.includeTTS)
        XCTAssertEqual(config.audioEncoding, "raw")
        XCTAssertEqual(config.audioSampleRate, 16_000)
        XCTAssertEqual(config.tts.vcn, "x2_xiaoguo")
        XCTAssertEqual(XunfeiFrameStatus.first.rawValue, 0)
        XCTAssertEqual(XunfeiFrameStatus.middle.rawValue, 1)
        XCTAssertEqual(XunfeiFrameStatus.last.rawValue, 2)
    }

    func testRequestFrameEncodesHeaderParameterAndPayloadForAllStatuses() throws {
        let pcm = Data([0x01, 0x02, 0x03, 0x04])

        let firstData = try XunfeiWireRequest.encodeFrame(appID: "test-app-id", pcm16k: pcm, seq: 1, status: .first)
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: firstData) as? [String: Any])
        let header = try XCTUnwrap(first["header"] as? [String: Any])
        XCTAssertEqual(header["app_id"] as? String, "test-app-id")
        XCTAssertEqual(header["status"] as? Int, 0)

        let parameter = try XCTUnwrap(first["parameter"] as? [String: Any])
        let ist = try XCTUnwrap(parameter["ist"] as? [String: Any])
        XCTAssertEqual(ist["language"] as? String, "en_us")
        XCTAssertEqual(ist["accent"] as? String, "mandarin")
        XCTAssertEqual(ist["domain"] as? String, "ist_ed_open")
        XCTAssertEqual(ist["vto"] as? Int, 15_000)
        XCTAssertEqual(ist["eos"] as? Int, 150_000)
        let streamtrans = try XCTUnwrap(parameter["streamtrans"] as? [String: Any])
        XCTAssertEqual(streamtrans["from"] as? String, "en")
        XCTAssertEqual(streamtrans["to"] as? String, "cn")
        XCTAssertNil(parameter["tts"], "默认不传 tts")

        let payload = try XCTUnwrap(first["payload"] as? [String: Any])
        let audioData = try XCTUnwrap(payload["data"] as? [String: Any])
        XCTAssertEqual(audioData["audio"] as? String, pcm.base64EncodedString())
        XCTAssertEqual(audioData["encoding"] as? String, "raw")
        XCTAssertEqual(audioData["sample_rate"] as? Int, 16_000)
        XCTAssertEqual(audioData["seq"] as? Int, 1)
        XCTAssertEqual(audioData["status"] as? Int, 0)

        let middleData = try XunfeiWireRequest.encodeFrame(appID: "test-app-id", pcm16k: Data([9]), seq: 2, status: .middle)
        let middle = try XCTUnwrap(JSONSerialization.jsonObject(with: middleData) as? [String: Any])
        XCTAssertEqual((middle["header"] as? [String: Any])?["status"] as? Int, 1)
        let middleDataDict = try XCTUnwrap((middle["payload"] as? [String: Any])?["data"] as? [String: Any])
        XCTAssertEqual(middleDataDict["status"] as? Int, 1)
        XCTAssertEqual(middleDataDict["seq"] as? Int, 2)

        let lastData = try XunfeiWireRequest.encodeFrame(appID: "test-app-id", pcm16k: Data(), seq: 3, status: .last)
        let last = try XCTUnwrap(JSONSerialization.jsonObject(with: lastData) as? [String: Any])
        XCTAssertEqual((last["header"] as? [String: Any])?["status"] as? Int, 2)
        let lastDataDict = try XCTUnwrap((last["payload"] as? [String: Any])?["data"] as? [String: Any])
        XCTAssertEqual(lastDataDict["status"] as? Int, 2)
        XCTAssertEqual(lastDataDict["audio"] as? String, "")
    }

    func testRequestFrameIncludesTTSOnlyWhenConfigured() throws {
        var config = XunfeiRequestConfig.default
        config.includeTTS = true

        let data = try XunfeiWireRequest.encodeFrame(
            appID: "test-app-id",
            pcm16k: Data([1]),
            seq: 1,
            status: .first,
            config: config
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let parameter = try XCTUnwrap(root["parameter"] as? [String: Any])
        let tts = try XCTUnwrap(parameter["tts"] as? [String: Any])
        XCTAssertEqual(tts["vcn"] as? String, "x2_xiaoguo")
        let results = try XCTUnwrap(tts["tts_results"] as? [String: Any])
        XCTAssertEqual(results["encoding"] as? String, "raw")
        XCTAssertEqual(results["sample_rate"] as? Int, 16_000)
        XCTAssertEqual(results["channels"] as? Int, 1)
        XCTAssertEqual(results["bit_depth"] as? Int, 16)
        XCTAssertEqual(results["frame_size"] as? Int, 0)
    }

    // MARK: - Response decoding

    func testDecodeRecognitionAndTranslationAndIgnoreTTS() throws {
        let recognitionJSON: [String: Any] = [
            "sn": 1,
            "ws": [["cw": [["w": "Why"], ["w": "sleep"]]]],
            "pgs": "apd",
            "rg": [0, 0],
            "sub_end": false,
            "ls": false
        ]
        let translationJSON: [String: Any] = [
            "sn": 1,
            "src": "Why sleep",
            "dst": "为什么睡眠",
            "is_final": false
        ]
        let data = try envelopeData(
            header: ["code": 0, "message": "success", "sid": "test-sid", "status": 1],
            payload: [
                "recognition_results": [
                    "text": try base64JSON(recognitionJSON),
                    "status": 1,
                    "format": "json",
                    "encoding": "utf8"
                ],
                "streamtrans_results": [
                    "text": try base64JSON(translationJSON),
                    "seq": "1",
                    "status": 1,
                    "format": "json",
                    "encoding": "utf8"
                ],
                // 故意放入不可解码的 tts_results：模型/解码器必须完全忽略，不得尝试消费音频。
                "tts_results": ["audio": "!!!not-base64-tts!!!"]
            ]
        )

        var decoder = XunfeiWireDecoder()
        let frame = try decoder.decode(data)
        XCTAssertEqual(frame.headerStatus, 1)
        XCTAssertFalse(frame.serverFinished)
        XCTAssertEqual(frame.recognition.count, 1)

        let recognition = try XCTUnwrap(frame.recognition.first)
        XCTAssertEqual(recognition.sentenceKey, "sn-1")
        XCTAssertEqual(recognition.text, "Why sleep")
        XCTAssertEqual(recognition.pgs, "apd")
        XCTAssertEqual(recognition.rg, [0, 0])
        XCTAssertFalse(recognition.isFinal)
        XCTAssertFalse(recognition.isLast)

        XCTAssertEqual(frame.translation.count, 1)
        let translation = try XCTUnwrap(frame.translation.first)
        XCTAssertEqual(translation.sentenceKey, "sn-1")
        XCTAssertEqual(translation.src, "Why sleep")
        XCTAssertEqual(translation.dst, "为什么睡眠")
        XCTAssertFalse(translation.isFinal)
    }

    func testServerFinishedAndFallbackSentenceKeysFeedAssembler() throws {
        var decoder = XunfeiWireDecoder()
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)

        // frame 1: 无 sn/seq → 识别与翻译都回退为 s1
        let rec1: [String: Any] = ["text": "Hello", "pgs": "apd"]
        let trans1: [String: Any] = ["dst": "你好", "is_final": false]
        let frame1 = try decoder.decode(try envelopeData(
            header: ["code": 0, "status": 1],
            payload: [
                "recognition_results": ["text": try base64JSON(rec1)],
                "streamtrans_results": ["text": try base64JSON(trans1)]
            ]
        ))
        XCTAssertEqual(frame1.recognition.map(\.sentenceKey), ["s1"])
        XCTAssertEqual(frame1.translation.map(\.sentenceKey), ["s1"])
        XCTAssertFalse(frame1.serverFinished)

        for fragment in frame1.recognition {
            _ = assembler.ingestRecognition(fragment, now: start)
        }
        for fragment in frame1.translation {
            _ = assembler.ingestTranslation(fragment, now: start)
        }

        // frame 2: sub_end + ls → serverFinished；翻译 is_final
        let rec2: [String: Any] = ["text": "Hello", "pgs": "apd", "sub_end": true, "ls": true]
        let trans2: [String: Any] = ["dst": "你好。", "is_final": true]
        let frame2 = try decoder.decode(try envelopeData(
            header: ["code": 0, "status": 2],
            payload: [
                "recognition_results": ["text": try base64JSON(rec2)],
                "streamtrans_results": ["text": try base64JSON(trans2)]
            ]
        ))
        XCTAssertEqual(frame2.recognition.map(\.sentenceKey), ["s1"])
        XCTAssertEqual(frame2.translation.map(\.sentenceKey), ["s1"])
        XCTAssertTrue(frame2.recognition.first?.isFinal ?? false)
        XCTAssertTrue(frame2.recognition.first?.isLast ?? false)
        XCTAssertTrue(frame2.serverFinished)

        var finalEvents: [CaptionSnapshot] = []
        for fragment in frame2.recognition {
            finalEvents += assembler.ingestRecognition(fragment, now: start.addingTimeInterval(1))
        }
        for fragment in frame2.translation {
            finalEvents += assembler.ingestTranslation(fragment, now: start.addingTimeInterval(1))
        }
        let final = try XCTUnwrap(finalEvents.first(where: \.isFinal))
        XCTAssertEqual(final.english, "Hello")
        XCTAssertEqual(final.chinese, "你好。")

        // frame 3: 新一句回退 key 变为 s2
        let rec3: [String: Any] = ["text": "Next", "sub_end": true]
        let frame3 = try decoder.decode(try envelopeData(
            header: ["code": 0, "status": 1],
            payload: ["recognition_results": ["text": try base64JSON(rec3)]]
        ))
        XCTAssertEqual(frame3.recognition.map(\.sentenceKey), ["s2"])
    }

    func testFlexibleStringAndNumericFields() throws {
        let recognitionJSON: [String: Any] = ["ws": ["Hello", "world"], "sub_end": 1]
        let translationJSON: [String: Any] = ["dst": "你好世界", "is_final": "true"]
        let data = try envelopeData(
            header: ["code": "0", "message": 123, "status": "2"],
            payload: [
                "recognition_results": ["text": try base64JSON(recognitionJSON), "status": "1", "seq": 7],
                "streamtrans_results": ["text": try base64JSON(translationJSON)]
            ]
        )

        var decoder = XunfeiWireDecoder()
        let frame = try decoder.decode(data)
        XCTAssertEqual(frame.headerStatus, 2)
        XCTAssertTrue(frame.serverFinished)
        let recognition = try XCTUnwrap(frame.recognition.first)
        XCTAssertEqual(recognition.text, "Hello world")
        XCTAssertTrue(recognition.isFinal)
        XCTAssertEqual(recognition.sentenceKey, "s1")
        let translation = try XCTUnwrap(frame.translation.first)
        XCTAssertEqual(translation.dst, "你好世界")
        XCTAssertTrue(translation.isFinal)
        XCTAssertEqual(translation.sentenceKey, "s1")

        // streamtrans_results.seq 作为句身份的兜底（字符串或数字）
        let seqPayload: [String: Any] = ["streamtrans_results": ["text": try base64JSON(["dst": "尾"]), "seq": 5]]
        let seqFrame = try decoder.decode(try envelopeData(header: ["code": 0], payload: seqPayload))
        XCTAssertEqual(seqFrame.translation.first?.sentenceKey, "sn-5")
    }

    func testDecoderResetRestartsFallbackOrdinals() throws {
        var decoder = XunfeiWireDecoder()
        let rec: [String: Any] = ["text": "A", "sub_end": true]
        let payload: [String: Any] = ["recognition_results": ["text": try base64JSON(rec)]]

        let first = try decoder.decode(try envelopeData(header: ["code": 0], payload: payload))
        XCTAssertEqual(first.recognition.first?.sentenceKey, "s1")

        decoder.reset()
        let second = try decoder.decode(try envelopeData(header: ["code": 0], payload: payload))
        XCTAssertEqual(second.recognition.first?.sentenceKey, "s1")
    }

    // MARK: - Errors

    func testBusinessCodeThrowsWithoutLeakingServerMessageOrSID() throws {
        let data = try envelopeData(header: [
            "code": 11200,
            "message": "auth failed secret-detail",
            "sid": "sid-123",
            "status": 0
        ])
        var decoder = XunfeiWireDecoder()

        XCTAssertThrowsError(try decoder.decode(data)) { error in
            guard case .business(let code, let message, let sid)? = error as? XunfeiWireError else {
                XCTFail("expected business error, got \(error)")
                return
            }
            XCTAssertEqual(code, 11200)
            XCTAssertEqual(message, "auth failed secret-detail")
            XCTAssertEqual(sid, "sid-123")
            let description = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(description.contains("11200"))
            XCTAssertFalse(description.contains("auth failed"))
            XCTAssertFalse(description.contains("sid-123"))
        }
    }

    func testInvalidFrameBase64AndResultJSONErrors() throws {
        var decoder = XunfeiWireDecoder()

        XCTAssertThrowsError(try decoder.decode(Data("not json".utf8))) { error in
            XCTAssertEqual(error as? XunfeiWireError, .invalidFrame)
        }

        let badBase64 = try envelopeData(
            header: ["code": 0],
            payload: ["recognition_results": ["text": "!!!not-base64!!!"]]
        )
        XCTAssertThrowsError(try decoder.decode(badBase64)) { error in
            XCTAssertEqual(error as? XunfeiWireError, .invalidBase64(stream: "recognition"))
        }

        let badResult = try envelopeData(
            header: ["code": 0],
            payload: ["streamtrans_results": ["text": Data("not json".utf8).base64EncodedString()]]
        )
        XCTAssertThrowsError(try decoder.decode(badResult)) { error in
            XCTAssertEqual(error as? XunfeiWireError, .invalidResultJSON(stream: "streamtrans"))
        }
    }

    func testErrorDescriptionsAreNonEmpty() {
        let errors: [XunfeiWireError] = [
            .invalidFrame,
            .invalidBase64(stream: "recognition"),
            .invalidResultJSON(stream: "streamtrans"),
            .business(code: 10001, message: "msg", sid: "sid")
        ]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }
}
