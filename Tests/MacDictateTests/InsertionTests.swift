import XCTest
import AppKit
import ApplicationServices
@testable import MacDictateCore

@MainActor final class FakeTextTarget: TextTarget {
    var clipboardSequence = 0
    var modifiersHeld = false
    var current = InsertionTarget(pid: 100, appName: "Editor")
    var clipboard = ClipboardSnapshot(text: "previous copy", canRestore: true)
    var pasted: [String] = [], typed: [String] = []
    var pasteSucceeds = true, typingSucceeds = true, offerSucceeds = true
    var onOffer: (() -> Void)?
    func currentTarget() -> InsertionTarget { current }
    func readClipboard() -> ClipboardSnapshot { clipboard }
    func offer(_ text: String) -> Bool {
        guard offerSucceeds else { return false }
        clipboardSequence += 1; clipboard = .init(text: text, canRestore: true); onOffer?(); return true
    }
    func restore(_ snapshot: ClipboardSnapshot) { clipboard = snapshot; clipboardSequence += 1 }
    func sendPaste(to target: InsertionTarget) -> Bool { if pasteSucceeds { pasted.append(clipboard.text ?? "") }; return pasteSucceeds }
    func sendUnicode(_ text: String, to target: InsertionTarget) -> Bool { if typingSucceeds { typed.append(text) }; return typingSucceeds }
}
final class InsertionTests: XCTestCase {
    @MainActor func testPasteRestoresPlainText() async {
        let target = FakeTextTarget()
        let subject = TextInserter(target: target, delay: { _ in })
        let result = await subject.insert("Private words", settings: AppSettings(), into: target.current)
        XCTAssertEqual(result, .inserted); XCTAssertEqual(target.pasted, ["Private words"]); XCTAssertEqual(target.clipboard.text, "previous copy")
    }
    @MainActor func testNewUserCopyIsNeverOverwritten() async {
        let target = FakeTextTarget()
        let subject = TextInserter(target: target, delay: { _ in _ = target.offer("new user copy") })
        _ = await subject.insert("Private words", settings: AppSettings(), into: target.current)
        XCTAssertEqual(target.clipboard.text, "new user copy")
    }
    @MainActor func testRichClipboardFallsBackToTyping() async {
        let target = FakeTextTarget(); target.clipboard = .init(text: "rich", canRestore: false)
        let subject = TextInserter(target: target)
        let result = await subject.insert("Hello £5,000 🐈", settings: AppSettings(), into: target.current)
        XCTAssertEqual(result, .inserted)
        XCTAssertEqual(target.typed, ["Hello £5,000 🐈"]); XCTAssertTrue(target.pasted.isEmpty); XCTAssertEqual(target.clipboardSequence, 0)
    }
    @MainActor func testTypeModePreservesPlainClipboard() async {
        let target = FakeTextTarget(); var settings = AppSettings(); settings.insertMode = .type
        let result = await TextInserter(target: target).insert("Typed", settings: settings, into: target.current)
        XCTAssertEqual(result, .inserted); XCTAssertEqual(target.typed, ["Typed"]); XCTAssertEqual(target.clipboardSequence, 0)
    }
    @MainActor func testFocusMovedNeverInsertsIntoNewApp() async {
        let target = FakeTextTarget(), original = InsertionTarget(pid: 100); target.current = .init(pid: 200)
        let result = await TextInserter(target: target).insert("Private", settings: AppSettings(), into: original)
        XCTAssertEqual(result, .recovery("Focus moved. Press Cmd+V")); XCTAssertTrue(target.pasted.isEmpty); XCTAssertTrue(target.typed.isEmpty); XCTAssertEqual(target.clipboard.text, "Private")
    }
    @MainActor func testFocusMovedInsideSameAppUsesAXIdentity() async {
        let target = FakeTextTarget(), original = InsertionTarget(pid: 100, element: AXUIElementCreateApplication(101))
        target.current = .init(pid: 100, element: AXUIElementCreateApplication(102))
        _ = await TextInserter(target: target).insert("Private", settings: AppSettings(), into: original)
        XCTAssertTrue(target.pasted.isEmpty); XCTAssertEqual(target.clipboard.text, "Private")
    }
    @MainActor func testFocusRecheckedAfterClipboardWrite() async {
        let target = FakeTextTarget(), original = InsertionTarget(pid: 100)
        target.onOffer = { target.current = .init(pid: 200) }
        _ = await TextInserter(target: target).insert("Private", settings: AppSettings(), into: original)
        XCTAssertTrue(target.pasted.isEmpty)
    }
    @MainActor func testRecoveryAutoClearsAfter120Seconds() async {
        var clock = 0.0; let target = FakeTextTarget(); let subject = TextInserter(target: target, now: { clock })
        _ = await subject.insert("Private", settings: AppSettings(), into: .init(pid: 999))
        clock = 119; subject.expire(); XCTAssertEqual(target.clipboard.text, "Private")
        clock = 120; subject.expire(); XCTAssertEqual(target.clipboard.text, "previous copy")
    }
    @MainActor func testRecoveryExpiryLeavesNewCopyUntouched() async {
        var clock = 0.0; let target = FakeTextTarget(); let subject = TextInserter(target: target, now: { clock })
        _ = await subject.insert("Private", settings: AppSettings(), into: .init(pid: 999))
        _ = target.offer("new copy"); clock = 121; subject.expire(); XCTAssertEqual(target.clipboard.text, "new copy")
    }
    @MainActor func testQuitClearsRecovery() async {
        let target = FakeTextTarget()
        let inserter = TextInserter(target: target)
        _ = await inserter.insert("Private", settings: AppSettings(), into: .init(pid: 999)); inserter.clear()
        XCTAssertEqual(target.clipboard.text, "previous copy")
    }
    @MainActor func testBackToBackRecoveryKeepsSpokenOrder() async {
        let target = FakeTextTarget()
        let inserter = TextInserter(target: target)
        _ = await inserter.insert("First", settings: AppSettings(), into: .init(pid: 999))
        _ = await inserter.insert("Second", settings: AppSettings(), into: target.current)
        XCTAssertEqual(target.clipboard.text, "First Second"); XCTAssertTrue(target.pasted.isEmpty)
    }
    @MainActor func testHeldModifiersUseRecovery() async {
        let target = FakeTextTarget(); target.modifiersHeld = true
        _ = await TextInserter(target: target).insert("Private", settings: AppSettings(), into: target.current)
        XCTAssertTrue(target.pasted.isEmpty); XCTAssertEqual(target.clipboard.text, "Private")
    }
    @MainActor func testRecoveryDoesNotDestroyImages() async {
        let target = FakeTextTarget(); target.clipboard = .init(text: nil, canRestore: false)
        let result = await TextInserter(target: target).insert("Private", settings: AppSettings(), into: .init(pid: 999))
        XCTAssertEqual(result, .copyLast("Focus moved. Copy last dictation")); XCTAssertEqual(target.clipboardSequence, 0)
    }
    @MainActor func testRealPrivatePasteboardHasConcealedMarkers() {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let target = MacTextTarget(pasteboard: board); XCTAssertTrue(target.offer("synthetic test"))
        for name in ["org.nspasteboard.TransientType","org.nspasteboard.ConcealedType","org.nspasteboard.AutoGeneratedType"] { XCTAssertTrue(board.types?.contains(.init(name)) == true) }
        target.restore(.init(text: "restored", canRestore: true)); XCTAssertEqual(board.string(forType: .string), "restored")
    }
    @MainActor func testRealPrivatePasteboardDetectsRichContent() {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setData(Data([1,2,3]), forType: .png)
        XCTAssertFalse(MacTextTarget(pasteboard: board).readClipboard().canRestore)
    }
    @MainActor func testExplicitCopyReplacesRichClipboardAndExpires() {
        var clock = 0.0; let target = FakeTextTarget(); target.clipboard = .init(text: nil, canRestore: false)
        let inserter = TextInserter(target: target, now: { clock })
        XCTAssertTrue(inserter.copyLast("Explicit copy")); XCTAssertEqual(target.clipboard.text, "Explicit copy")
        clock = 120; inserter.expire(); XCTAssertNil(target.clipboard.text)
    }
    @MainActor func testExplicitCopyDoesNotDuplicateRecovery() async {
        let target = FakeTextTarget()
        let subject = TextInserter(target: target)
        _ = await subject.insert("Last", settings: AppSettings(), into: .init(pid: 999))
        XCTAssertTrue(subject.copyLast("Last")); XCTAssertEqual(target.clipboard.text, "Last")
        subject.clear(); XCTAssertEqual(target.clipboard.text, "previous copy")
    }

}
