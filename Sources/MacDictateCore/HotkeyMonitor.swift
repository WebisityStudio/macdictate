import Foundation

public enum HotkeyPreset: String, Codable, CaseIterable {
    case controlOption = "Ctrl+Option", commandOption = "Cmd+Option", commandShift = "Cmd+Shift", optionShift = "Option+Shift", rightOption = "Right Option", rightCommand = "Right Command", rightControl = "Right Ctrl", controlShift = "Ctrl+Shift"
    public var groups: [Set<UInt16>] {
        switch self {
        case .controlOption: return [[59,62],[58,61]]
        case .commandOption: return [[55,54],[58,61]]
        case .commandShift: return [[55,54],[56,60]]
        case .rightOption: return [[61]]
        case .rightCommand: return [[54]]
        case .rightControl: return [[62]]
        case .controlShift: return [[59,62],[56,60]]
        case .optionShift: return [[58,61],[56,60]]
        }
    }
}
public enum SessionEndReason: Equatable { case released, stopped, cancelled, keysLost, quickTap }
public enum HotkeyAction: Equatable { case started(UInt64), ended(UInt64, SessionEndReason) }
/// Pure state machine. The event tap and watchdog call it on the main run loop.
public final class HotkeyMonitor {
    public var enabled = true
    public var minHoldMs: Int
    public private(set) var preset: HotkeyPreset
    public private(set) var active: UInt64?
    public private(set) var poisoned = false
    private var down: Set<UInt16> = []
    private var otherDown: Set<UInt16> = []
    private var nextID: UInt64 = 0
    private var startedAt: TimeInterval = 0
    private var misses = 0
    public init(preset: HotkeyPreset = .controlOption, minHoldMs: Int = 500) { self.preset = preset; self.minHoldMs = minHoldMs }
    public var required: Set<UInt16> { preset.groups.reduce(into: []) { $0.formUnion($1) } }
    public func event(key: UInt16, isDown: Bool, now: TimeInterval) -> [HotkeyAction] {
        var actions: [HotkeyAction] = []
        if required.contains(key) {
            if isDown { down.insert(key) } else { down.remove(key) }
        } else {
            if isDown { otherDown.insert(key) } else { otherDown.remove(key) }
            if isDown, let id = active { actions.append(.ended(id, .cancelled)); active = nil; poisoned = true }
        }
        let combo = preset.groups.allSatisfy { !$0.isDisjoint(with: down) }
        if let id = active, !combo {
            actions.append(.ended(id, (now-startedAt)*1000 >= Double(minHoldMs) ? .released : .quickTap)); active = nil
        } else if active == nil, combo, !poisoned, enabled {
            if !otherDown.isEmpty { poisoned = true }
            else { nextID += 1; active = nextID; startedAt = now; misses = 0; actions.append(.started(nextID)) }
        }
        if down.isEmpty { poisoned = false }
        return actions
    }
    public func reset(physicallyDown: Set<UInt16> = [], reason: SessionEndReason = .cancelled) -> [HotkeyAction] {
        let actions = active.map { [HotkeyAction.ended($0, reason)] } ?? []
        active = nil; down = physicallyDown.intersection(required); otherDown.removeAll(); poisoned = !down.isEmpty; misses = 0
        return actions
    }
    public func watchdog(physicallyDown: Set<UInt16>) -> [HotkeyAction] {
        if active != nil {
            if preset.groups.allSatisfy({ !$0.isDisjoint(with: physicallyDown) }) { misses = 0 }
            else { misses += 1; if misses >= 2 { return reset(physicallyDown: physicallyDown, reason: .keysLost) } }
        } else if poisoned, required.isDisjoint(with: physicallyDown) { down.removeAll(); poisoned = false }
        return []
    }
    public func reconfigure(_ preset: HotkeyPreset, minHoldMs: Int, physicallyDown: Set<UInt16> = []) -> [HotkeyAction] {
        let actions = reset(physicallyDown: physicallyDown)
        self.preset = preset; self.minHoldMs = minHoldMs
        down = physicallyDown.intersection(required); poisoned = !down.isEmpty
        return actions
    }
}
