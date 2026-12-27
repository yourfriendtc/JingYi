import Foundation

/// 测试 fixture 定位：优先从测试 bundle 找（Xcode 同步分组资源会被复制到 bundle），
/// 找不到时回退到源码目录 `JingYiTests/Fixtures/`（方便在 Mac 上直接运行测试）。
enum TestFixtures {
    private static let fixturesDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Helpers
        .deletingLastPathComponent() // JingYiTests
        .appendingPathComponent("Fixtures")

    private final class BundleToken {}

    static func url(named name: String, extension ext: String) throws -> URL {
        if let bundled = Bundle(for: BundleToken.self).url(forResource: name, withExtension: ext) {
            return bundled
        }
        let sourceURL = fixturesDirectory.appendingPathComponent("\(name).\(ext)")
        if FileManager.default.fileExists(atPath: sourceURL.path) {
            return sourceURL
        }
        throw NSError(
            domain: "TestFixtures",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Fixture not found: \(name).\(ext)"]
        )
    }

    static func data(named name: String, extension ext: String) throws -> Data {
        try Data(contentsOf: try url(named: name, extension: ext))
    }
}
