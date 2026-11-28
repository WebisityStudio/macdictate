import Foundation

/// Monotonic elapsed time that includes system sleep, so recovery expires on wake.
public enum PrivacyClock {
    private static let origin = ContinuousClock.now
    public static var now: TimeInterval {
        let elapsed = origin.duration(to: ContinuousClock.now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1_000_000_000_000_000_000
    }
}
