#!/usr/bin/env swift
import AVFoundation
import CoreMedia

func formatFourCC(_ raw: FourCharCode) -> String {
    let big = raw.bigEndian
    let bytes: [CChar] = [
        CChar((big >> 24) & 0xFF),
        CChar((big >> 16) & 0xFF),
        CChar((big >> 8) & 0xFF),
        CChar(big & 0xFF),
        0
    ]
    return String(cString: bytes)
}

func formatCMTime(_ t: CMTime) -> String {
    guard t.isValid, t.seconds.isFinite else { return "invalid" }
    return String(format: "%.6f s", t.seconds)
}

print("=== Available Video Capture Devices ===\n")

let devices = AVCaptureDevice.DiscoverySession(
    deviceTypes: [.external, .builtInWideAngleCamera],
    mediaType: .video,
    position: .unspecified
).devices

if devices.isEmpty {
    print("No video capture devices found.")
    exit(1)
}

for device in devices {
    print("Device: \(device.localizedName)")
    print("  Unique ID: \(device.uniqueID)")
    print("  Model: \(device.modelID)")

    print("  Exposure modes:")
    print("    Custom: \(device.isExposureModeSupported(.custom) ? "supported" : "not supported")")
    print("    Locked: \(device.isExposureModeSupported(.locked) ? "supported" : "not supported")")
    print("    Continuous auto: \(device.isExposureModeSupported(.continuousAutoExposure) ? "supported" : "not supported")")

    print("  Current:")
    print("    exposureMode rawValue: \(device.exposureMode.rawValue)")
    print("    isAdjustingExposure: \(device.isAdjustingExposure)")
    print("    activeVideoMinFrameDuration: \(formatCMTime(device.activeVideoMinFrameDuration))")
    print("    activeVideoMaxFrameDuration: \(formatCMTime(device.activeVideoMaxFrameDuration))")

    let active = device.activeFormat
    let activeDims = CMVideoFormatDescriptionGetDimensions(active.formatDescription)
    let activeFourCC = formatFourCC(active.formatDescription.mediaSubType.rawValue)
    print("    activeFormat: \(activeDims.width)x\(activeDims.height) (\(activeFourCC))")

    print("  Formats:")
    for (index, format) in device.formats.enumerated() {
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let fourcc = formatFourCC(format.formatDescription.mediaSubType.rawValue)
        let activeMark = (format == active) ? "*" : " "
        print("  \(activeMark)[\(index)] \(dims.width)x\(dims.height) (\(fourcc))")

        for range in format.videoSupportedFrameRateRanges {
            print(String(format: "       %.3f - %.3f fps",
                         range.minFrameRate, range.maxFrameRate))
        }
    }

    print("\n---")
}