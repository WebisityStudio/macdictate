import XCTest
@testable import MacDictateCore

final class FakeCapture: AudioCapturing {
    var onLevel: ((Float) -> Void)?, onFailure: (() -> Void)?, onLimit: (() -> Void)?
    let samples = AudioSamples(Array(repeating: 0.2, count: 3200))
    var deferred = false
    var finishCallback: (() -> Void)?
    func start(microphoneUID: String) {}
    func finish(keep: Bool, completion: @escaping (AudioSamples?) -> Void) {
        let complete = { if !keep { self.samples.wipe() }; completion(keep ? self.samples : nil) }
        if deferred { finishCallback = complete } else { complete() }
    }
}
final class FakeSpeech: SpeechRecognizing, @unchecked Sendable {
    private let lock = NSLock()
    var results = ["First", "Second", "Third"]
    var shouldThrow = false
    private var callCount = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return callCount }
    func transcribe(_ samples: AudioSamples, settings: AppSettings, cancellation: Cancellation) throws -> String {
        lock.lock(); defer { lock.unlock() }
        callCount += 1
        if shouldThrow { throw RecognitionError.notReady }
        return results.removeFirst()
    }
}
final class ControllerTests: XCTestCase {
    @MainActor private func waitUntil(_ condition: () -> Bool, controller: DictationController) async {
        for _ in 0..<200 { controller.tick(); if condition() { return }; try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTFail("Timed out waiting for ordered delivery")
    }
    @MainActor func testQueuePreservesSpokenOrderAndWipesAudio() async {
        let speech = FakeSpeech(), target = FakeTextTarget(), a = FakeCapture(), b = FakeCapture()
        var captures = [a,b], settings = AppSettings(); settings.insertMode = .type
        let c = DictationController(settings: settings, speech: speech, target: target, makeCapture: { captures.removeFirst() }, log: testLog())
        defer { c.shutdown() }
        c.handle(.started(1)); c.handle(.ended(1,.released)); c.handle(.started(2)); c.handle(.ended(2,.released))
        await waitUntil({ target.typed.count == 2 }, controller: c)
        XCTAssertEqual(target.typed, ["First ","Second "]); XCTAssertEqual(a.samples.count, 0); XCTAssertEqual(b.samples.count, 0)
    }
    @MainActor func testOutOfOrderMicrophoneCompletionStillSpokenOrder() async {
        let speech = FakeSpeech(), target = FakeTextTarget(), a = FakeCapture(), b = FakeCapture(); a.deferred = true
        var captures = [a,b], settings = AppSettings(); settings.insertMode = .type
        let c = DictationController(settings: settings, speech: speech, target: target, makeCapture: { captures.removeFirst() }, log: testLog()); defer { c.shutdown() }
        c.handle(.started(1)); c.handle(.ended(1,.released)); c.handle(.started(2)); c.handle(.ended(2,.released))
        XCTAssertEqual(speech.calls, 0)
        a.finishCallback?(); a.finishCallback = nil
        await waitUntil({ target.typed.count == 2 }, controller: c)
        XCTAssertEqual(target.typed, ["First ","Second "])
    }
    @MainActor func testCancellationAndQuickTapNeverTranscribe() {
        for reason in [SessionEndReason.cancelled, .quickTap, .keysLost] {
            let speech = FakeSpeech(), capture = FakeCapture()
            let c = DictationController(settings: AppSettings(), speech: speech, target: FakeTextTarget(), makeCapture: { capture }, log: testLog())
            c.handle(.started(1)); c.handle(.ended(1,reason))
            XCTAssertEqual(speech.calls, 0); XCTAssertEqual(capture.samples.count, 0); c.shutdown()
        }
    }
    @MainActor func testNoInsertionWhileAnotherRecordingActive() async {
        let speech = FakeSpeech(), target = FakeTextTarget(); var settings = AppSettings(); settings.insertMode = .type
        let c = DictationController(settings: settings, speech: speech, target: target, makeCapture: { FakeCapture() }, log: testLog()); defer { c.shutdown() }
        c.handle(.started(1)); c.handle(.ended(1,.released)); c.handle(.started(2))
        try? await Task.sleep(nanoseconds: 80_000_000); c.tick(); XCTAssertTrue(target.typed.isEmpty)
        c.handle(.ended(2,.cancelled)); await waitUntil({ target.typed.count == 1 }, controller: c)
    }
    @MainActor func testFocusChangedDuringRecognitionUsesRecovery() async {
        let target = FakeTextTarget(), capture = FakeCapture(); capture.deferred = true
        let c = DictationController(settings: AppSettings(), speech: FakeSpeech(), target: target, makeCapture: { capture }, log: testLog()); defer { c.shutdown() }
        c.handle(.started(1)); c.handle(.ended(1,.released)); target.current = .init(pid: 200)
        capture.finishCallback?(); capture.finishCallback = nil
        await waitUntil({ c.canCopyLast }, controller: c)
        XCTAssertTrue(target.pasted.isEmpty); XCTAssertTrue(target.typed.isEmpty); XCTAssertEqual(target.clipboard.text, "First ")
    }
    @MainActor func testLastDictationExpiresAndQuitClears() async {
        var clock = 0.0, settings = AppSettings(); settings.insertMode = .type
        let c = DictationController(settings: settings, speech: FakeSpeech(), target: FakeTextTarget(), makeCapture: { FakeCapture() }, log: testLog(), now: { clock })
        c.handle(.started(1)); c.handle(.ended(1,.released)); await waitUntil({ c.canCopyLast }, controller: c)
        clock = 121; c.tick(); XCTAssertFalse(c.canCopyLast); c.shutdown(); XCTAssertFalse(c.canCopyLast)
    }
    @MainActor func testSleepCancelsPendingAudio() {
        let capture = FakeCapture(), speech = FakeSpeech()
        let c = DictationController(settings: AppSettings(), speech: speech, target: FakeTextTarget(), makeCapture: { capture }, log: testLog())
        c.handle(.started(1)); c.setSuspended(true); XCTAssertFalse(c.isRecording); XCTAssertEqual(capture.samples.count, 0); XCTAssertEqual(speech.calls, 0); c.shutdown()
    }
    @MainActor func testRecognitionFailureStillWipes() async {
        let capture = FakeCapture(), speech = FakeSpeech(); speech.shouldThrow = true
        let c = DictationController(settings: AppSettings(), speech: speech, target: FakeTextTarget(), makeCapture: { capture }, log: testLog()); defer { c.shutdown() }
        c.handle(.started(1)); c.handle(.ended(1,.released)); await waitUntil({ capture.samples.count == 0 }, controller: c)
        XCTAssertFalse(c.canCopyLast)
    }
    @MainActor func testMaxDurationStopsAndKeepsAudio() async {
        let capture = FakeCapture(), target = FakeTextTarget(); var settings = AppSettings(); settings.insertMode = .type
        let c = DictationController(settings: settings, speech: FakeSpeech(), target: target, makeCapture: { capture }, log: testLog()); defer { c.shutdown() }
        c.handle(.started(1)); capture.onLimit?(); await waitUntil({ !target.typed.isEmpty }, controller: c); XCTAssertFalse(c.isRecording)
    }
    @MainActor func testDeviceFailureDiscards() {
        let capture = FakeCapture(), speech = FakeSpeech()
        let c = DictationController(settings: AppSettings(), speech: speech, target: FakeTextTarget(), makeCapture: { capture }, log: testLog())
        c.handle(.started(1)); capture.onFailure?(); XCTAssertFalse(c.isRecording); XCTAssertEqual(capture.samples.count, 0); XCTAssertEqual(speech.calls, 0); c.shutdown()
    }
    private func testLog() -> OperationalLog { OperationalLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("MacDictateTests-\(ProcessInfo.processInfo.processIdentifier)")) }
}
