import AppKit
import ApplicationServices

public final class GlobalHotkey {
    public static let syntheticMarker: Int64 = 0x4d44494354
    public let monitor: HotkeyMonitor
    public var onAction: ((HotkeyAction) -> Void)?
    public var onUnavailable: (() -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdogTimer: Timer?
    public init(monitor: HotkeyMonitor) { self.monitor = monitor }
    public static var physicalKeys: Set<UInt16> { Set([UInt16(54),55,56,58,59,60,61,62].filter { CGEventSource.keyState(.combinedSessionState, key: $0) }) }
    public func start() -> Bool {
        if tap != nil { return true }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
            owner.receive(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        watchdogTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dispatch(self.monitor.watchdog(physicallyDown: Self.physicalKeys))
            if let tap = self.tap, !CGEvent.tapIsEnabled(tap: tap) { self.cancel(); CGEvent.tapEnable(tap: tap, enable: true) }
        }
        RunLoop.main.add(watchdogTimer!, forMode: .common)
        return true
    }
    private func receive(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel(); if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker { return }
        let key = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .flagsChanged, key == 57 {
            // Caps Lock toggles its state rather than exposing a conventional key-up.
            let now = ProcessInfo.processInfo.systemUptime
            dispatch(monitor.event(key: key, isDown: true, now: now))
            dispatch(monitor.event(key: key, isDown: false, now: now))
            return
        }
        let pressed: Bool
        if type == .flagsChanged {
            // Device-dependent flags distinguish left/right release even with the other side held.
            let flags: [UInt16: UInt64] = [59:0x1, 62:0x2000, 56:0x2, 60:0x4, 55:0x8, 54:0x10, 58:0x20, 61:0x40, 57:0x10000, 63:0x800000]
            pressed = flags[key].map { event.flags.rawValue & $0 != 0 } ?? false
        } else { pressed = type == .keyDown }
        dispatch(monitor.event(key: key, isDown: pressed, now: ProcessInfo.processInfo.systemUptime))
    }
    private func dispatch(_ actions: [HotkeyAction]) { actions.forEach { onAction?($0) } }
    public func cancel(reason: SessionEndReason = .cancelled) { dispatch(monitor.reset(physicallyDown: Self.physicalKeys, reason: reason)) }
    public func reconfigure(_ settings: AppSettings) { dispatch(monitor.reconfigure(settings.hotkey, minHoldMs: settings.minHoldMs, physicallyDown: Self.physicalKeys)) }
    public func stop() {
        cancel(); watchdogTimer?.invalidate(); watchdogTimer = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil; tap = nil
    }
    deinit { stop() }
}
