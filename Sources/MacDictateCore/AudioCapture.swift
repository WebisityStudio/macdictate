import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import CORTBridge

public struct Microphone: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let deviceID: AudioDeviceID
    public static func available() -> [Microphone] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size)/MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.compactMap { device in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            func string(_ selector: AudioObjectPropertySelector) -> String? {
                var prop = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                var value: Unmanaged<CFString>?, bytes = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                guard AudioObjectGetPropertyData(device, &prop, 0, nil, &bytes, &value) == noErr else { return nil }
                return value?.takeRetainedValue() as String?
            }
            guard let uid = string(kAudioDevicePropertyDeviceUID) else { return nil }
            return .init(id: uid, name: string(kAudioObjectPropertyName) ?? "Microphone", deviceID: device)
        }
    }
}
public enum CaptureError: Error { case permission, missingDevice, unavailable, conversion, stalled }
public protocol AudioCapturing: AnyObject {
    var onLevel: ((Float) -> Void)? { get set }
    var onFailure: (() -> Void)? { get set }
    var onLimit: (() -> Void)? { get set }
    func start(microphoneUID: String)
    func finish(keep: Bool, completion: @escaping (AudioSamples?) -> Void)
}
/// Engine lifecycle on one worker queue; tap-owned storage protected by a small lock.
public final class AudioCapture: AudioCapturing, @unchecked Sendable {
    public var onLevel: ((Float) -> Void)?
    public var onFailure: (() -> Void)?
    public var onLimit: (() -> Void)?
    private let queue = DispatchQueue(label: "MacDictate.capture", qos: .userInitiated)
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var tapInstalled = false
    private var samples: AudioSamples?
    private var lastBufferAt = 0.0
    private var startedAt = 0.0
    private var failed = false
    private var limitSent = false
    private var timer: DispatchSourceTimer?
    private var configurationObserver: NSObjectProtocol?
    public init() {}
    public func start(microphoneUID: String) {
        queue.async { [self] in
            do { try open(microphoneUID: microphoneUID) }
            catch { lock.lock(); failed = true; lock.unlock(); shutdown(); DispatchQueue.main.async { self.onFailure?() } }
        }
    }
    private func open(microphoneUID: String) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw CaptureError.permission }
        let engine = AVAudioEngine(); self.engine = engine
        let input = engine.inputNode
        if !microphoneUID.isEmpty {
            guard var device = Microphone.available().first(where: { $0.id == microphoneUID })?.deviceID, let unit = input.audioUnit else { throw CaptureError.missingDevice }
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { throw CaptureError.unavailable }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let destination = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: destination) else { throw CaptureError.unavailable }
        converter.downmix = true
        converter.primeMethod = .none
        lock.lock(); samples = AudioSamples(capacity: 16_000 * 300); startedAt = ProcessInfo.processInfo.systemUptime; lastBufferAt = startedAt; lock.unlock()
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            defer {
                for audio in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) { md_wipe(audio.mData, Int(audio.mDataByteSize)) }
            }
            guard let samples = self.samples, !self.failed else { return }
            self.lastBufferAt = ProcessInfo.processInfo.systemUptime
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16_000 / format.sampleRate)) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: capacity) else { self.failFromTap(); return }
            var supplied = false, error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return buffer
            }
            defer {
                for audio in UnsafeMutableAudioBufferListPointer(converted.mutableAudioBufferList) { md_wipe(audio.mData, Int(capacity) * MemoryLayout<Float>.size) }
            }
            guard status != .error, error == nil, let data = converted.floatChannelData?[0] else { self.failFromTap(); return }
            let count = Int(converted.frameLength)
            var peak: Float = 0
            for i in 0..<count { if !data[i].isFinite { data[i] = 0 }; peak = max(peak, abs(data[i])) }
            samples.append(.init(start: data, count: count))
            let level = min(1, peak)
            DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
            if samples.count == samples.capacity, !self.limitSent { self.limitSent = true; DispatchQueue.main.async { [weak self] in self?.onLimit?() } }
        }
        tapInstalled = true
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in self?.fail() }
        }
        engine.prepare(); try engine.start()
        let timer = DispatchSource.makeTimerSource(queue: queue); self.timer = timer
        timer.schedule(deadline: .now() + 1, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let stalled = ProcessInfo.processInfo.systemUptime - self.lastBufferAt > 3; let maxed = ProcessInfo.processInfo.systemUptime - self.startedAt >= 300; self.lock.unlock()
            if stalled { self.fail() }
            else if maxed { DispatchQueue.main.async { [weak self] in self?.onLimit?() } }
        }
        timer.resume()
    }
    private func failFromTap() { failed = true; DispatchQueue.main.async { [weak self] in self?.onFailure?() } }
    private func fail() {
        lock.lock(); let already = failed; failed = true; lock.unlock()
        if !already { shutdown(); DispatchQueue.main.async { [weak self] in self?.onFailure?() } }
    }
    private func shutdown() {
        timer?.cancel(); timer = nil
        if let observer = configurationObserver { NotificationCenter.default.removeObserver(observer); configurationObserver = nil }
        if let engine { engine.stop(); if tapInstalled { engine.inputNode.removeTap(onBus: 0) } }; tapInstalled = false; engine = nil
    }
    public func finish(keep: Bool, completion: @escaping (AudioSamples?) -> Void) {
        queue.async { [self] in
            shutdown()
            lock.lock()
            let result = samples; samples = nil
            let shouldKeep = keep && !failed
            if !shouldKeep { result?.wipe() }
            lock.unlock()
            DispatchQueue.main.async { completion(shouldKeep ? result : nil) }
        }
    }
    deinit { timer?.cancel(); if let observer = configurationObserver { NotificationCenter.default.removeObserver(observer) }; engine?.stop(); samples?.wipe() }
}
