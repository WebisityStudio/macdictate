import Foundation

public enum IndicatorStyle: String, Codable, CaseIterable { case pill, glow }
public enum InsertMode: String, Codable, CaseIterable { case paste, type }
public struct AppSettings: Codable, Equatable {
    public var hotkey: HotkeyPreset = .controlOption
    public var minHoldMs = 500
    public var customWords = ""
    public var insertMode: InsertMode = .paste
    public var addTrailingSpace = true
    public var indicator: IndicatorStyle = .pill
    public var microphoneUID = ""
    public var clipboardRestoreDelayMs = 300
    public var threads = 0
    public var silenceThreshold: Float = 0.004
    public var minVoicedMs = 120
    public init() {}
    enum CodingKeys: String, CodingKey { case hotkey, minHoldMs, customWords, insertMode, addTrailingSpace, indicator, microphoneUID, clipboardRestoreDelayMs, threads, silenceThreshold, minVoicedMs }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = (try? c.decode(HotkeyPreset.self, forKey: .hotkey)) ?? hotkey
        minHoldMs = min(2000, max(0, (try? c.decode(Int.self, forKey: .minHoldMs)) ?? minHoldMs))
        customWords = String(((try? c.decode(String.self, forKey: .customWords)) ?? "").prefix(10_000))
        insertMode = (try? c.decode(InsertMode.self, forKey: .insertMode)) ?? insertMode
        addTrailingSpace = (try? c.decode(Bool.self, forKey: .addTrailingSpace)) ?? addTrailingSpace
        indicator = (try? c.decode(IndicatorStyle.self, forKey: .indicator)) ?? indicator
        microphoneUID = (try? c.decode(String.self, forKey: .microphoneUID)) ?? ""
        clipboardRestoreDelayMs = min(1000, max(50, (try? c.decode(Int.self, forKey: .clipboardRestoreDelayMs)) ?? clipboardRestoreDelayMs))
        threads = min(32, max(0, (try? c.decode(Int.self, forKey: .threads)) ?? 0))
        silenceThreshold = min(1, max(0.0005, (try? c.decode(Float.self, forKey: .silenceThreshold)) ?? silenceThreshold))
        minVoicedMs = min(1000, max(20, (try? c.decode(Int.self, forKey: .minVoicedMs)) ?? minVoicedMs))
    }
    public static var dataDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MacDictate", isDirectory: true) }
    public static func load(from directory: URL = dataDirectory) -> AppSettings {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("settings.json")), let settings = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return settings
    }
    public func save(to directory: URL = dataDirectory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("settings.json")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
/// Closed event vocabulary: logging cannot accept transcripts, clipboard contents or arbitrary errors.
public enum OperationalEvent: String, CaseIterable { case launched, modelVerified, modelFailed, captureStarted, captureCancelled, captureFailed, recognitionFinished, recognitionFailed, delivered, recoveryOffered, settingsSaved, settingsFailed, permissionMissing, stopped }
public final class OperationalLog {
    public let url: URL
    private let lock = NSLock()
    public init(directory: URL = AppSettings.dataDirectory) { url = directory.appendingPathComponent("macdictate.log") }
    public func record(_ event: OperationalEvent) {
        lock.lock(); defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber, size.intValue > 256_000 { try Data().write(to: url, options: .atomic) }
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            let file = try FileHandle(forWritingTo: url); defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data("\(ISO8601DateFormatter().string(from: Date())) \(event.rawValue)\n".utf8))
        } catch { /* Never emit the underlying error or private context. */ }
    }
}
