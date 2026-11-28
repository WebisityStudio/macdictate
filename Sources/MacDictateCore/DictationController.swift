import Foundation

public enum IndicatorCue: Equatable { case hidden, listening(String), working, done, notice(String) }
@MainActor public final class DictationController {
    public var settings: AppSettings
    public var onCue: ((IndicatorCue, InsertionTarget?) -> Void)?
    public var onLevel: ((Float) -> Void)?
    public var onSessionStop: ((SessionEndReason) -> Void)?
    public var onStateChange: (() -> Void)?
    public private(set) var isRecording = false
    public private(set) var enabled = true
    public var canCopyLast: Bool { lastText != nil && now() < lastUntil }
    private final class Session {
        let id: UInt64, target: InsertionTarget, settings: AppSettings, epoch: Int
        let capture: AudioCapturing
        init(_ id: UInt64, _ target: InsertionTarget, _ settings: AppSettings, _ epoch: Int, _ capture: AudioCapturing) { self.id = id; self.target = target; self.settings = settings; self.epoch = epoch; self.capture = capture }
    }
    private struct Job: @unchecked Sendable { let session: Session; let samples: AudioSamples; let cancellation: Cancellation }
    private struct Delivery { let session: Session; let text: String; let queuedAt: TimeInterval }
    private let speech: SpeechRecognizing
    private let target: TextTarget
    private let inserter: TextInserter
    private let makeCapture: () -> AudioCapturing
    private let log: OperationalLog
    private let now: () -> TimeInterval
    private let worker = DispatchQueue(label: "MacDictate.recognition", qos: .userInitiated)
    private var recording: Session?
    private var pendingJobs: [Job] = []
    private var activeCancellation: Cancellation?
    private var deliveries: [Delivery] = []
    private var inserting = false
    private var inFlight = 0
    private var finishing: [UInt64: (Session, AudioSamples?)] = [:]
    private var finishOrder: [UInt64] = []
    private var epoch = 0
    private var suspended = false
    private var stopped = false
    private var lastText: String?
    private var lastUntil: TimeInterval = 0
    private var hideAt: TimeInterval = 0
    private var deferredNotice: String?
    public init(settings: AppSettings, speech: SpeechRecognizing, target: TextTarget, makeCapture: @escaping () -> AudioCapturing = { AudioCapture() }, log: OperationalLog = OperationalLog(), now: @escaping () -> TimeInterval = { PrivacyClock.now }) {
        self.settings = settings; self.speech = speech; self.target = target; self.inserter = TextInserter(target: target, now: now); self.makeCapture = makeCapture; self.log = log; self.now = now
    }
    public func handle(_ action: HotkeyAction) {
        switch action { case .started(let id): start(id); case .ended(let id, let reason): finish(id, reason: reason) }
    }
    private func start(_ id: UInt64) {
        guard enabled, !stopped, !suspended, recording == nil else { return }
        guard inFlight < 8 else { showNotice("Catching up. Try again in a moment."); onSessionStop?(.cancelled); return }
        let capture = makeCapture(), session = Session(id, target.currentTarget(), settings, epoch, capture)
        recording = session; isRecording = true; hideAt = 0; onStateChange?()
        capture.onLevel = { [weak self, weak session] level in
            MainActor.assumeIsolated { guard let self, self.recording === session else { return }; self.onLevel?(level) }
        }
        capture.onFailure = { [weak self, weak session] in
            MainActor.assumeIsolated { guard let self, let session, self.recording === session else { return }; self.log.record(.captureFailed); self.onSessionStop?(.cancelled); self.finish(session.id, reason: .cancelled); self.showNotice("Microphone unavailable. Check Settings.") }
        }
        capture.onLimit = { [weak self, weak session] in
            MainActor.assumeIsolated { guard let self, let session, self.recording === session else { return }; self.onSessionStop?(.stopped); self.finish(session.id, reason: .stopped) }
        }
        capture.start(microphoneUID: session.settings.microphoneUID); log.record(.captureStarted)
        DispatchQueue.main.asyncAfter(deadline: .now()+0.18) { [weak self, weak session] in
            guard let self, let session, self.recording === session else { return }; self.onCue?(.listening(session.target.appName), session.target)
        }
    }
    private func finish(_ id: UInt64, reason: SessionEndReason) {
        guard let session = recording, session.id == id else { return }
        recording = nil; isRecording = false; onStateChange?()
        let keep = reason == .released || reason == .stopped
        inFlight += 1; finishOrder.append(id)
        if keep { onCue?(.working, session.target) } else { log.record(.captureCancelled); refreshCue() }
        session.capture.finish(keep: keep) { [weak self] samples in
            MainActor.assumeIsolated {
                guard let self, !self.stopped else { samples?.wipe(); return }
                self.finishing[id] = (session, samples)
                self.drainFinished()
            }
        }
    }
    private func drainFinished() {
        while let id = finishOrder.first, let (session, samples) = finishing.removeValue(forKey: id) {
            finishOrder.removeFirst()
            if let samples, session.epoch == epoch, !suspended {
                pendingJobs.append(.init(session: session, samples: samples, cancellation: Cancellation()))
            } else { samples?.wipe(); inFlight -= 1 }
        }
        processNext(); refreshCue()
    }
    private func processNext() {
        guard activeCancellation == nil, !pendingJobs.isEmpty, !stopped else { return }
        let job = pendingJobs.removeFirst(); activeCancellation = job.cancellation
        let speech = speech
        worker.async { [weak self] in
            let result: Result<String, Error>
            defer { job.samples.wipe() }
            do { result = .success(try speech.transcribe(job.samples, settings: job.session.settings, cancellation: job.cancellation)) }
            catch { result = .failure(error) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.activeCancellation = nil
                if !self.stopped, !job.cancellation.isCancelled, job.session.epoch == self.epoch {
                    switch result {
                    case .success(let raw):
                        self.log.record(.recognitionFinished)
                        let text = TranscriptText.forInsertion(raw, trailingSpace: job.session.settings.addTrailingSpace)
                        if text.isEmpty { self.inFlight -= 1; self.showNotice("No speech detected") }
                        else { self.deliveries.append(.init(session: job.session, text: text, queuedAt: self.now())) }
                    case .failure: self.inFlight -= 1; self.log.record(.recognitionFailed); self.showNotice("Couldn’t transcribe. Try again.")
                    }
                } else { self.inFlight -= 1 }
                self.processNext(); self.tick()
            }
        }
    }
    public func tick() {
        if lastText != nil, now() >= lastUntil { lastText = nil; onStateChange?() }
        inserter.expire()
        if hideAt > 0, now() >= hideAt { hideAt = 0; refreshCue() }
        guard !stopped, !suspended, !inserting, !isRecording, let first = deliveries.first else { return }
        if target.modifiersHeld, now()-first.queuedAt < 4 { return }
        deliveries.removeFirst(); inserting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard !self.stopped else { self.inserting = false; return }
            if self.suspended || self.isRecording {
                self.deliveries.insert(first, at: 0); self.inserting = false; return
            }
            let result = await self.inserter.insert(first.text, settings: first.session.settings, into: first.session.target, forceRecovery: first.session.epoch != self.epoch)
            self.inserting = false; self.inFlight -= 1
            guard !self.stopped else { return }
            self.lastText = first.text; self.lastUntil = self.now()+120; self.onStateChange?()
            switch result {
            case .inserted: self.log.record(.delivered); if !self.isRecording { self.onCue?(.done, first.session.target); self.hideAt = self.now()+0.7 }
            case .recovery(let notice), .copyLast(let notice): self.log.record(.recoveryOffered); self.showNotice(notice)
            }
            self.tick()
        }
    }
    private func showNotice(_ notice: String) {
        if isRecording { deferredNotice = notice; return }
        onCue?(.notice(notice), nil); hideAt = now()+2.5
    }
    private func refreshCue() {
        guard !isRecording, hideAt == 0 else { return }
        if let notice = deferredNotice { deferredNotice = nil; showNotice(notice) }
        else { onCue?(inFlight > 0 ? .working : .hidden, nil) }
    }
    public func setEnabled(_ value: Bool) {
        enabled = value
        if !value, let session = recording { finish(session.id, reason: .cancelled) }
        onStateChange?()
    }
    public func setSuspended(_ value: Bool) {
        suspended = value
        if value {
            epoch += 1
            if let session = recording { finish(session.id, reason: .cancelled) }
            activeCancellation?.cancel()
            for job in pendingJobs { job.cancellation.cancel(); job.samples.wipe(); inFlight -= 1 }
            pendingJobs.removeAll()
            onCue?(.hidden, nil)
        } else { tick() }
    }
    public func copyLast() { if canCopyLast, let lastText, inserter.copyLast(lastText) { showNotice("Copied. Press Cmd+V") } }
    public func shutdown() {
        if let session = recording { finish(session.id, reason: .cancelled) }
        stopped = true; activeCancellation?.cancel()
        pendingJobs.forEach { $0.cancellation.cancel(); $0.samples.wipe() }; pendingJobs.removeAll()
        finishing.values.forEach { $0.1?.wipe() }; finishing.removeAll(); finishOrder.removeAll(); deliveries.removeAll()
        lastText = nil; inserter.clear(); onCue?(.hidden, nil); log.record(.stopped)
    }
}
