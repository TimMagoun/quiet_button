import Foundation

/// Persists `DaemonConfig` as a versioned JSON file in Application Support
/// (Q6): atomic writes, human-readable, diffable. Missing/corrupt file falls
/// back to defaults with a logged warning (never crashes the daemon).
public struct ConfigStore: Sendable {
    public let fileURL: URL

    public init(applicationSupportDirectory: URL? = nil) {
        let base = applicationSupportDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.fileURL = base.appendingPathComponent("QuietButton/config.json", isDirectory: false)
    }

    public func load() -> (config: DaemonConfig, warning: String?) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (.defaults, nil)
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let config = try JSONDecoder().decode(DaemonConfig.self, from: data)
            guard config.schemaVersion == DaemonConfig.currentSchemaVersion else {
                return (.defaults, "config schemaVersion \(config.schemaVersion) unsupported; using defaults")
            }
            return (config, nil)
        } catch {
            return (.defaults, "config load failed (\(error.localizedDescription)); using defaults")
        }
    }

    public func save(_ config: DaemonConfig) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(config)
        try data.write(to: fileURL, options: [.atomic])
    }
}
