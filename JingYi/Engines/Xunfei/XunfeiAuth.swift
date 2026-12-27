import CryptoKit
import Foundation

enum XunfeiAuthError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case unsupportedScheme(String)
    case missingHost
    case missingPath

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "讯飞服务地址无效"
        case .unsupportedScheme(let scheme):
            return "讯飞服务地址必须使用 wss（当前：\(scheme)）"
        case .missingHost:
            return "讯飞服务地址缺少主机名"
        case .missingPath:
            return "讯飞服务地址缺少路径"
        }
    }
}

/// 讯飞 V1 鉴权占位：RFC1123 日期 + HMAC-SHA256 签名 + URL query（docs/03 §2.2）。
///
/// 注意：用户 2026-12-27 告知讯飞当前产品页为**同声传译 V2.0**；本文件的 `endpointURLString` / `host` /
/// `path` / `serviceId` 与签名方式仅为 V1 占位与 M1 合成向量，**禁止直接用于真实 adapter**。
/// V2.0 的地址、鉴权头/签名算法与 `serviceId` 待控制台 V2.0 文档确认后再实现与复核。
enum XunfeiAuth {
    static let endpointURLString = "wss://ws-api.xf-yun.com/v1/private/simult_interpretation"
    static let host = "ws-api.xf-yun.com"
    static let path = "/v1/private/simult_interpretation"
    static let serviceId = "simult_interpretation"

    /// UTC 时间，格式 `EEE, dd MMM yyyy HH:mm:ss 'GMT'`，固定 en_US_POSIX。
    static func rfc1123Date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    static func requestLine(path: String) -> String {
        "GET \(path) HTTP/1.1"
    }

    static func signatureOrigin(host: String, date: String, requestLine: String) -> String {
        "host: \(host)\ndate: \(date)\n\(requestLine)"
    }

    static func signature(apiSecret: String, signatureOrigin: String) -> String {
        let key = SymmetricKey(data: Data(apiSecret.utf8))
        let code = HMAC<SHA256>.authenticationCode(for: Data(signatureOrigin.utf8), using: key)
        return Data(code).base64EncodedString()
    }

    static func authorizationOrigin(apiKey: String, signature: String) -> String {
        "api_key=\"\(apiKey)\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(signature)\""
    }

    /// Base64(authorizationOrigin)，作为 URL query 的 `authorization` 值。
    static func authorization(apiKey: String, apiSecret: String, host: String, path: String, date: Date) -> String {
        let dateString = rfc1123Date(date)
        let origin = signatureOrigin(host: host, date: dateString, requestLine: requestLine(path: path))
        let signatureValue = signature(apiSecret: apiSecret, signatureOrigin: origin)
        let authOrigin = authorizationOrigin(apiKey: apiKey, signature: signatureValue)
        return Data(authOrigin.utf8).base64EncodedString()
    }

    /// 生成一次性的签名 URL。每次新建连接都必须重新调用（新日期 → 新签名）。
    static func signedURL(
        endpoint: URL? = nil,
        apiKey: String,
        apiSecret: String,
        date: Date,
        serviceId: String = XunfeiAuth.serviceId
    ) throws -> URL {
        let resolvedEndpoint: URL
        if let endpoint {
            resolvedEndpoint = endpoint
        } else if let defaultEndpoint = URL(string: endpointURLString) {
            resolvedEndpoint = defaultEndpoint
        } else {
            throw XunfeiAuthError.invalidEndpoint
        }

        guard let scheme = resolvedEndpoint.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
            throw XunfeiAuthError.unsupportedScheme(resolvedEndpoint.scheme ?? "")
        }
        guard let host = resolvedEndpoint.host, !host.isEmpty else {
            throw XunfeiAuthError.missingHost
        }
        guard var components = URLComponents(url: resolvedEndpoint, resolvingAgainstBaseURL: false) else {
            throw XunfeiAuthError.invalidEndpoint
        }
        let path = components.path
        guard !path.isEmpty, path != "/" else {
            throw XunfeiAuthError.missingPath
        }

        let dateString = rfc1123Date(date)
        let origin = signatureOrigin(host: host, date: dateString, requestLine: requestLine(path: path))
        let signatureValue = signature(apiSecret: apiSecret, signatureOrigin: origin)
        let authOrigin = authorizationOrigin(apiKey: apiKey, signature: signatureValue)
        let authValue = Data(authOrigin.utf8).base64EncodedString()

        var items = components.queryItems ?? []
        let managedNames: Set<String> = ["authorization", "date", "host", "serviceId"]
        items.removeAll { managedNames.contains($0.name) }
        items.append(URLQueryItem(name: "authorization", value: authValue))
        items.append(URLQueryItem(name: "date", value: dateString))
        items.append(URLQueryItem(name: "host", value: host))
        items.append(URLQueryItem(name: "serviceId", value: serviceId))

        // 不直接赋给 components.queryItems：Foundation 默认允许 query 中出现未编码的 "+"，
        // 而服务端通常把 "+" 解码为空格（base64 的 "+" 会被破坏）。这里统一严格百分号编码。
        let encodedQuery = items.map { item in
            "\(percentEncodeQueryComponent(item.name))=\(percentEncodeQueryComponent(item.value ?? ""))"
        }.joined(separator: "&")
        components.percentEncodedQuery = encodedQuery

        guard let url = components.url else {
            throw XunfeiAuthError.invalidEndpoint
        }
        return url
    }

    private static let queryUnreservedBytes: Set<UInt8> = {
        var set = Set<UInt8>()
        for byte in UInt8(65)...UInt8(90) { set.insert(byte) }      // A-Z
        for byte in UInt8(97)...UInt8(122) { set.insert(byte) }     // a-z
        for byte in UInt8(48)...UInt8(57) { set.insert(byte) }      // 0-9
        for byte in "-._~".utf8 { set.insert(byte) }
        return set
    }()

    /// 严格 RFC 3986 unreserved 百分号编码：除 `A-Z a-z 0-9 - . _ ~` 外全部编码为大写 `%XX`。
    /// 特别保证 query 参数中的 `+` 一定编码为 `%2B`（不会被服务端当成空格）。
    static func percentEncodeQueryComponent(_ value: String) -> String {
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
