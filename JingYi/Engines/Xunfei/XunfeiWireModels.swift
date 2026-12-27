import Foundation

// MARK: - 请求配置（V1 占位值；当前产品页为同声传译 V2.0，真实 adapter 前必须按控制台 V2.0 文档重写）

/// TTS 仅作为协议占位：若真实控制台要求必传才填写；无论如何客户端都完全丢弃 `tts_results`，不播放、不写文件。
struct XunfeiTTSConfig: Equatable, Sendable {
    var vcn: String = "x2_xiaoguo"
    var encoding: String = "raw"
    var sampleRate: Int = 16_000
    var channels: Int = 1
    var bitDepth: Int = 16
    var frameSize: Int = 0
}

/// 讯飞同声传译 V1 请求参数占位（**禁止直接用于真实 adapter**）。
///
/// 用户 2026-12-27 告知：讯飞当前产品页为**同声传译 V2.0**。真实 adapter 实现前必须以控制台
/// V2.0 文档确认 endpoint / serviceId / 鉴权方式 / `ist.*`、`streamtrans.*`、`tts` 是否必传 /
/// 响应 JSON 字段与 `sentenceKey` 映射；本文件的 `language`、`accent`、`domain`、`streamtransFrom/To`
/// 等只是 V1 公开示例占位，不得照抄进真实连接。全部参数「待验证」。
/// M2 离线阶段不接真实接口，仅固化字段位置与帧状态机（0 首帧 / 1 中间帧 / 2 末帧）。
struct XunfeiRequestConfig: Equatable, Sendable {
    var language: String = "en_us"            // 待验证
    var accent: String = "mandarin"           // 待验证
    var domain: String = "ist_ed_open"        // 待验证
    var vto: Int = 15_000                     // 待验证
    var eos: Int = 150_000                    // 待验证
    var streamtransFrom: String = "en"        // 待验证
    var streamtransTo: String = "cn"          // 待验证
    var includeTTS: Bool = false              // 能省则省；必传时再置 true
    var tts: XunfeiTTSConfig = XunfeiTTSConfig()
    var audioEncoding: String = "raw"
    var audioSampleRate: Int = 16_000

    static let `default` = XunfeiRequestConfig()
}

enum XunfeiFrameStatus: Int, Sendable, Equatable {
    case first = 0
    case middle = 1
    case last = 2
}

// MARK: - 请求帧（Codable，显式 wire key）

struct XunfeiRequestFrame: Encodable, Equatable, Sendable {
    struct Header: Encodable, Equatable, Sendable {
        let appID: String
        let status: Int

        enum CodingKeys: String, CodingKey {
            case appID = "app_id"
            case status
        }
    }

    struct Parameter: Encodable, Equatable, Sendable {
        struct IST: Encodable, Equatable, Sendable {
            let language: String
            let accent: String
            let domain: String
            let vto: Int
            let eos: Int
        }

        struct StreamTrans: Encodable, Equatable, Sendable {
            let from: String
            let to: String
        }

        struct TTS: Encodable, Equatable, Sendable {
            let vcn: String
            let ttsResults: TTSResults

            enum CodingKeys: String, CodingKey {
                case vcn
                case ttsResults = "tts_results"
            }
        }

        struct TTSResults: Encodable, Equatable, Sendable {
            let encoding: String
            let sampleRate: Int
            let channels: Int
            let bitDepth: Int
            let frameSize: Int

            enum CodingKeys: String, CodingKey {
                case encoding
                case sampleRate = "sample_rate"
                case channels
                case bitDepth = "bit_depth"
                case frameSize = "frame_size"
            }
        }

        let ist: IST
        let streamtrans: StreamTrans
        let tts: TTS?
    }

    struct Payload: Encodable, Equatable, Sendable {
        struct AudioData: Encodable, Equatable, Sendable {
            let audio: String
            let encoding: String
            let sampleRate: Int
            let seq: Int
            let status: Int

            enum CodingKeys: String, CodingKey {
                case audio
                case encoding
                case sampleRate = "sample_rate"
                case seq
                case status
            }
        }

        let data: AudioData
    }

    let header: Header
    let parameter: Parameter
    let payload: Payload
}

