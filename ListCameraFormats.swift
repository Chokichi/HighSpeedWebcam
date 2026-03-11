#!/usr/bin/env swift
import AVFoundation
import CoreMedia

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
    
    // Exposure capabilities (duration/ISO min/max unavailable on macOS; only mode support)
    print("  Exposure modes:")
    print("    Custom: \(device.isExposureModeSupported(.custom) ? "supported" : "not supported")")
    print("    Locked: \(device.isExposureModeSupported(.locked) ? "supported" : "not supported")")
    print("    Continuous auto: \(device.isExposureModeSupported(.continuousAutoExposure) ? "supported" : "not supported")")
    
    print("  Formats: \(device.formats.count)\n")
    
    for (index, format) in device.formats.enumerated() {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let fourcc = format.formatDescription.mediaSubType.rawValue
        let fourccStr = String(format: "%c%c%c%c",
            (fourcc >> 24) & 0xFF, (fourcc >> 16) & 0xFF,
            (fourcc >> 8) & 0xFF, fourcc & 0xFF)
        
        print("  [\(index)] \(dimensions.width)x\(dimensions.height) (\(fourccStr))")
        
        for range in format.videoSupportedFrameRateRanges {
            let minFps = range.minFrameRate
            let maxFps = range.maxFrameRate
            print("       Frame rate: \(minFps) - \(maxFps) fps")
        }
        print("")
    }
    print("---")
}
