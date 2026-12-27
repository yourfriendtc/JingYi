import Foundation

enum LLMConfigurationError: Error, Equatable, LocalizedError {
    case emptyBaseURL
    case invalidURL
    case unsupportedScheme(String)
    case missingHost

    var errorDescription: String? {
        switch self {
        case .emptyBaseURL:
            return "AI 服务地址为空，请在设置中填写 Base URL"
        case .invalidURL:
            return "AI 服务地址格式无效"
        case .unsupportedScheme(let scheme):
            return "AI 服务地址必须使用 https（当前：\(scheme)）"
        case .missingHost:
            return "AI 服务地址缺少主机名"
        }
    }
}

/// 将用户填写的 Base URL 归一化为 OpenAI 兼容的 `/chat/completions` 地址（docs/03 §3.1）。
enum LLMURLNormalizer {
    /// - Parameter allowInsecureHTTP: 仅用于 DEBUG 的本地 mock server；正式配置必须为 false。
    static func chatCompletionsURL(
        from baseURL: String,
        allowInsecureHTTP: Bool = false
    ) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LLMConfigurationError.emptyBaseURL
        }
        guard var components = URLComponents(string: trimmed) else {
            throw LLMConfigurationError.invalidURL
        }
        guard let rawScheme = components.scheme?.lowercased(), !rawScheme.isEmpty else {
            throw LLMConfigurationError.invalidURL
        }
        if rawScheme == "http" {
            guard allowInsecureHTTP else {
                throw LLMConfigurationError.unsupportedScheme(rawScheme)
            }
        } else if rawScheme != "https" {
            throw LLMConfigurationError.unsupportedScheme(rawScheme)
        }
        guard let host = components.host, !host.isEmpty else {
            throw LLMConfigurationError.missingHost
        }
        components.scheme = rawScheme

        var path = components.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        if path == "/" {
            path = ""
        }

        if path.hasSuffix("/chat/completions") {
            components.path = path
        } else if path.isEmpty {
            components.path = "/chat/completions"
        } else {
            components.path = path + "/chat/completions"
        }

        guard let url = components.url else {
            throw LLMConfigurationError.invalidURL
        }
        return url
    }
}
