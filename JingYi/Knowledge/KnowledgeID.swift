import Foundation

/// 知识库全局 ID 构造：命名空间 + 组件转义，保证跨包 / 跨格式 / doc 与 chunk 之间无歧义。
///
/// ID 由命名空间与编码后的组件以 `/` 连接；组件编码只保留 RFC 3986 unreserved 字符
/// `A-Z a-z 0-9 - . _ ~`，其余 UTF-8 字节输出大写 `%XX`。因此编码后的组件不会包含
/// `/`、`#`、`%` 等分隔符，`/` 与 `#chunk-N` 可安全拼接而不会产生碰撞。
enum KnowledgeID {
    static let jsonNamespace = "json"
    static let textNamespace = "text"

    /// 单组件编码（unreserved 保持不变，其余 `%XX`）。
    static func encodeComponent(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if isUnreserved(byte) {
                result.unicodeScalars.append(UnicodeScalar(byte))
            } else {
                result += String(format: "%%%02X", Int(byte))
            }
        }
        return result
    }

    /// JSON 知识包条目的 chunk 基础 ID：`json/<encoded packID>/<encoded itemID>`。
    /// 例如 (pack "a", item "b/c") → `json/a/b%2Fc`，而 (pack "a/b", item "c") → `json/a%2Fb/c`，互不冲突。
    static func jsonChunkBase(packID: String, itemID: String) -> String {
        "\(jsonNamespace)/\(encodeComponent(packID))/\(encodeComponent(itemID))"
    }

    /// JSON note 分块 ID：首块沿用 base；后续追加 `#chunk-<index>`。
    /// 组件已转义 `#`，因此显式 itemID（如 `n#chunk-1`）会编码为 `n%23chunk-1`，不会与拆分后缀冲突。
    static func noteChunkID(base: String, index: Int) -> String {
        index == 0 ? base : "\(base)#chunk-\(index)"
    }

    /// Markdown / TXT 文档稳定 ID：`text/<format>/<encoded title>/<contentHash>`。
    /// 包含格式（扩展名）与标题编码，同内容同标题但 `.md` / `.txt` 不同格式时 ID 不同。
    static func textDocumentStableID(format: String, title: String, contentHash: String) -> String {
        "\(textNamespace)/\(encodeComponent(format))/\(encodeComponent(title))/\(contentHash)"
    }

    /// Markdown / TXT chunk ID：`<documentStableID>/chunk-<order>`。
    static func textChunkID(documentStableID: String, order: Int) -> String {
        "\(documentStableID)/chunk-\(order)"
    }

    static let quickNamespace = "quick"

    /// 快速添加问答的 chunk ID：`quick-<小写 uuid>`。
    static func quickChunkID(uuid: String) -> String {
        "\(quickNamespace)-\(encodeComponent(uuid.lowercased()))"
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(65)...UInt8(90),   // A-Z
             UInt8(97)...UInt8(122),  // a-z
             UInt8(48)...UInt8(57):   // 0-9
            return true
        default:
            return byte == 45 || byte == 46 || byte == 95 || byte == 126 // - . _ ~
        }
    }
}
