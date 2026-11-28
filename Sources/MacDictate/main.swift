import Foundation
import AppKit
import MacDictateCore

let arguments = CommandLine.arguments
func value(after key: String) -> String? { guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }; return arguments[index+1] }
let models = value(after: "--models").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? PilotModel.defaultDirectory
if arguments.contains("--verify-model") {
    let check = PilotModel.verifyDirectory(models)
    print(check.errorDescription ?? "")
    exit(check.check == .ok ? 0 : 1)
}
if let path = value(after: "--transcribe-wav") {
    do {
        let engine = ParakeetTranscriber(directory: models)
        let loadStart = Date(); try engine.load(); let loadSeconds = Date().timeIntervalSince(loadStart)
        var data = try Data(contentsOf: URL(fileURLWithPath: path))
        defer { data.resetBytes(in: 0..<data.count) }
        let samples = try ParakeetAudio.parsePCM16MonoWAV(data), seconds = Double(samples.count)/16000
        let start = Date(); let text = try engine.transcribe(samples, settings: AppSettings()); let latency = Date().timeIntervalSince(start)
        print(text)
        print(String(format: "Audio: %.3f s | Recognition: %.3f s | Verified model load: %.3f s", seconds, latency, loadSeconds))
        exit(0)
    } catch { fputs("Self-check failed: \(error.localizedDescription)\n", stderr); exit(1) }
}
MainActor.assumeIsolated {
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
}
