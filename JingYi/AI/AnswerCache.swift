import Foundation

/// 答案缓存环境标识（模型 / BaseURL / 提示词版本；不含密钥）。
struct AnswerCacheEnvironment: Equatable, Sendable {
    let model: String
    let baseURL: String
    let promptVersion: String
}

/// 已完成的最终答案缓存载荷。
struct CachedAnswer: Equatable, Sendable {
    let chinese: String
    let english: String
    let mode: AnswerSourceMode?
    let sourceTitles: [String]
}

/// 内存 LRU 答案缓存（默认容量 64，范围 50–100）。
final class AnswerCache {
    static let defaultCapacity = 64

    private let capacity: Int
    private var storage: [String: CachedAnswer] = [:]
    private var order: [String] = []

    init(capacity: Int = AnswerCache.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    var count: Int { storage.count }

    func get(_ key: String) -> CachedAnswer? {
        guard let value = storage[key] else { return nil }
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
        return value
    }

    func set(_ key: String, value: CachedAnswer) {
        storage[key] = value
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
        while order.count > capacity, let oldest = order.first {
            order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }

    func removeAll() {
        storage.removeAll()
        order.removeAll()
    }
}

/// 答案缓存 key：规范化问题 + kind + 知识版本 + 模型/BaseURL/提示词版本 + 上下文摘要。
enum AnswerCacheKeyBuilder {
    static func normalizedContextDigest(_ context: [ContextCaption]) -> String {
        guard !context.isEmpty else { return "none" }
        return context.map { caption in
            let english = RuntimeTextNormalizer.normalize(caption.english)
            let chinese = RuntimeTextNormalizer.normalize(caption.chinese)
            return english + "|" + chinese
        }
        .joined(separator: "\u{1E}")
    }

    static func key(
        job: AnswerJob,
        knowledgeVersion: String,
        environment: AnswerCacheEnvironment
    ) -> String {
        let english = RuntimeTextNormalizer.normalize(job.targetEnglish)
        let chinese = RuntimeTextNormalizer.normalize(job.targetChinese)
        let contextDigest = normalizedContextDigest(job.context)
        return [
            job.kind.rawValue,
            english,
            chinese,
            knowledgeVersion,
            environment.model,
            environment.baseURL,
            environment.promptVersion,
            contextDigest
        ].joined(separator: "\u{1F}")
    }
}
