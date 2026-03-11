#!/usr/bin/env swift
// Run with: swift CheckFrameRates.swift
// Prints detailed frame rate info for each format to diagnose 640 vs 600 fps.
import AVFoundation
import CoreMedia

func formatCMTime(_ t: CMTime) -> String {
    guard t.isValid, t.seconds.isFinite else { return "invalid" }
    let fps = 1.0 / t.seconds
    return String(format: "%.6f s (%.2f fps)", t.seconds, fps)
}

print("=== Frame rate details for video capture devices ===\n")

let devices = AVCaptureDevice.DiscoverySession(
    deviceTypes: [.externalUnknown, .builtInWideAngleCamera],
    mediaType: .video,
    position: .unspecified
).devices

for device in devices {
    print("Device: \(device.localizedName)")
    print("  Model: \(device.modelID)\n")

    for (index, format) in device.formats.enumerated() {
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        for range in format.videoSupportedFrameRateRanges {
            let minFps = range.minFrameRate
            let maxFps = range.maxFrameRate
            let minDur = range.minFrameDuration
            let maxDur = range.maxFrameDuration

            let computedMinFps = 1.0 / CMTimeGetSeconds(minDur)
            let computedMaxFps = 1.0 / CMTimeGetSeconds(maxDur)

            print("  [\(index)] \(dims.width)×\(dims.height)")
            print("      minFrameDuration: \(formatCMTime(minDur))  → computed: \(String(format: "%.4f", computedMaxFps)) fps")
            print("      maxFrameDuration: \(formatCMTime(maxDur))  → computed: \(String(format: "%.4f", computedMinFps)) fps")
            print("      range.minFrameRate: \(minFps), range.maxFrameRate: \(maxFps)")
            if abs(maxFps - 640) < 50 || abs(maxFps - 600) < 50 {
                print("      ^^^ near 640/600 fps")
            }
            print("")
        }
    }
    print("---")
}
