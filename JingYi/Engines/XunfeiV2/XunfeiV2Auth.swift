import CryptoKit
import Foundation

enum XunfeiV2AuthError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case unsupportedScheme(String)
    case missingHost
    case missingPath
    case invalidConfiguration(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "讯飞 V2 服务地址无效"
        case .unsupportedScheme(let scheme):
            return "讯飞 V2 服务地址必须使用 wss（当前：\(scheme)）"
        case .missingHost:
            return "讯飞 V2 服务地址缺少主机名"
        case .missingPath:
            return "讯飞 V2 服务地址缺少路径"
        case .invalidConfiguration(let reason):
            return "讯飞 V2 鉴权配置无效：\(reason)"
        }
    }
}

/// 讯飞同声传译 V2.0 鉴权查询参数（与 V1 占位完全独立）。
struct XunfeiV2AuthParams: Equatable, Sendable {
    var appId: String
    var accessKeyId: String
    var uuid: String
    var utc: String
    var lang: String
    var targetLang: String
    var codec: String
    var sampleRate: Int
    var transType: String
    var useTTS: Bool
    /// 本轮不传 `trans_strategy`；nil/空值会在查询构造时被过滤。
    var transStrategy: String?

    init(
        appId: String,
        accessKeyId: String,
        uuid: String,
        utc: String,
        lang: String = "en",
        targetLang: String = "cn",
        codec: String = "pcm",
        sampleRate: Int = 16_000,
        transType: String = "normal",
        useTTS: Bool = false,
        transStrategy: String? = nil
    ) {
        self.appId = appId
        self.accessKeyId = accessKeyId
        self.uuid = uuid
        self.utc = utc
        self.lang = lang
        self.targetLang = targetLang
        self.codec = codec
        self.sampleRate = sampleRate
        self.transType = transType
        self.useTTS = useTTS
        self.transStrategy = transStrategy
    }

    static func defaultParams(
        appId: String,
        accessKeyId: String,
        uuid: String,
        utc: String,
        lang: String = "en",
        targetLang: String = "cn",
        codec: String = "pcm",
        sampleRate: Int = 16_000,
        transType: String = "normal",
        useTTS: Bool = false,
        transStrategy: String? = nil
    ) -> XunfeiV2AuthParams {
        XunfeiV2AuthParams(
            appId: appId,
            accessKeyId: accessKeyId,
            uuid: uuid,
            utc: utc,
            lang: lang,
            targetLang: targetLang,
            codec: codec,
            sampleRate: sampleRate,
            transType: transType,
            useTTS: useTTS,
            transStrategy: transStrategy
        )
    }
}

/// 讯飞同声传译 V2.0 独立鉴权（与 V1 `XunfeiAuth` 不共享实现/字段）。
///
/// 流程：过滤空值 → key ASCII 升序 → key/value 严格 RFC3986 编码 → HMAC-SHA1(APISecret) → Base64 →
/// 追加 `signature` 查询参数。使用 CryptoKit `Insecure.SHA1`。
enum XunfeiV2Auth {
    static let endpointURLString = "wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"
    static let signatureParameterName = "signature"

