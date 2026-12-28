import Foundation

/// SYNTHETIC fixtures for Xunfei V2 wire decoding tests.
/// These are NOT real Xunfei responses and contain no real credentials, sid, or recordings.
enum XunfeiV2SyntheticFixtures {
    // 官方协议形态：action/extra_func 位于 data 内；ASR 文本位于 data.cn.st.rt[].ws[].cw[].w。
    static let actionStartedOfficial = #"{"msg_type":"action","data":{"action":"started","sessionId":"synthetic-session-id","contextId":"synthetic-context-id","extra_func":{"trans":{"code":0,"type":"stream"},"tts":{"code":0}}}}"#
    static let actionEndedIdleTimeout = #"{"msg_type":"action","data":{"action":"end","code":"37005","message":"Client idle timeout"}}"#
    static let actionEndedTransUnavailable = #"{"msg_type":"action","data":{"action":"end","code":"35020","message":"synthetic unavailable"}}"#
    static let asrOfficialIntermediate = #"{"msg_type":"result","res_type":"asr","data":{"seg_id":1,"cn":{"st":{"type":"1","rt":[{"ws":[{"cw":[{"w":"What "}]},{"cw":[{"w":"is"}]}]}]}},"ls":false}}"#
    static let asrOfficialFinal = #"{"msg_type":"result","res_type":"asr","data":{"seg_id":1,"cn":{"st":{"type":"0","rt":[{"ws":[{"cw":[{"w":"What "}]},{"cw":[{"w":"is "}]},{"cw":[{"w":"mitosis?"}]}]}]}},"ls":true}}"#
    static let transOfficialFinal = #"{"msg_type":"result","res_type":"trans","data":{"segId":1,"type":"0","end":false,"src":"What is mitosis?","dst":"什么是有丝分裂？"}}"#
    static let transOfficialCompletionMarker = #"{"msg_type":"result","res_type":"trans","data":{"segId":1,"type":"0","end":true,"dst":""}}"#
    static let ttsOfficialFrameWithInvalidAudio = #"{"msg_type":"result","res_type":"tts","data":{"audio":{"not":"base64"},"text":"should be ignored"}}"#

    // 旧简化形态（保留兼容回归）。
    static let actionStarted = #"{"msg_type":"action","action":"started","extra_func":{"trans":{"code":0}}}"#
    static let actionStartedViaMsgType = #"{"msg_type":"started","extra_func":{"trans":{"code":0}}}"#
    static let actionStartedTransError = #"{"msg_type":"action","action":"started","extra_func":{"trans":{"code":10101}}}"#
    static let actionStartedMissingCode = #"{"msg_type":"action","action":"started","extra_func":{"trans":{}}}"#
    static let actionOther = #"{"msg_type":"action","action":"heartbeat"}"#

    static let asrIntermediate = #"{"res_type":"asr","data":{"seg_id":1,"type":"1","end":false,"text":"What is"}}"#
    static let asrFinalNumeric = #"{"res_type":"asr","data":{"seg_id":"1","type":0,"end":true,"text":"What is mitosis?"}}"#
    static let asrFinalStringType = #"{"res_type":"asr","data":{"seg_id":"2","type":"0","end":"true","text":"Mitosis produces body cells."}}"#
    static let asrInvalidType = #"{"res_type":"asr","data":{"seg_id":3,"type":"2","end":false,"text":"invalid type"}}"#
    static let asrMissingSeg = #"{"res_type":"asr","data":{"type":"1","text":"no seg"}}"#
    static let asrEmptyIntermediate = #"{"res_type":"asr","data":{"seg_id":4,"type":"1","end":false,"text":"   "}}"#

    static let transIntermediate = #"{"res_type":"trans","data":{"segId":"1","type":1,"end":false,"src":"What is","dst":"什么是"}}"#
    static let transFinal = #"{"res_type":"trans","data":{"segId":1,"type":"0","end":false,"src":"What is mitosis?","dst":"什么是有丝分裂？"}}"#
    static let transCompletionMarker = #"{"res_type":"trans","data":{"segId":1,"type":"0","end":true,"dst":""}}"#
    static let transCompletionMarkerWhitespace = #"{"res_type":"trans","data":{"segId":1,"type":"0","end":true,"dst":"   "}}"#
    static let transMissingSeg = #"{"res_type":"trans","data":{"dst":"没有句标识","type":"1","end":false}}"#
    static let transEmptyDst = #"{"res_type":"trans","data":{"segId":1,"type":"1","end":false,"dst":""}}"#

    static let ttsFrameWithInvalidAudio = #"{"res_type":"tts","data":{"audio":{"not":"base64"},"text":"should be ignored"}}"#
    static let unknownResType = #"{"res_type":"other","data":{"segId":1,"dst":"ignored"}}"#
    static let emptyObject = #"{}"#
    static let invalidJSON = "not-json{{{"
}