enum XunfeiWireRequest {
    static func frame(
        appID: String,
        pcm16k: Data,
        seq: Int,
        status: XunfeiFrameStatus,
        config: XunfeiRequestConfig = .default
    ) -> XunfeiRequestFrame {
        let tts: XunfeiRequestFrame.Parameter.TTS? = config.includeTTS
            ? XunfeiRequestFrame.Parameter.TTS(
                vcn: config.tts.vcn,
                ttsResults: .init(
                    encoding: config.tts.encoding,
                    sampleRate: config.tts.sampleRate,
                    channels: config.tts.channels,
                    bitDepth: config.tts.bitDepth,
                    frameSize: config.tts.frameSize
                )
            )
            : nil

        return XunfeiRequestFrame(
            header: .init(appID: appID, status: status.rawValue),
            parameter: .init(
                ist: .init(
                    language: config.language,
                    accent: config.accent,
                    domain: config.domain,
                    vto: config.vto,
                    eos: config.eos
                ),
                streamtrans: .init(from: config.streamtransFrom, to: config.streamtransTo),
                tts: tts
            ),
            payload: .init(
                data: .init(
                    audio: pcm16k.base64EncodedString(),
                    encoding: config.audioEncoding,
                    sampleRate: config.audioSampleRate,
                    seq: seq,
                    status: status.rawValue
                )
            )
        )
    }

    static func encodeFrame(
        appID: String,
        pcm16k: Data,
        seq: Int,
        status: XunfeiFrameStatus,
        config: XunfeiRequestConfig = .default
    ) throws -> Data {
        try JSONEncoder().encode(frame(appID: appID, pcm16k: pcm16k, seq: seq, status: status, config: config))
    }
}

// MARK: - 响应信封 / 文本结果（tts_results 完全忽略）

struct XunfeiResponseEnvelope: Decodable, Equatable, Sendable {
    let header: XunfeiResponseHeader
    let payload: XunfeiResponsePayload?
}

struct XunfeiResponseHeader: Decodable, Equatable, Sendable {
    let code: Int
    let message: String?
    let sid: String?
    let status: Int?

    enum CodingKeys: String, CodingKey {
        case code, message, sid, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let code = XunfeiFlexibleDecode.int(container, forKey: .code) else {
            throw DecodingError.keyNotFound(
                CodingKeys.code,
                DecodingError.Context(codingPath: container.codingPath, debugDescription: "header.code missing")
            )
        }
        self.code = code
        self.message = XunfeiFlexibleDecode.string(container, forKey: .message)
        self.sid = XunfeiFlexibleDecode.string(container, forKey: .sid)
        self.status = XunfeiFlexibleDecode.int(container, forKey: .status)
    }
}

struct XunfeiResponsePayload: Decodable, Equatable, Sendable {
    let recognitionResults: XunfeiTextResultPayload?
    let streamtransResults: XunfeiTextResultPayload?

    // 故意不包含 TTS 音频字段：不读取、不解码、不消费任何 TTS 音频。
    enum CodingKeys: String, CodingKey {
        case recognitionResults = "recognition_results"
        case streamtransResults = "streamtrans_results"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.recognitionResults = try? container.decodeIfPresent(XunfeiTextResultPayload.self, forKey: .recognitionResults)
        self.streamtransResults = try? container.decodeIfPresent(XunfeiTextResultPayload.self, forKey: .streamtransResults)
    }
}

struct XunfeiTextResultPayload: Decodable, Equatable, Sendable {
    let text: String?
    let status: Int?
    let format: String?
    let encoding: String?
    let seq: String?

    enum CodingKeys: String, CodingKey {
        case text, status, format, encoding, seq
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try? container.decodeIfPresent(String.self, forKey: .text)
        self.status = XunfeiFlexibleDecode.int(container, forKey: .status)
        self.format = try? container.decodeIfPresent(String.self, forKey: .format)
        self.encoding = try? container.decodeIfPresent(String.self, forKey: .encoding)
        self.seq = XunfeiFlexibleDecode.string(container, forKey: .seq)
    }
}

enum XunfeiWireError: Error, Equatable, LocalizedError {
    case invalidFrame
    case invalidBase64(stream: String)
    case invalidResultJSON(stream: String)
    /// 业务错误：message/sid 仅保留给 DEBUG 日志，不直接暴露到 UI 或错误描述。
    case business(code: Int, message: String, sid: String?)

    var errorDescription: String? {
        switch self {
        case .invalidFrame:
            return "字幕服务返回了无法解析的消息"
        case .invalidBase64(let stream):
            return "字幕服务返回了无效的 \(stream) 数据"
        case .invalidResultJSON(let stream):
            return "字幕服务返回了无效的 \(stream) 结果"
        case .business(let code, _, _):
            return "字幕服务返回错误（code \(code)）"
        }
    }
}

