import AppKit
import SwiftUI
import AVFoundation
import MacDictateCore

@MainActor final class AppState: ObservableObject {
    @Published var settings = AppSettings.load()
    @Published var status = "Verifying speech model…"
    @Published var verified = false
    @Published var accessibility = AXIsProcessTrusted()
    @Published var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var microphones = Microphone.available()
    @Published var testing = false
    @Published var testLevel: Float = 0
    @Published var settingsError = ""
    var onChange: (() -> Void)?
    var onPreview: (() -> Void)?
    var onAbout: (() -> Void)?
    private var testCapture: AudioCapture?
    func refreshPermissions() { accessibility = AXIsProcessTrusted(); microphone = AVCaptureDevice.authorizationStatus(for: .audio) }
    func save() {
        do { try settings.save(); settingsError = ""; onChange?() }
        catch { settingsError = "Settings couldn’t be saved. Check the data folder’s permissions." }
    }
    func toggleTest() {
        if testing { stopTest(); return }
        guard microphone == .authorized else { openMicrophonePermissions(); return }
        let capture = AudioCapture(); testCapture = capture; testing = true; testLevel = 0
        capture.onLevel = { [weak self] value in self?.testLevel = value }
        capture.onFailure = { [weak self] in self?.stopTest(); self?.settingsError = "Microphone unavailable. Reconnect it or choose System default." }
        capture.onLimit = { [weak self] in self?.stopTest() }
        capture.start(microphoneUID: settings.microphoneUID)
    }
    func stopTest() { testCapture?.finish(keep: false) { _ in }; testCapture = nil; testing = false; testLevel = 0 }
    func openMicrophonePermissions() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in DispatchQueue.main.async { self?.refreshPermissions() } }
        } else { openPane("Privacy_Microphone") }
    }
    func openAccessibilityPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPane("Privacy_Accessibility")
    }
    func openPane(_ name: String) { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?"+name) { NSWorkspace.shared.open(url) } }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let state = AppState()
    private let indicator = IndicatorPresenter()
    private let speech = ParakeetTranscriber()
    private let log = OperationalLog()
    private let target = MacTextTarget()
    private var controller: DictationController!
    private var hotkey: GlobalHotkey!
    private var item: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var timer: Timer?
    private var permissionTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var ready = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        log.record(.launched)
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        for (title, action, key) in [("About MacDictate…", #selector(showAbout), ""), ("Settings…", #selector(showSettings), ","), ("Quit MacDictate", #selector(quit), "q")] {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key); menuItem.target = self; appMenu.addItem(menuItem)
        }
        appMenuItem.submenu = appMenu; mainMenu.addItem(appMenuItem); NSApp.mainMenu = mainMenu
        controller = DictationController(settings: state.settings, speech: speech, target: target, log: log)
        hotkey = GlobalHotkey(monitor: .init(preset: state.settings.hotkey, minHoldMs: state.settings.minHoldMs))
        hotkey.monitor.enabled = false
        hotkey.onAction = { [weak self] action in
            guard let self else { return }
            if case .started = action { self.state.stopTest() }
            self.controller.handle(action)
        }
        controller.onSessionStop = { [weak self] reason in self?.hotkey.cancel(reason: reason) }
        controller.onCue = { [weak self] cue, target in self?.indicator.show(cue, target: target) }
        controller.onLevel = { [weak self] value in self?.indicator.model.level = value }
        controller.onStateChange = { [weak self] in self?.rebuildMenu() }
        state.onChange = { [weak self] in
            guard let self else { return }
            self.state.stopTest(); self.hotkey.reconfigure(self.state.settings)
            self.controller.settings = self.state.settings; self.indicator.model.style = self.state.settings.indicator
            self.log.record(.settingsSaved); self.enableIfReady()
        }
        state.onPreview = { [weak self] in
            guard let self, !self.controller.isRecording else { return }
            self.indicator.model.style = self.state.settings.indicator
            self.indicator.model.level = 0.55; self.indicator.show(.listening("MacDictate"), target: self.target.currentTarget())
            DispatchQueue.main.asyncAfter(deadline: .now()+2) { [weak self] in guard let self, !self.controller.isRecording else { return }; self.indicator.show(.hidden) }
        }
        state.onAbout = { [weak self] in self?.showAbout() }
        indicator.model.style = state.settings.indicator
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "MacDictate")
        item.button?.toolTip = "MacDictate — local push-to-talk dictation"
        rebuildMenu()
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.controller.tick() }
        }; RunLoop.main.add(timer!, forMode: .common)
        permissionTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.state.refreshPermissions(); self.enableIfReady() }
        }; RunLoop.main.add(permissionTimer!, forMode: .common)
        observeWorkspace()
        if !state.accessibility || state.microphone != .authorized { showSettings() }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, speech] in
            do {
                try speech.load()
                DispatchQueue.main.async { guard let self else { return }; self.ready = true; self.state.verified = true; self.log.record(.modelVerified); self.enableIfReady() }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }; self.log.record(.modelFailed)
                    let alert = NSAlert(); alert.messageText = "MacDictate can’t load its speech model"
                    alert.informativeText = (error as? ModelVerification)?.errorDescription ?? "The bundled speech engine could not be loaded. Reinstall the complete app. No audio was captured."
                    alert.addButton(withTitle: "Quit"); NSApp.activate(ignoringOtherApps: true); alert.runModal(); NSApp.terminate(nil)
                }
            }
        }
    }
    private func enableIfReady() {
        let allowed = ready && state.accessibility && state.microphone == .authorized
        if allowed {
            let installed = hotkey.start()
            hotkey.monitor.enabled = installed && controller.enabled
            state.status = installed ? "Ready · Hold \(state.settings.hotkey.rawValue) to dictate" : "Shortcut unavailable. Check Accessibility permission."
        } else {
            hotkey.monitor.enabled = false; hotkey.cancel()
            state.status = ready ? "Allow Microphone and Accessibility in Settings" : "Verifying speech model…"
        }
        rebuildMenu()
    }
    private func observeWorkspace() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.hotkey.cancel(); self?.controller.setSuspended(true); self?.state.stopTest() } }; observers.append((workspace, token))
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.controller.setSuspended(false) } }; observers.append((workspace, token))
        }
        let center = DistributedNotificationCenter.default()
        let locked = center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.hotkey.cancel(); self?.controller.setSuspended(true); self?.state.stopTest() } }; observers.append((center, locked))
        let unlocked = center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.controller.setSuspended(false) } }; observers.append((center, unlocked))
    }
    func menuWillOpen(_ menu: NSMenu) { controller.tick(); rebuildMenu() }
    private func rebuildMenu() {
        guard item != nil else { return }
        let menu = NSMenu(); menu.delegate = self
        func add(_ title: String, _ action: Selector? = nil, key: String = "") -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key); entry.target = self; menu.addItem(entry); return entry
        }
        add("MacDictate 0.3.2").isEnabled = false
        add("Hold \(state.settings.hotkey.rawValue) to talk").isEnabled = false
        add(state.status).isEnabled = false
        menu.addItem(.separator())
        add("Enabled", #selector(toggleEnabled)).state = controller.enabled ? .on : .off
        add("Copy last dictation", #selector(copyLast)).isEnabled = controller.canCopyLast
        menu.addItem(.separator())
        _ = add("Settings…", #selector(showSettings), key: ",")
        _ = add("About MacDictate…", #selector(showAbout))
        _ = add("Open log", #selector(openLog))
        menu.addItem(.separator()); _ = add("Quit MacDictate", #selector(quit), key: "q")
        item.menu = menu
    }
    @objc private func toggleEnabled() { controller.setEnabled(!controller.enabled); hotkey.monitor.enabled = controller.enabled && ready && state.accessibility && state.microphone == .authorized; if !controller.enabled { hotkey.cancel() }; rebuildMenu() }
    @objc private func copyLast() { controller.copyLast() }
    @objc private func openLog() { NSWorkspace.shared.open(log.url) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func showSettings() {
        state.refreshPermissions(); state.microphones = Microphone.available()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 550, height: 650), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "MacDictate Settings"; window.contentView = NSHostingView(rootView: SettingsView(state: state)); window.isReleasedWhenClosed = false; window.delegate = self; window.center(); settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); settingsWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func showAbout() {
        if aboutWindow == nil {
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 540, height: 440), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "About MacDictate"; window.contentView = NSHostingView(rootView: AboutView(state: state)); window.isReleasedWhenClosed = false; window.center(); aboutWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); aboutWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { if notification.object as? NSWindow === settingsWindow { state.stopTest() } }
    func applicationWillTerminate(_ notification: Notification) {
        hotkey.stop(); controller.shutdown(); state.stopTest(); timer?.invalidate(); permissionTimer?.invalidate()
        observers.forEach { $0.0.removeObserver($0.1) }
    }
}
