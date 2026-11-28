import Foundation
import CORTBridge

public final class Cancellation: @unchecked Sendable {
    let raw: OpaquePointer
    public init() { raw = md_cancel_create()! }
    public func cancel() { md_cancel_set(raw) }
    public var isCancelled: Bool { md_cancelled(raw) != 0 }
    deinit { md_cancel_free(raw) }
}
public protocol SpeechRecognizing: AnyObject, Sendable {
    func transcribe(_ samples: AudioSamples, settings: AppSettings, cancellation: Cancellation) throws -> String
}
public enum RecognitionError: Error, LocalizedError {
    case runtime(String), cancelled, notReady
    public var errorDescription: String? {
        switch self { case .runtime(let reason): return reason; case .cancelled: return "Dictation cancelled."; case .notReady: return "Speech model is not ready." }
    }
}
/// All session access is serialized; UI callers schedule load and recognition on a worker queue.
public final class ParakeetTranscriber: SpeechRecognizing, @unchecked Sendable {
    private let lock = NSLock()
    private var recognizer: OpaquePointer?
    private var vocabulary: ParakeetDecoder.Vocabulary?
    public private(set) var verification: ModelVerification?
    public let directory: URL
    public init(directory: URL = PilotModel.defaultDirectory) { self.directory = directory }
    public func load(threads: Int = 0) throws {
        lock.lock(); defer { lock.unlock() }
        if recognizer != nil { return }
        let check = PilotModel.verifyDirectory(directory); verification = check
        guard check.check == .ok else { throw check }
        let vocab = try ParakeetDecoder.loadVocab(String(contentsOf: directory.appendingPathComponent("vocab.txt"), encoding: .utf8).components(separatedBy: .newlines))
        guard vocab.tokens.count == 1025, vocab.blankIndex == 1024 else { throw ParakeetDecoder.VocabularyError.invalidShape }
        var error = [CChar](repeating: 0, count: 1024)
        let engine = directory.path.withCString { md_create($0, Int32(ParakeetDecoder.chooseThreadCount(configured: threads)), &error, error.count) }
        guard let engine else { throw RecognitionError.runtime(String(cString: error)) }
        recognizer = engine; vocabulary = vocab
    }
    public func transcribe(_ samples: AudioSamples, settings: AppSettings, cancellation: Cancellation = Cancellation()) throws -> String {
        lock.lock(); defer { samples.wipe(); lock.unlock() }
        guard let recognizer, let vocabulary else { throw RecognitionError.notReady }
        guard !cancellation.isCancelled else { throw RecognitionError.cancelled }
        guard SpeechGate.hasVoice(SpeechGate.levels(samples.buffer), silenceThreshold: settings.silenceThreshold, minVoicedMs: settings.minVoicedMs) else { return "" }
        let trimmed = ParakeetAudio.trimSilence(samples.buffer)
        let view = UnsafeBufferPointer(start: samples.pointer.advanced(by: trimmed.lowerBound), count: trimmed.count)
        var text = ""
        for range in ParakeetAudio.splitLongAudio(view) where !range.isEmpty {
            if cancellation.isCancelled { throw RecognitionError.cancelled }
            var tokens: UnsafeMutablePointer<Int32>?, count = 0
            var error = [CChar](repeating: 0, count: 1024)
            let success = md_transcribe(recognizer, samples.pointer.advanced(by: trimmed.lowerBound + range.lowerBound), range.count, cancellation.raw, &tokens, &count, &error, error.count)
            defer { if let tokens { md_free_tokens(tokens, count) } }
            if cancellation.isCancelled { throw RecognitionError.cancelled }
            guard success != 0 else { throw RecognitionError.runtime(String(cString: error)) }
            let part = ParakeetDecoder.decodeTokens(tokens.map { Array(UnsafeBufferPointer(start: $0, count: count)) } ?? [], vocabulary: vocabulary)
            if !part.isEmpty { text += (text.isEmpty ? "" : " ") + part }
        }
        return TranscriptText.tidy(text, customWords: settings.customWords)
    }
    deinit { if let recognizer { md_destroy(recognizer) } }
}