// MARK: - 归一化解码结果

struct XunfeiDecodedFrame: Equatable, Sendable {
    var headerStatus: Int?
    var recognition: [XunfeiRecognitionFragment]
    var translation: [XunfeiTranslationFragment]
    var serverFinished: Bool
}

/// 响应帧 → 归一化 fragment 骨架解码器。
///
/// **待验证**：真实响应 JSON 字段（`ws`/`pgs`/`rg`/`sub_end`/`ls`、`src`/`dst`/`is_final`、
/// 句身份 `sn`/`seq` 的实际含义）尚未经真实控制台/脱敏 fixture 验证。当前规则：
/// - 识别/翻译句身份优先取内部 JSON 的 `sn`（Int 或数字字符串）→ `"sn-N"`；
/// - 缺省时按句序回退为 `"s1"`、`"s2"`...（识别在 `sub_end`/`ls` 后递增，翻译在 `is_final` 后递增；
///   两路并行且按序时回退 key 可对齐）；
/// - 结构变化或真实 fixture 到手后必须回来复核并修正本文件与测试。
struct XunfeiWireDecoder {
    private var nextRecognitionOrdinal = 1
    private var activeRecognitionKey: String?
    private var nextTranslationOrdinal = 1
    private var activeTranslationKey: String?

    mutating func reset() {
        nextRecognitionOrdinal = 1
        activeRecognitionKey = nil
        nextTranslationOrdinal = 1
        activeTranslationKey = nil
    }

    mutating func decode(_ data: Data) throws -> XunfeiDecodedFrame {
        let envelope: XunfeiResponseEnvelope
        do {
            envelope = try JSONDecoder().decode(XunfeiResponseEnvelope.self, from: data)
        } catch {
            throw XunfeiWireError.invalidFrame
        }

        if envelope.header.code != 0 {
            throw XunfeiWireError.business(
                code: envelope.header.code,
                message: envelope.header.message ?? "",
                sid: envelope.header.sid
            )
        }

        var frame = XunfeiDecodedFrame(
            headerStatus: envelope.header.status,
            recognition: [],
            translation: [],
            serverFinished: envelope.header.status == 2
        )

        guard let payload = envelope.payload else {
            return frame
        }
        if let recognitionPayload = payload.recognitionResults {
            frame.recognition = try decodeRecognition(recognitionPayload)
            if frame.recognition.contains(where: { $0.isLast }) {
                frame.serverFinished = true
            }
        }
        if let translationPayload = payload.streamtransResults {
            frame.translation = try decodeTranslation(translationPayload)
        }
        return frame
    }

    // MARK: - Recognition

    private mutating func decodeRecognition(_ payload: XunfeiTextResultPayload) throws -> [XunfeiRecognitionFragment] {
        guard let encoded = payload.text, !encoded.isEmpty else { return [] }
        guard let decoded = Data(base64Encoded: encoded) else {
            throw XunfeiWireError.invalidBase64(stream: "recognition")
        }
        guard let root = try? JSONSerialization.jsonObject(with: decoded) else {
            throw XunfeiWireError.invalidResultJSON(stream: "recognition")
        }
        let objects = try Self.jsonObjects(from: root, stream: "recognition")
        var fragments: [XunfeiRecognitionFragment] = []

        for object in objects {
            let text = Self.extractRecognitionText(from: object)
            let pgs = object["pgs"] as? String
            let rg = Self.extractIntArray(object["rg"])
            let isFinal = Self.extractBool(object["sub_end"]) ?? Self.extractBool(object["is_final"]) ?? false
            let isLast = Self.extractBool(object["ls"]) ?? false
            let sn = Self.extractInt(object["sn"]) ?? Self.extractInt(object["seq"])
            let key = resolveRecognitionKey(sn: sn, isFinal: isFinal || isLast)
            fragments.append(XunfeiRecognitionFragment(
                sentenceKey: key,
                text: text,
                pgs: pgs,
                rg: rg,
                isFinal: isFinal,
                isLast: isLast
            ))
        }
        return fragments
    }

    private mutating func resolveRecognitionKey(sn: Int?, isFinal: Bool) -> String {
        let key: String
        if let sn {
            key = "sn-\(sn)"
        } else {
            if activeRecognitionKey == nil {
                activeRecognitionKey = "s\(nextRecognitionOrdinal)"
                nextRecognitionOrdinal += 1
            }
            key = activeRecognitionKey ?? "s\(nextRecognitionOrdinal)"
        }
        activeRecognitionKey = isFinal ? nil : key
        return key
    }

