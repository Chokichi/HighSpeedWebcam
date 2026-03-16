import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Result of running auto-capture detection on a pre-recorded clip.
struct AutoCaptureTestResult {
    let triggerFrames: [Int]
    let triggerTimes: [CMTime]
    let frameTimestamps: [CMTime]
    let totalFrames: Int
    let fps: Double
    let diffHistory: [Double]
}

/// Processes a pre-recorded video through the auto-capture logic to find when triggers would fire.
enum AutoCaptureTester {
    static func process(
        url: URL,
        settings: AutoCaptureSettings,
        progress: @escaping (Int, Int) -> Void
    ) async throws -> AutoCaptureTestResult {
        let asset = AVAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw NSError(domain: "AutoCaptureTester", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(output)
        reader.startReading()

        let frameDuration = track.minFrameDuration
        let fps: Double
        if frameDuration.isValid, frameDuration.seconds > 0 {
            fps = 1.0 / frameDuration.seconds
        } else {
            fps = track.nominalFrameRate > 0 ? Double(track.nominalFrameRate) : 420
        }

        let bufSize = min(max(settings.bufferSize, 10), 300)
        let smoothWindow = min(max(settings.smoothingWindow, 1), 21)
        let threshold = max(0.1, settings.changeThreshold)
        let roi = settings.roi
        let cooldownSeconds = max(0.5, min(10.0, settings.cooldownSeconds))
        let cooldownFrames = max(30, Int(round(cooldownSeconds * fps)))

        var frames: [(CVPixelBuffer, CMTime)] = []
        while let sampleBuffer = output.copyNextSampleBuffer(),
              let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if pts.isValid, pts.isNumeric {
                frames.append((pb, pts))
            }
        }

        let totalFrames = frames.count
        let allTimestamps = frames.map(\.1)
        var triggerFrames: [Int] = []
        var triggerTimes: [CMTime] = []
        var diffHistory: [Double] = []
        var previousY: [UInt8]?
        var smoothedHistory: [Double] = []
        var cooldownRemaining = 0

        for (idx, (pb, _)) in frames.enumerated() {
            if idx % 100 == 0 {
                progress(idx, totalFrames)
            }

            if cooldownRemaining > 0 {
                cooldownRemaining -= 1
            }

            guard let currY = extractYPlaneROI(pb, roi: roi) else {
                previousY = nil
                continue
            }

            let diff: Double
            if let prevY = previousY {
                diff = meanAbsoluteDifference(prevY, currY)
            } else {
                diff = 0
            }
            previousY = currY

            smoothedHistory.append(diff)
            if smoothedHistory.count > smoothWindow {
                smoothedHistory.removeFirst()
            }
            let smoothed = smoothedHistory.isEmpty ? 0 : smoothedHistory.reduce(0, +) / Double(smoothedHistory.count)
            diffHistory.append(smoothed)

            if idx >= bufSize, smoothed >= threshold, cooldownRemaining == 0 {
                let pts = frames[idx].1
                triggerFrames.append(idx)
                triggerTimes.append(pts)
                cooldownRemaining = cooldownFrames
            }
        }

        return AutoCaptureTestResult(
            triggerFrames: triggerFrames,
            triggerTimes: triggerTimes,
            frameTimestamps: allTimestamps,
            totalFrames: totalFrames,
            fps: fps,
            diffHistory: diffHistory
        )
    }

    private static func extractYPlaneROI(_ pixelBuffer: CVPixelBuffer, roi: CGRect) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)

        let x0 = Int(roi.minX * CGFloat(w))
        let y0 = Int(roi.minY * CGFloat(h))
        let rw = Int(roi.width * CGFloat(w))
        let rh = Int(roi.height * CGFloat(h))

        let x0c = max(0, min(x0, w - 1))
        let y0c = max(0, min(y0, h - 1))
        let rwc = max(1, min(rw, w - x0c))
        let rhc = max(1, min(rh, h - y0c))

        var result: [UInt8] = []
        result.reserveCapacity(rwc * rhc)
        let step = 4
        for y in stride(from: y0c, to: y0c + rhc, by: step) {
            let row = base.advanced(by: y * bytesPerRow)
            for x in stride(from: x0c, to: x0c + rwc, by: step) {
                result.append(row.assumingMemoryBound(to: UInt8.self)[x])
            }
        }
        return result
    }

    private static func meanAbsoluteDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let n = min(a.count, b.count)
        guard n > 0 else { return 0 }
        var sum: Int = 0
        for i in 0..<n {
            sum += Int(a[i]) >= Int(b[i]) ? Int(a[i]) - Int(b[i]) : Int(b[i]) - Int(a[i])
        }
        return Double(sum) / Double(n)
    }
}
