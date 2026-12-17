import Foundation

/// Reads and writes the JSON configuration
/// (~/Library/Application Support/WindowSnap/config.json by default).
public final class ConfigStore {
    public let url: URL

    public init(url: URL = ConfigStore.defaultURL) {
        self.url = url
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("WindowSnap", isDirectory: true)
    }

    public static var defaultURL: URL {
        defaultDirectory.appendingPathComponent("config.json")
    }

    public struct LoadResult {
        public var config: AppConfig
        /// Set when the file existed but could not be read; the bad file is kept as a backup.
        public var warning: String?
    }

    /// Loads the config, or returns the defaults when there is none yet. A corrupt file is
    /// moved aside (config.json.broken-<timestamp>) rather than overwritten.
    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return LoadResult(config: .makeDefault(), warning: nil)
        }
        do {
            let data = try Data(contentsOf: url)
            var config = try JSONDecoder().decode(AppConfig.self, from: data)
            config.sanitize()
            return LoadResult(config: config, warning: nil)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).broken-\(stamp)")
            try? FileManager.default.moveItem(at: url, to: backup)
            return LoadResult(config: .makeDefault(),
                              warning: "Could not read \(url.lastPathComponent) (\(error.localizedDescription)). "
                                  + "It was moved to \(backup.lastPathComponent) and defaults were loaded.")
        }
    }

    public func save(_ config: AppConfig) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: url, options: .atomic)
    }
}