    // MARK: - Translation

    private mutating func decodeTranslation(_ payload: XunfeiTextResultPayload) throws -> [XunfeiTranslationFragment] {
        guard let encoded = payload.text, !encoded.isEmpty else { return [] }
        guard let decoded = Data(base64Encoded: encoded) else {
            throw XunfeiWireError.invalidBase64(stream: "streamtrans")
        }
        guard let root = try? JSONSerialization.jsonObject(with: decoded) else {
            throw XunfeiWireError.invalidResultJSON(stream: "streamtrans")
        }
        let objects = try Self.jsonObjects(from: root, stream: "streamtrans")
        let envelopeSeq = payload.seq.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        var fragments: [XunfeiTranslationFragment] = []

        for object in objects {
            let src = object["src"] as? String
            let dst = object["dst"] as? String ?? ""
            let isFinal = Self.extractBool(object["is_final"]) ?? Self.extractBool(object["isFinal"]) ?? false
            let sn = Self.extractInt(object["sn"]) ?? Self.extractInt(object["seq"]) ?? envelopeSeq
            let key = resolveTranslationKey(sn: sn, isFinal: isFinal)
            fragments.append(XunfeiTranslationFragment(
                sentenceKey: key,
                src: src,
                dst: dst,
                isFinal: isFinal
            ))
        }
        return fragments
    }

    private mutating func resolveTranslationKey(sn: Int?, isFinal: Bool) -> String {
        let key: String
        if let sn {
            key = "sn-\(sn)"
        } else {
            if activeTranslationKey == nil {
                activeTranslationKey = "s\(nextTranslationOrdinal)"
                nextTranslationOrdinal += 1
            }
            key = activeTranslationKey ?? "s\(nextTranslationOrdinal)"
        }
        activeTranslationKey = isFinal ? nil : key
        return key
    }

    // MARK: - Flexible JSON helpers

    private static func jsonObjects(from root: Any, stream: String) throws -> [[String: Any]] {
        if let single = root as? [String: Any] {
            return [single]
        }
        if let array = root as? [Any] {
            var objects: [[String: Any]] = []
            for element in array {
                guard let object = element as? [String: Any] else {
                    throw XunfeiWireError.invalidResultJSON(stream: stream)
                }
                objects.append(object)
            }
            return objects
        }
        throw XunfeiWireError.invalidResultJSON(stream: stream)
    }

    /// 识别文本提取：支持简化 `text` 字段与讯飞常见的 `ws` 词列表（`[{"cw":[{"w": ...}]}]` / `[String]`）。
    private static func extractRecognitionText(from object: [String: Any]) -> String {
        if let text = object["text"] as? String {
            return text
        }
        guard let ws = object["ws"] else { return "" }
        if let strings = ws as? [String] {
            return strings.joined(separator: " ")
        }
        if let entries = ws as? [[String: Any]] {
            var words: [String] = []
            for entry in entries {
                if let cw = entry["cw"] as? [[String: Any]] {
                    for item in cw {
                        if let word = item["w"] as? String {
                            words.append(word)
                        }
                    }
                } else if let text = entry["text"] as? String {
                    words.append(text)
                }
            }
            return words.joined(separator: " ")
        }
        return ""
    }

    private static func extractInt(_ value: Any?) -> Int? {
        if let intValue = value as? Int { return intValue }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func extractBool(_ value: Any?) -> Bool? {
        if let boolValue = value as? Bool { return boolValue }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1":
                return true
            case "false", "0":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func extractIntArray(_ value: Any?) -> [Int]? {
        guard let array = value as? [Any] else { return nil }
        var result: [Int] = []
        for element in array {
            guard let intValue = extractInt(element) else { return nil }
            result.append(intValue)
        }
        return result
    }
}

// MARK: - 宽松标量解码

private enum XunfeiFlexibleDecode {
    static func int<K: CodingKey>(_ container: KeyedDecodingContainer<K>, forKey key: K) -> Int? {
        if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
            return value
        }
        if let string = try? container.decodeIfPresent(String.self, forKey: key) {
            return Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    static func string<K: CodingKey>(_ container: KeyedDecodingContainer<K>, forKey key: K) -> String? {
        if let value = try? container.decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) {
            return String(intValue)
        }
        return nil
    }
}
