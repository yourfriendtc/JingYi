import Foundation

/// 讯飞同声传译 V2.0 引擎配置（独立于 V1 占位配置）。
struct XunfeiV2EngineConfiguration: Equatable, Sendable {
    var endpointURLString: String
    var appId: String
    var apiKey: String
    var apiSecret: String
    var lang: String
    var targetLang: String
    var codec: String
    var sampleRate: Int
    var transType: String
    var useTTS: Bool
    /// 本轮不传 `trans_strategy`；nil/空值不进入查询参数。
    var transStrategy: String?
    var audioInterval: TimeInterval
    var pingInterval: TimeInterval
    var maxQueuedAudioChunks: Int
    var handshakeTimeout: TimeInterval
    var finishTimeout: TimeInterval

    init(
        endpointURLString: String = XunfeiV2Auth.endpointURLString,
        appId: String,
        apiKey: String,
        apiSecret: String,
        lang: String = "en",
        targetLang: String = "cn",
        codec: String = "pcm",
        sampleRate: Int = 16_000,
        transType: String = "normal",
        useTTS: Bool = false,
        transStrategy: String? = nil,
        audioInterval: TimeInterval = 0.04,
        pingInterval: TimeInterval = 5.0,
        maxQueuedAudioChunks: Int = 38,
        handshakeTimeout: TimeInterval = 10.0,
        finishTimeout: TimeInterval = 1.0
    ) {
        self.endpointURLString = endpointURLString
        self.appId = appId
        self.apiKey = apiKey
        self.apiSecret = apiSecret
        self.lang = lang
        self.targetLang = targetLang
        self.codec = codec
        self.sampleRate = sampleRate
        self.transType = transType
        self.useTTS = useTTS
        self.transStrategy = transStrategy
        self.audioInterval = max(0, audioInterval)
        self.pingInterval = max(0, pingInterval)
        self.maxQueuedAudioChunks = max(1, maxQueuedAudioChunks)
        self.handshakeTimeout = max(0, handshakeTimeout)
        self.finishTimeout = max(0, finishTimeout)
    }

    /// 仅包含 endpoint 与协议参数，不含 apiKey/apiSecret/appId/uuid/完整 query。
    var redactedDescription: String {
        "\(endpointURLString)（lang=\(lang)→\(targetLang)，codec=\(codec)，samplerate=\(sampleRate)，trans_type=\(transType)，use_tts=\(useTTS)）"
    }
}

/// V2 控制文本消息常量（仅结束消息；空闲心跳使用 WebSocket 协议级 ping）。
enum XunfeiV2WireRequest {
    static let endMessage = "{\"end\":true}"
}

enum XunfeiV2WireError: Error, Equatable, LocalizedError {
    case invalidMessage
    case missingSegID
    case invalidSegmentType(String?)
    case invalidEndFlag

    var errorDescription: String? {
        switch self {
        case .invalidMessage:
            return "字幕服务返回了无法解析的消息"
        case .missingSegID:
            return "字幕服务消息缺少句标识"
        case .invalidSegmentType:
            return "字幕服务消息的句类型无效"
        case .invalidEndFlag:
            return "字幕服务消息的结束标记无效"
        }
    }
}

/// V2 识别片段（`res_type=asr`）；`sentenceKey` 由 `data.seg_id` 归一化。
struct XunfeiV2ASRFragment: Equatable, Sendable {
    let sentenceKey: String
    let text: String
    /// `type "0"/0` 为最终；`"1"/1` 为中间。
    let isFinal: Bool
    /// `data.end == true`。
    let isEnd: Bool
}

/// V2 翻译片段（`res_type=trans`）；`sentenceKey` 由 `data.segId` 归一化。
struct XunfeiV2TransFragment: Equatable, Sendable {
    let sentenceKey: String
    let src: String?
    let dst: String
    /// `type "0"/0` 为最终；`"1"/1` 为中间。
    let isFinal: Bool
    /// `data.end == true`。
    let isEnd: Bool
}

enum XunfeiV2DecodedMessage: Equatable, Sendable {
    case actionStarted(transCode: Int?)
    case actionEnded(code: String?)
    case actionOther(msgType: String?, action: String?)
    case asr(XunfeiV2ASRFragment)
    case trans(XunfeiV2TransFragment)
    case ttsIgnored
    case completionMarkerIgnored
    case ignored
}

/// 讯飞同声传译 V2.0 响应模型（独立于 V1 响应模型与请求帧，不复用 V1 wire 字段）。
///
/// - 官方首帧 `msg_type=action` + `data.action=started` + `data.extra_func.trans.code`，异常首帧 `data.action=end` + `data.code`；
/// - 兼容旧合成 fixture 的 `msg_type=started` 与根级字段；
/// - `res_type=tts` 在读取 `data` 之前直接忽略，绝不读取音频字段；
/// - 官方 ASR：`data.seg_id`、`data.cn.st.type`（`"0"` 最终 / `"1"` 中间）、`data.cn.st.rt[].ws[].cw[].w`、`data.ls`；
/// - 官方翻译：`data.segId`、`data.type`（0 最终 / 1 中间）、`data.end`，`end==true` 且 `dst` 为空是仅完成标记，整帧忽略；
/// - ASR 仍兼容旧合成 fixture 的扁平 `data.type/text/end`。
enum XunfeiV2WireModels {
    static func sentenceKey(segID: String) -> String {
        "seg-\(segID.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    static func decode(text: String) throws -> XunfeiV2DecodedMessage {
        guard let data = text.data(using: .utf8) else {
            throw XunfeiV2WireError.invalidMessage
        }
        return try decode(data: data)
    }

