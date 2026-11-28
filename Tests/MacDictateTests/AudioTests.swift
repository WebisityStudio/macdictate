import XCTest
@testable import MacDictateCore

final class AudioTests: XCTestCase {
    func wav(_ samples: [Int16], rate: UInt32 = 16000, extra: Bool = false) -> Data {
        var bytes = Data()
        func ascii(_ string: String) { bytes.append(contentsOf: string.utf8) }
        func u16(_ value: UInt16) { bytes.append(UInt8(truncatingIfNeeded: value)); bytes.append(UInt8(truncatingIfNeeded: value >> 8)) }
        func u32(_ value: UInt32) { u16(UInt16(truncatingIfNeeded: value)); u16(UInt16(truncatingIfNeeded: value >> 16)) }
        ascii("RIFF"); u32(UInt32(36+samples.count*2+(extra ? 10 : 0))); ascii("WAVE")
        if extra { ascii("JUNK"); u32(1); bytes.append(contentsOf: [7,0]) }
        ascii("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate*2); u16(2); u16(16)
        ascii("data"); u32(UInt32(samples.count*2)); samples.forEach { u16(UInt16(bitPattern: $0)) }
        return bytes
    }
    func testPCMNormalization() throws { let s = try ParakeetAudio.parsePCM16MonoWAV(wav([.min,0,.max])); XCTAssertEqual(s.pointer[0], -1); XCTAssertEqual(s.pointer[1], 0); XCTAssertEqual(s.pointer[2], 32767.0/32768.0) }
    func testOddExtraRIFFChunk() throws { let s = try ParakeetAudio.parsePCM16MonoWAV(wav([123,-456], extra: true)); XCTAssertEqual(s.count, 2); XCTAssertEqual(s.pointer[1], -456.0/32768) }
    func testUnsupportedSampleRate() { XCTAssertThrowsError(try ParakeetAudio.parsePCM16MonoWAV(wav([1], rate: 44100))) }
    func testTruncatedWAVRejected() { var bytes = wav([1,2]); bytes.removeLast(); XCTAssertThrowsError(try ParakeetAudio.parsePCM16MonoWAV(bytes)) }
    func testInvalidHeaderRejected() { XCTAssertThrowsError(try ParakeetAudio.parsePCM16MonoWAV(Data(repeating: 0, count: 80))) }
    func testSilenceTrimKeeps200msPadding() {
        let s = AudioSamples(Array(repeating: 0, count: 16000)+Array(repeating: 0.2, count: 16000)+Array(repeating: 0, count: 16000))
        XCTAssertEqual(ParakeetAudio.trimSilence(s.buffer), 12800..<35200)
    }
    func testTinyAudioIsNotClipped() { let s = AudioSamples([0,0.1,0]); XCTAssertEqual(ParakeetAudio.trimSilence(s.buffer), 0..<3) }
    func testSilentAudioPreservedForGate() { let s = AudioSamples(Array(repeating: 0, count: 16000)); XCTAssertEqual(ParakeetAudio.trimSilence(s.buffer), 0..<16000); XCTAssertFalse(SpeechGate.hasVoice(SpeechGate.levels(s.buffer))) }
    func testLongAudioSplitsAtQuietValleyWithoutLoss() {
        var values = Array(repeating: Float(0.3), count: 21_000)
        for i in 8_800..<9_100 { values[i] = 0 }
        let s = AudioSamples(values)
        let chunks = ParakeetAudio.splitLongAudio(s.buffer, sampleRate: 1000, maxChunkSeconds: 10)
        XCTAssertEqual(chunks[0].upperBound, 8900)
        XCTAssertEqual(chunks.reduce(0) { $0+$1.count }, s.count)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 10_000 })
        for i in 1..<chunks.count { XCTAssertEqual(chunks[i-1].upperBound, chunks[i].lowerBound) }
    }
    func testNinetySecondsIsOneChunk() { let s = AudioSamples(capacity: 16000*90); let zeros = [Float](repeating: 0, count: s.capacity); zeros.withUnsafeBufferPointer { s.append($0) }; XCTAssertEqual(ParakeetAudio.splitLongAudio(s.buffer).count, 1) }
    func testAdaptiveGateAcceptsQuietVoiceAboveFloor() { XCTAssertTrue(SpeechGate.hasVoice([.init(samples: 16000, meanAbs: 0.0001), .init(samples: 3200, meanAbs: 0.001)])) }
    func testGateRejectsLessThan120ms() { XCTAssertFalse(SpeechGate.hasVoice([.init(samples: 16000, meanAbs: 0), .init(samples: 1600, meanAbs: 0.4)])) }
    func testGateRejectsDeadMicrophone() { XCTAssertFalse(SpeechGate.hasVoice([.init(samples: 32000, meanAbs: 0.00001)])) }
    func testAudioStorageWipesFullCapacity() { let s = AudioSamples([1,2,3]); s.wipe(); XCTAssertEqual(s.count, 0); XCTAssertEqual(Array(UnsafeBufferPointer(start: s.pointer, count: s.capacity)), [0,0,0]) }
    func testAudioStorageCannotOverflow() { let s = AudioSamples(capacity: 2); [Float(1),2,3].withUnsafeBufferPointer { s.append($0) }; XCTAssertEqual(s.count, 2); XCTAssertEqual(s.pointer[1], 2) }
}