    /// UTC 时间格式：`yyyy-MM-dd'T'HH:mm:ss+0000`（en_US_POSIX、UTC）。
    static func utcString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return formatter.string(from: date)
    }

    /// 过滤空值并按 key 的 UTF-8 字节 ASCII 升序排序的查询参数。
    static func queryItems(for params: XunfeiV2AuthParams) -> [(name: String, value: String)] {
        var pairs: [(name: String, value: String)] = []

        func add(_ name: String, _ rawValue: String) {
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            pairs.append((name: name, value: value))
        }

        add("appId", params.appId)
        add("accessKeyId", params.accessKeyId)
        add("uuid", params.uuid)
        add("utc", params.utc)
        add("lang", params.lang)
        add("target_lang", params.targetLang)
        add("codec", params.codec)
        add("samplerate", String(params.sampleRate))
        add("trans_type", params.transType)
        add("use_tts", params.useTTS ? "true" : "false")
        if let transStrategy = params.transStrategy {
            add("trans_strategy", transStrategy)
        }

        return pairs.sorted { lhs, rhs in
            lhs.name.utf8.lexicographicallyPrecedes(rhs.name.utf8)
        }
    }

    static func canonicalQuery(for params: XunfeiV2AuthParams) -> String {
        queryItems(for: params)
            .map { "\(percentEncode($0.name))=\(percentEncode($0.value))" }
            .joined(separator: "&")
    }

    /// Base64(HMAC-SHA1(key: apiSecret, data: canonicalQuery UTF-8))。
    static func signature(canonicalQuery: String, apiSecret: String) -> String {
        let key = SymmetricKey(data: Data(apiSecret.utf8))
        let code = HMAC<Insecure.SHA1>.authenticationCode(
            for: Data(canonicalQuery.utf8),
            using: key
        )
        return Data(code).base64EncodedString()
    }

    static func signedURL(
        endpoint: URL? = nil,
        params: XunfeiV2AuthParams,
        apiSecret: String
    ) throws -> URL {
        let resolvedEndpoint: URL
        if let endpoint {
            resolvedEndpoint = endpoint
        } else if let defaultEndpoint = URL(string: endpointURLString) {
            resolvedEndpoint = defaultEndpoint
        } else {
            throw XunfeiV2AuthError.invalidEndpoint
        }

        guard let scheme = resolvedEndpoint.scheme?.lowercased(), scheme == "wss" else {
            throw XunfeiV2AuthError.unsupportedScheme(resolvedEndpoint.scheme ?? "")
        }
        guard let host = resolvedEndpoint.host, !host.isEmpty else {
            throw XunfeiV2AuthError.missingHost
        }
        guard var components = URLComponents(url: resolvedEndpoint, resolvingAgainstBaseURL: false) else {
            throw XunfeiV2AuthError.invalidEndpoint
        }
        let path = components.path
        guard !path.isEmpty, path != "/" else {
            throw XunfeiV2AuthError.missingPath
        }

        let canonical = canonicalQuery(for: params)
        guard !canonical.isEmpty else {
            throw XunfeiV2AuthError.invalidConfiguration("缺少必要查询参数")
        }
        let signatureValue = signature(canonicalQuery: canonical, apiSecret: apiSecret)
        components.percentEncodedQuery = canonical + "&\(signatureParameterName)=" + percentEncode(signatureValue)

        guard let url = components.url else {
            throw XunfeiV2AuthError.invalidEndpoint
        }
        return url
    }

    /// 脱敏描述：只保留 endpoint（不含 query/密钥/uuid）。
    static func redactedURLDescription(endpoint: URL? = nil) -> String {
        if let endpoint,
           var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            components.query = nil
            components.percentEncodedQuery = nil
            if let base = components.url?.absoluteString {
                return base + "（参数已脱敏）"
            }
        }
        return endpointURLString + "（参数已脱敏）"
    }

    private static let queryUnreservedBytes: Set<UInt8> = {
        var set = Set<UInt8>()
        for byte in UInt8(65)...UInt8(90) { set.insert(byte) }
        for byte in UInt8(97)...UInt8(122) { set.insert(byte) }
        for byte in UInt8(48)...UInt8(57) { set.insert(byte) }
        for byte in "-._~".utf8 { set.insert(byte) }
        return set
    }()

    /// 严格 RFC3986 unreserved 编码：除 `A-Z a-z 0-9 - . _ ~` 外全部编码为大写 `%XX`。
    static func percentEncode(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if queryUnreservedBytes.contains(byte) {
                result.unicodeScalars.append(UnicodeScalar(byte))
            } else {
                result += String(format: "%%%02X", Int(byte))
            }
        }
        return result
    }
}
