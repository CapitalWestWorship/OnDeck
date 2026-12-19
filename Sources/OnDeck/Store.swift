import Foundation

/// Saves settings and the send log as JSON in ~/Library/Application Support/On Deck/.
/// (The folder keeps its original name from before the app was renamed OnDeck, so existing settings and keys stay put.)
enum ConfigStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("On Deck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var configURL: URL { folder.appendingPathComponent("settings.json") }
    private static var logURL: URL { folder.appendingPathComponent("log.json") }

    static func loadConfig() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? decoder.decode(AppConfig.self, from: data) else { return AppConfig() }
        return config
    }

    static func save(_ config: AppConfig) {
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: configURL, options: .atomic)
    }

    static func loadLog() -> [LogEntry] {
        guard let data = try? Data(contentsOf: logURL),
              let log = try? decoder.decode([LogEntry].self, from: data) else { return [] }
        return log
    }

    static func save(log: [LogEntry]) {
        guard let data = try? encoder.encode(Array(log.prefix(400))) else { return }
        try? data.write(to: logURL, options: .atomic)
    }

    /// Writes a copy of the settings (no secrets) somewhere the user picks.
    static func export(_ config: AppConfig, to url: URL) throws {
        try encoder.encode(config).write(to: url, options: .atomic)
    }

    static func importConfig(from url: URL) throws -> AppConfig {
        try decoder.decode(AppConfig.self, from: Data(contentsOf: url))
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// API keys and passwords. Kept in a private file only your macOS account can read
/// (~/Library/Application Support/On Deck/keys.json, permissions 600).
/// Not in the Keychain, so the app never asks for your login password, even after a rebuild.
enum Secret: String, CaseIterable {
    case pcoAppID = "planning-center.app-id"
    case pcoSecret = "planning-center.secret"
    /// OnDeck's sign-in for OnSite, from joining a channel.
    case onSiteToken = "onsite.token"
}

enum Secrets {
    private static let lock = NSLock()
    private static var cache: [String: String]?
    private static var url: URL { ConfigStore.folder.appendingPathComponent("keys.json") }

    static func get(_ key: Secret) -> String {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()[key.rawValue] ?? ""
    }

    static func set(_ value: String, for key: Secret) {
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { all.removeValue(forKey: key.rawValue) } else { all[key.rawValue] = trimmed }
        guard all != cache else { return }
        cache = all
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func loadLocked() -> [String: String] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = loaded
        return loaded
    }
}
