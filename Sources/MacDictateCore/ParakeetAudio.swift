import Foundation
import CORTBridge

/// Unique, explicitly wiped storage. No Swift Array copy-on-write copies of captured audio.
public final class AudioSamples: @unchecked Sendable {
    public let capacity: Int
    public private(set) var count: Int = 0
    public let pointer: UnsafeMutablePointer<Float>
    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        pointer = .allocate(capacity: self.capacity)
        pointer.initialize(repeating: 0, count: self.capacity)
    }
    public convenience init(_ values: [Float]) {
        self.init(capacity: values.count)
        values.withUnsafeBufferPointer { append($0) }
    }
    public func append(_ values: UnsafeBufferPointer<Float>) {
        let n = min(values.count, capacity - count)
        if n > 0, let base = values.baseAddress { pointer.advanced(by: count).update(from: base, count: n); count += n }
    }
    public var buffer: UnsafeBufferPointer<Float> { .init(start: pointer, count: count) }
    public func wipe() { md_wipe(pointer, capacity * MemoryLayout<Float>.stride); count = 0 }
    deinit { wipe(); pointer.deallocate() }
}
public struct AudioLevel: Equatable {
    public let samples: Int
    public let meanAbs: Float
    public init(samples: Int, meanAbs: Float) { self.samples = samples; self.meanAbs = meanAbs }
}
public enum SpeechGate {
    public static let sampleRate = 16_000
    public static let absoluteFloor: Float = 0.0005
    public static func levels(_ samples: UnsafeBufferPointer<Float>) -> [AudioLevel] {
        stride(from: 0, to: samples.count, by: 320).map { start in
            let end = min(samples.count, start + 320)
            var energy: Float = 0
            for i in start..<end { energy += abs(samples[i]) }
            return .init(samples: end - start, meanAbs: energy / Float(end - start))
        }
    }
    public static func threshold(_ levels: [AudioLevel], silenceThreshold: Float = 0.004) -> Float {
        guard !levels.isEmpty else { return absoluteFloor }
        let sorted = levels.map(\.meanAbs).sorted()
        let floor = sorted[Int(Double(sorted.count - 1) * 0.10)]
        return max(absoluteFloor, min(silenceThreshold > 0 ? silenceThreshold : absoluteFloor, floor * 2.5))
    }
    public static func hasVoice(_ levels: [AudioLevel], silenceThreshold: Float = 0.004, minVoicedMs: Int = 120) -> Bool {
        let threshold = threshold(levels, silenceThreshold: silenceThreshold)
        let voiced = levels.filter { $0.meanAbs >= threshold }.reduce(0) { $0 + $1.samples }
        return Double(voiced) / 16 >= Double(max(0, minVoicedMs))
    }
}
public enum AudioError: Error { case invalidWAV, unsupportedWAV }
public enum ParakeetAudio {
    public static let sampleRate = 16_000
    public static let maxChunkSeconds = 90
    public static func parsePCM16MonoWAV(_ bytes: Data) throws -> AudioSamples {
        func text(_ p: Int) -> String { String(decoding: bytes[p..<p+4], as: UTF8.self) }
        func u16(_ p: Int) -> UInt16 { UInt16(bytes[p]) | UInt16(bytes[p+1]) << 8 }
        func u32(_ p: Int) -> UInt32 { UInt32(u16(p)) | UInt32(u16(p+2)) << 16 }
        guard bytes.count >= 44, text(0) == "RIFF", text(8) == "WAVE" else { throw AudioError.invalidWAV }
        var position = 12, format: (UInt16, UInt16, UInt32, UInt16)?
        while position + 8 <= bytes.count {
            let id = text(position), size = Int(u32(position+4)), start = position+8
            guard size <= bytes.count - start else { throw AudioError.invalidWAV }
            if id == "fmt ", size >= 16 { format = (u16(start), u16(start+2), u32(start+4), u16(start+14)) }
            if id == "data" {
                guard let f = format else { throw AudioError.invalidWAV }
                guard f.0 == 1, f.1 == 1, f.2 == 16_000, f.3 == 16, size.isMultiple(of: 2) else { throw AudioError.unsupportedWAV }
                let samples = AudioSamples(capacity: size/2)
                for i in 0..<(size/2) {
                    var value = Float(Int16(bitPattern: u16(start+i*2))) / 32768
                    withUnsafePointer(to: &value) { samples.append(.init(start: $0, count: 1)) }
                }
                return samples
            }
            position = start + size + (size & 1)
        }
        throw AudioError.invalidWAV
    }
    /// Range views keep trimming and splitting from duplicating private audio.
    public static func trimSilence(_ samples: UnsafeBufferPointer<Float>, sampleRate: Int = sampleRate, padMs: Int = 200) -> Range<Int> {
        let frame = max(1, sampleRate/50), frameCount = samples.count/max(1, sampleRate/50)
        guard frameCount >= 4 else { return 0..<samples.count }
        let energies: [Float] = (0..<frameCount).map { f in
            var sum: Float = 0; for i in f*frame..<(f+1)*frame { sum += abs(samples[i]) }; return sum/Float(frame)
        }
        let peak = energies.max() ?? 0
        guard peak >= SpeechGate.absoluteFloor else { return 0..<samples.count }
        let sorted = energies.sorted(), floor = sorted[Int(Double(energies.count-1)*0.1)]
        let threshold = max(SpeechGate.absoluteFloor, min(peak * 0.12, max(floor*2.5, 0.002)))
        guard let first = energies.firstIndex(where: { $0 >= threshold }), let last = energies.lastIndex(where: { $0 >= threshold }) else { return 0..<samples.count }
        let padding = max(0, sampleRate*padMs/1000)
        return max(0, first*frame-padding)..<min(samples.count, (last+1)*frame+padding)
    }
    public static func splitLongAudio(_ samples: UnsafeBufferPointer<Float>, sampleRate: Int = sampleRate, maxChunkSeconds: Int = maxChunkSeconds) -> [Range<Int>] {
        let limit = max(sampleRate, sampleRate*maxChunkSeconds), window = max(1, sampleRate/5), step = max(1, sampleRate/20)
        var result: [Range<Int>] = [], offset = 0
        while samples.count-offset > limit {
            let start = offset+Int(Double(limit)*0.85), end = offset+limit-window
            var split = offset+limit, best = Float.greatestFiniteMagnitude
            if start <= end {
                for p in stride(from: start, through: end, by: step) {
                    var energy: Float = 0; for i in p..<p+window { energy += abs(samples[i]) }
                    if energy < best { best = energy; split = p+window/2 }
                }
            }
            result.append(offset..<split); offset = split
        }
        result.append(offset..<samples.count)
        return result
    }
}
