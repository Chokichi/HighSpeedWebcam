import AppKit
import Foundation

/// Settings for automatic golf-shot capture using ROI change detection.
struct AutoCaptureSettings {
    /// Number of frames to keep in the rolling buffer. ~30 frames around the hit is a good starting point.
    var bufferSize: Int = 60

    /// Number of frames to smooth the frame-difference signal over (reduces noise).
    var smoothingWindow: Int = 5

    /// Threshold for change detection. Higher = less sensitive (requires more change to trigger).
    var changeThreshold: Double = 15.0

    /// Seconds to wait after a trigger before allowing another (avoids double-capture).
    var cooldownSeconds: Double = 2.0

    /// Region of interest (normalized 0–1). Origin top-left.
    var roi: CGRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)

    static let bufferSizeRange = 30...300
    static let smoothingRange = 1...21
    static let thresholdRange = 1.0...100.0
    static let cooldownSecondsRange = 0.5...10.0
}
