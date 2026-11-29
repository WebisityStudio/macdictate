import SwiftUI
import AppKit
import AVFoundation
import MacDictateCore

struct SettingsView: View {
    @ObservedObject var state: AppState
    @State private var advanced = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 24, weight: .medium)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("MacDictate").font(.title2.weight(.semibold))
                    Text(state.status).font(.callout).foregroundStyle(.secondary)
                }
            }.padding(24)
            Form {
                if !state.accessibility || state.microphone != .authorized {
                    Section("Set up dictation") {
                        Text("MacDictate needs Microphone to hear you and Accessibility to detect your shortcut and insert text.").font(.callout)
                        HStack {
                            Label(state.accessibility ? "Accessibility allowed" : "Accessibility needed", systemImage: state.accessibility ? "checkmark.circle.fill" : "exclamationmark.circle")
                            Spacer()
                            Button(state.accessibility ? "Open Settings" : "Allow Accessibility…") { state.openAccessibilityPermissions() }
                        }
                        HStack {
                            Label(state.microphone == .authorized ? "Microphone allowed" : "Microphone needed", systemImage: state.microphone == .authorized ? "checkmark.circle.fill" : "mic.slash")
                            Spacer()
                            Button(state.microphone == .authorized ? "Open Settings" : "Allow Microphone…") { state.openMicrophonePermissions() }
                        }
                    }
                }
                Section("Everyday") {
                    Picker("Shortcut keys", selection: $state.settings.hotkey) { ForEach(HotkeyPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Text("Hold to talk, release to insert. Esc or another key cancels. Remapped Windows keyboard: Cmd+Option matches Ctrl+Alt; Right Option matches Right Alt.").font(.caption).foregroundStyle(.secondary)
                    Picker("Listening indicator", selection: $state.settings.indicator) { Text("Glass Pill").tag(IndicatorStyle.pill); Text("Edge Glow").tag(IndicatorStyle.glow) }
                    HStack { Text("A quiet cue, without changing focus").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Preview") { state.onPreview?() } }
                    Toggle("Space after each dictation", isOn: $state.settings.addTrailingSpace)
                    Picker("Microphone", selection: $state.settings.microphoneUID) {
                        Text("System default").tag("")
                        ForEach(state.microphones) { mic in Text(mic.name).tag(mic.id) }
                        if !state.settings.microphoneUID.isEmpty && !state.microphones.contains(where: { $0.id == state.settings.microphoneUID }) { Text("Selected microphone disconnected").tag(state.settings.microphoneUID) }
                    }
                    HStack {
                        Button(state.testing ? "Stop test" : "Test microphone") { state.toggleTest() }
                        ProgressView(value: Double(state.testLevel)).tint(.accentColor).accessibilityLabel("Microphone level")
                        Button { state.microphones = Microphone.available() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh microphones")
                    }
                }
                Section("Privacy · always on") {
                    Label("Speech stays on this Mac", systemImage: "lock.shield")
                    Text("Offline recognition. No audio files. No transcript history. No external cleanup or telemetry. Audio buffers are erased after use. Recovery text expires after two minutes.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    DisclosureGroup("Advanced", isExpanded: $advanced) {
                        Picker("Ignore quick taps", selection: $state.settings.minHoldMs) { Text("Off").tag(0); Text("400 ms").tag(400); Text("500 ms").tag(500); Text("750 ms").tag(750); Text("1 second").tag(1000) }
                        Picker("Insert text", selection: $state.settings.insertMode) { Text("Paste (recommended)").tag(InsertMode.paste); Text("Type").tag(InsertMode.type) }
                        Text("Paste restores plain-text clipboard contents. Images, files and rich content are preserved by typing instead.").font(.caption).foregroundStyle(.secondary)
                        TextField("Custom words", text: $state.settings.customWords, axis: .vertical).lineLimit(2...4)
                        Text("Exact casing or heard=written, separated by commas. Example: GDPR, MacDictate, assist oh=Assisto").font(.caption).foregroundStyle(.secondary)
                        HStack { Label(state.accessibility ? "Accessibility allowed" : "Accessibility needed", systemImage: state.accessibility ? "checkmark.circle" : "exclamationmark.circle"); Spacer(); Button("Open Settings") { state.openAccessibilityPermissions() } }
                        HStack { Label(state.microphone == .authorized ? "Microphone allowed" : "Microphone needed", systemImage: state.microphone == .authorized ? "checkmark.circle" : "mic.slash"); Spacer(); Button("Allow microphone") { state.openMicrophonePermissions() } }
                        HStack { Button("About") { state.onAbout?() }; Spacer(); Button("Open data folder") { try? FileManager.default.createDirectory(at: AppSettings.dataDirectory, withIntermediateDirectories: true); NSWorkspace.shared.open(AppSettings.dataDirectory) } }
                    }
                }
                if !state.settingsError.isEmpty { Text(state.settingsError).foregroundStyle(.red) }
            }.formStyle(.grouped)
            HStack { Text("MacDictate 0.3.2 · English · Apple Silicon").font(.caption).foregroundStyle(.secondary); Spacer(); Text("Changes save automatically").font(.caption).foregroundStyle(.secondary) }.padding(20)
        }
        .frame(width: 550, height: 650)
        .onChange(of: state.settings) { _, _ in state.save() }
        .onDisappear { state.stopTest() }
    }
}
struct AboutView: View {
    @ObservedObject var state: AppState
    private var built: String { Bundle.main.object(forInfoDictionaryKey: "MacDictateBuildDate") as? String ?? "Development build" }
    private var commit: String { Bundle.main.object(forInfoDictionaryKey: "MacDictateCommit") as? String ?? "Unbundled source" }
    private var details: String { "MacDictate 0.3.2\nBuilt: \(built)\nCommit: \(commit)\n\(PilotModel.displayName)\n4 model files: \(state.verified ? "verified" : "not verified")\nEncoder SHA-256: \(PilotModel.encoderHash)\nOffline. No transcript history. No audio files. No telemetry. No external cleanup." }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("MacDictate", systemImage: "waveform").font(.title.weight(.semibold))
            Text("Local push-to-talk dictation. Hold, speak, carry on.").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow { Text("Version").foregroundStyle(.secondary); Text("0.3.2 · Apple Silicon") }
                GridRow { Text("Built").foregroundStyle(.secondary); Text(built) }
                GridRow { Text("Commit").foregroundStyle(.secondary); Text(commit).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                GridRow { Text("Speech model").foregroundStyle(.secondary); Text(PilotModel.displayName) }
                GridRow { Text("Verification").foregroundStyle(.secondary); Text(state.verified ? "4 of 4 files verified" : "Not yet verified") }
            }
            Text("Encoder SHA-256\n"+PilotModel.encoderHash).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Recognition happens on this Mac. Network access is not used. No transcript history, audio files, telemetry, or external AI cleanup. Recovery text is held in memory for at most two minutes.").font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Licence") { openResource("LICENSE") }
                Button("Third-party notices") { openResource("THIRD-PARTY-NOTICES") }
                Spacer()
                Button("Copy details") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(details, forType: .string) }
            }
        }.padding(28).frame(width: 540)
    }
    private func openResource(_ name: String) { if let url = Bundle.main.url(forResource: name, withExtension: "txt") { NSWorkspace.shared.open(url) } }
}