    static func decode(data: Data) throws -> XunfeiV2DecodedMessage {
        guard let rootObject = try? JSONSerialization.jsonObject(with: data),
              let root = rootObject as? [String: Any] else {
            throw XunfeiV2WireError.invalidMessage
        }

        let msgType = stringValue(root["msg_type"])
        let dataObject = root["data"] as? [String: Any]
        if msgType == "action" {
            // 官方首帧：{"msg_type":"action","data":{"action":"started","extra_func":{"trans":{"code":0}}}}
            let action = stringValue(dataObject?["action"]) ?? stringValue(root["action"])
            if action == "started" {
                let extra = dataObject?["extra_func"] ?? root["extra_func"]
                return .actionStarted(transCode: transCode(from: extra))
            }
            if action == "end" {
                let code = stringValue(dataObject?["code"]) ?? stringValue(root["code"])
                return .actionEnded(code: code)
            }
            return .actionOther(msgType: msgType, action: action)
        }
        if msgType == "started" {
            // 兼容旧合成 fixture 的简化形态。
            let extra = dataObject?["extra_func"] ?? root["extra_func"]
            return .actionStarted(transCode: transCode(from: extra))
        }

        guard let resType = stringValue(root["res_type"])?.lowercased() else {
            return .ignored
        }
        if resType == "tts" {
            // 完全忽略 TTS：在解析 data 之前返回，不读取任何音频字段。
            return .ttsIgnored
        }
        guard let dataObject = dataObject else {
            return .ignored
        }

        switch resType {
        case "asr":
            guard let segID = normalizedSegID(dataObject["seg_id"]), !segID.isEmpty else {
                return .ignored
            }
            let cn = dataObject["cn"] as? [String: Any]
            let st = cn?["st"] as? [String: Any]
            let typeValue = st?["type"] ?? dataObject["type"]
            guard let isFinal = segmentFinalFlag(typeValue) else {
                return .ignored
            }
            let isEnd = boolValue(dataObject["ls"]) ?? boolValue(dataObject["end"]) ?? false
            let nestedText = asrText(from: st?["rt"])
            let flatText = (stringValue(dataObject["text"]) ?? stringValue(dataObject["src"]) ?? "")
            let text = (nestedText.isEmpty ? flatText : nestedText)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty && !isFinal {
                return .ignored
            }
            return .asr(XunfeiV2ASRFragment(
                sentenceKey: sentenceKey(segID: segID),
                text: text,
                isFinal: isFinal,
                isEnd: isEnd
            ))

        case "trans":
            guard let segID = normalizedSegID(dataObject["segId"]), !segID.isEmpty else {
                return .ignored
            }
            guard let isFinal = segmentFinalFlag(dataObject["type"]) else {
                return .ignored
            }
            let isEnd = boolValue(dataObject["end"]) ?? false
            let dst = (stringValue(dataObject["dst"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isEnd && dst.isEmpty {
                return .completionMarkerIgnored
            }
            if dst.isEmpty {
                return .ignored
            }
            let src = stringValue(dataObject["src"])
            return .trans(XunfeiV2TransFragment(
                sentenceKey: sentenceKey(segID: segID),
                src: src,
                dst: dst,
                isFinal: isFinal,
                isEnd: isEnd
            ))

        default:
            return .ignored
        }
    }

    // MARK: - Flexible JSON helpers

    private static func asrText(from value: Any?) -> String {
        guard let rtList = value as? [Any] else { return "" }
        var text = ""
        for rtAny in rtList {
            guard let rtItem = rtAny as? [String: Any],
                  let wsList = rtItem["ws"] as? [Any] else { continue }
            for wsAny in wsList {
                guard let wsItem = wsAny as? [String: Any],
                      let cwList = wsItem["cw"] as? [Any] else { continue }
                for cwAny in cwList {
                    guard let cwItem = cwAny as? [String: Any],
                          let word = stringValue(cwItem["w"]) else { continue }
                    text += word
                }
            }
        }
        return text
    }

    private static func transCode(from value: Any?) -> Int? {
        guard let extra = value as? [String: Any],
              let trans = extra["trans"] as? [String: Any] else {
            return nil
        }
        return intValue(trans["code"])
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let intValue = value as? Int { return intValue }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String {
            return Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func normalizedSegID(_ value: Any?) -> String? {
        if let intValue = value as? Int { return String(intValue) }
        if let number = value as? NSNumber { return String(number.intValue) }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func segmentFinalFlag(_ value: Any?) -> Bool? {
        guard let intValue = intValue(value) else { return nil }
        switch intValue {
        case 0:
            return true
        case 1:
            return false
        default:
            return nil
        }
    }

    private static func boolValue(_ value: Any?) -> Bool? {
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
}
