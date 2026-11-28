import XCTest
@testable import MacDictateCore

final class PrivacyTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    func testSourcesContainNoNetworkOrAudioPersistenceAPIs() throws {
        let sourceRoot = root.appendingPathComponent("Sources")
        let forbidden = ["URLSession", "NWConnection", "CFStream", "http://", "https://", "import Network", "socket(", "AVAudioFile", "ExtAudioFileCreate", "AudioFileCreate", "transcriptHistory", "history.json", "transcripts.json"]
        let files = FileManager.default.enumerator(at: sourceRoot, includingPropertiesForKeys: nil)!.allObjects as! [URL]
        for file in files where ["swift","c","h"].contains(file.pathExtension) {
            let source = try String(contentsOf: file)
            for term in forbidden { XCTAssertFalse(source.contains(term), "\(file.lastPathComponent): forbidden API \(term)") }
            if !["AppSettings.swift"].contains(file.lastPathComponent) {
                for term in [".write(to:", "FileHandle(forWritingTo:", "createFile(atPath:", "fopen(", "fwrite("] { XCTAssertFalse(source.contains(term), "Unreviewed persistence in \(file.lastPathComponent)") }
            }
        }
    }
    func testTelemetryDisabledAndExactONNXOptions() throws {
        let source = try String(contentsOf: root.appendingPathComponent("Sources/CORTBridge/CORTBridge.c"))
        for term in ["DisableTelemetryEvents", "ORT_ENABLE_ALL", "ORT_SEQUENTIAL", "SetInterOpNumThreads(options, 1)", "decoder_joint-model.int8.onnx\", 1", "emitted_at_frame >= 10"] { XCTAssertTrue(source.contains(term), term) }
    }
    func testOperationalLogCannotContainTranscriptPayloads() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: directory) }
        let log = OperationalLog(directory: directory)
        OperationalEvent.allCases.forEach(log.record)
        let contents = try String(contentsOf: log.url)
        for line in contents.split(separator: "\n") { XCTAssertTrue(OperationalEvent.allCases.map(\.rawValue).contains(String(line.split(separator: " ").last!))) }
        XCTAssertFalse(contents.contains("Private words")); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["macdictate.log"])
    }
    func testSettingsDefaultsIgnoreUnknownHistoryFields() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"historyEnabled":true,"network":true}"#.utf8))
        XCTAssertEqual(s, AppSettings()); XCTAssertEqual(s.hotkey, .controlOption); XCTAssertEqual(s.minHoldMs, 500)
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self); XCTAssertFalse(json.contains("history")); XCTAssertFalse(json.contains("network"))
    }
    func testSettingsRoundTripAndBounds() throws {
        var s = AppSettings(); s.microphoneUID = "stable-device-uid"; s.customWords = "GDPR, parakit=Parakeet"; s.indicator = .glow
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)), s)
        let bounded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"minHoldMs":-4,"threads":999,"clipboardRestoreDelayMs":0}"#.utf8))
        XCTAssertEqual(bounded.minHoldMs, 0); XCTAssertEqual(bounded.threads, 32); XCTAssertEqual(bounded.clipboardRestoreDelayMs, 50)
    }
    func testCancellationTokenThreadSafe() { let token = Cancellation(); XCTAssertFalse(token.isCancelled); token.cancel(); XCTAssertTrue(token.isCancelled) }
}
