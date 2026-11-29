import XCTest
@testable import MacDictateCore

final class HotkeyTests: XCTestCase {
    func testAllPresetsHoldAndRelease() {
        XCTAssertEqual(HotkeyPreset.allCases.count, 8)
        for preset in HotkeyPreset.allCases {
            let monitor = HotkeyMonitor(preset: preset)
            let keys = preset.groups.map { $0.sorted().last! }
            var actions: [HotkeyAction] = []
            keys.forEach { actions += monitor.event(key: $0, isDown: true, now: 0) }
            XCTAssertEqual(actions, [.started(1)], preset.rawValue)
            XCTAssertEqual(monitor.event(key: keys[0], isDown: false, now: 1), [.ended(1, .released)])
        }
    }
    func testCommandOptionAndCommandShiftWorkWithLeftOrRightModifiers() {
        let cmdOpt = HotkeyMonitor(preset: .commandOption)
        XCTAssertTrue(cmdOpt.event(key: 55, isDown: true, now: 0).isEmpty)
        XCTAssertEqual(cmdOpt.event(key: 58, isDown: true, now: 0), [.started(1)])
        XCTAssertEqual(cmdOpt.event(key: 55, isDown: false, now: 1), [.ended(1, .released)])
        let cmdShift = HotkeyMonitor(preset: .commandShift)
        XCTAssertTrue(cmdShift.event(key: 54, isDown: true, now: 0).isEmpty)
        XCTAssertEqual(cmdShift.event(key: 56, isDown: true, now: 0), [.started(1)])
        XCTAssertEqual(cmdShift.event(key: 56, isDown: false, now: 1), [.ended(1, .released)])
    }
    func testModifierFlagDecodingHandlesSideBitsAndGenericFallback() {
        // Side-specific bits distinguish Left vs Right Command even when both share maskCommand.
        XCTAssertTrue(GlobalHotkey.isModifierPressed(key: 55, flags: 0x100008))
        XCTAssertFalse(GlobalHotkey.isModifierPressed(key: 54, flags: 0x100008))
        XCTAssertTrue(GlobalHotkey.isModifierPressed(key: 54, flags: 0x100010))
        // Remapped/virtual keyboards omitting side-specific bits fall back cleanly to the generic flag.
        XCTAssertTrue(GlobalHotkey.isModifierPressed(key: 55, flags: 0x100000))
        XCTAssertFalse(GlobalHotkey.isModifierPressed(key: 55, flags: 0x0))
        XCTAssertTrue(GlobalHotkey.isModifierPressed(key: 58, flags: 0x80000))
        XCTAssertFalse(GlobalHotkey.isModifierPressed(key: 58, flags: 0x0))
    }
    func testRightOptionDoesNotUseLeftOption() { let m = HotkeyMonitor(preset: .rightOption); XCTAssertTrue(m.event(key: 58, isDown: true, now: 0).isEmpty); XCTAssertNil(m.active) }
    func testRightControlDoesNotUseLeftControl() { let m = HotkeyMonitor(preset: .rightControl); XCTAssertTrue(m.event(key: 59, isDown: true, now: 0).isEmpty); XCTAssertNil(m.active) }
    func testControlOptionNeedsBothModifiers() { let m = HotkeyMonitor(); XCTAssertTrue(m.event(key: 59, isDown: true, now: 0).isEmpty); XCTAssertEqual(m.event(key: 61, isDown: true, now: 0), [.started(1)]) }
    func testEscapeAndOtherKeysCancel() {
        for key: UInt16 in [53,0,12,36,55] {
            let m = HotkeyMonitor(preset: .rightOption); _ = m.event(key: 61, isDown: true, now: 0)
            XCTAssertEqual(m.event(key: key, isDown: true, now: 1), [.ended(1, .cancelled)])
            XCTAssertTrue(m.event(key: key, isDown: false, now: 1).isEmpty)
            XCTAssertTrue(m.poisoned)
        }
    }
    func testPoisonClearsOnlyAfterFullRelease() {
        let m = HotkeyMonitor(); _ = m.event(key: 59, isDown: true, now: 0); _ = m.event(key: 58, isDown: true, now: 0); _ = m.event(key: 0, isDown: true, now: 1)
        _ = m.event(key: 0, isDown: false, now: 1); _ = m.event(key: 58, isDown: false, now: 1)
        XCTAssertTrue(m.event(key: 58, isDown: true, now: 2).isEmpty)
        _ = m.event(key: 58, isDown: false, now: 2); _ = m.event(key: 59, isDown: false, now: 2)
        _ = m.event(key: 59, isDown: true, now: 3); XCTAssertEqual(m.event(key: 58, isDown: true, now: 3), [.started(2)])
    }
    func testQuickTapIgnored() { let m = HotkeyMonitor(preset: .rightControl); _ = m.event(key: 62, isDown: true, now: 0); XCTAssertEqual(m.event(key: 62, isDown: false, now: 0.1), [.ended(1, .quickTap)]) }
    func testMinHoldCanBeDisabled() { let m = HotkeyMonitor(preset: .rightControl, minHoldMs: 0); _ = m.event(key: 62, isDown: true, now: 0); XCTAssertEqual(m.event(key: 62, isDown: false, now: 0.1), [.ended(1, .released)]) }
    func testWatchdogRequiresTwoMisses() { let m = HotkeyMonitor(preset: .rightOption); _ = m.event(key: 61, isDown: true, now: 0); XCTAssertTrue(m.watchdog(physicallyDown: []).isEmpty); XCTAssertEqual(m.watchdog(physicallyDown: []), [.ended(1, .keysLost)]) }
    func testSleepResetCancelsAndPoisonsHeldKeys() { let m = HotkeyMonitor(preset: .rightOption); _ = m.event(key: 61, isDown: true, now: 0); XCTAssertEqual(m.reset(physicallyDown: [61]), [.ended(1,.cancelled)]); XCTAssertTrue(m.poisoned); _ = m.watchdog(physicallyDown: []); XCTAssertFalse(m.poisoned) }
    func testDisabledDoesNotStart() { let m = HotkeyMonitor(preset: .rightOption); m.enabled = false; XCTAssertTrue(m.event(key: 61, isDown: true, now: 0).isEmpty) }
    func testHeldLetterPreventsAccidentalShortcut() { let m = HotkeyMonitor(); _ = m.event(key: 0, isDown: true, now: 0); _ = m.event(key: 59, isDown: true, now: 0); XCTAssertTrue(m.event(key: 58, isDown: true, now: 0).isEmpty); XCTAssertTrue(m.poisoned) }
    func testReconfigurationCancelsCurrentSession() { let m = HotkeyMonitor(preset: .rightOption); _ = m.event(key: 61, isDown: true, now: 0); XCTAssertEqual(m.reconfigure(.rightCommand, minHoldMs: 400), [.ended(1,.cancelled)]); XCTAssertEqual(m.preset, .rightCommand) }
}
