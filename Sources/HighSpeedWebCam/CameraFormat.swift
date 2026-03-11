import AVFoundation
import CoreMedia

/// A display-friendly representation of an AVCaptureDeviceFormat
struct CameraFormat: Identifiable {
    let id: String
    let width: Int32
    let height: Int32
    let pixelFormat: String
    let minFps: Double
    let maxFps: Double
    let avFormat: AVCaptureDevice.Format
    /// The frame rate range - use its minFrameDuration for target max fps
    let frameRateRange: AVFrameRateRange

    var resolution: String {
        "\(width)×\(height)"
    }

    var fpsDescription: String {
        if minFps == maxFps {
            return String(format: "%.0f fps", maxFps)
        }
        return String(format: "%.0f–%.0f fps", minFps, maxFps)
    }

    var displayName: String {
        "\(resolution) @ \(fpsDescription) (\(pixelFormat))"
    }

    init(format: AVCaptureDevice.Format, index: Int) {
        self.avFormat = format
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        self.width = dimensions.width
        self.height = dimensions.height

        let fourcc = format.formatDescription.mediaSubType.rawValue
        self.pixelFormat = String(format: "%c%c%c%c",
            (fourcc >> 24) & 0xFF, (fourcc >> 16) & 0xFF,
            (fourcc >> 8) & 0xFF, fourcc & 0xFF)

        let range = format.videoSupportedFrameRateRanges.first!
        self.frameRateRange = range
        self.minFps = range.minFrameRate
        self.maxFps = range.maxFrameRate

        self.id = "\(index)-\(width)x\(height)-\(maxFps)"
    }
}
