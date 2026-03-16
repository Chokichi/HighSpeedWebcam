import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore

/// Sample buffer delegate that maintains a rolling buffer and triggers save when ROI change exceeds threshold.
final class AutoCaptureDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let settings: () -> AutoCaptureSettings
    private let format: CameraFormat
    private let expectedFps: Double
    private let onTrigger: ([CVPixelBuffer], [CMTime], Double) -> Void
    private let onStats: (Double) -> Void
    /// When set, test mode: report data points and peaks but do not save clips.
    private let onDataPoint: ((CFTimeInterval, Double) -> Void)?
    private let onPeak: ((CFTimeInterval, Double) -> Void)?

    private var buffer: [(pixelBuffer: CVPixelBuffer, time: CMTime)] = []
    private var writeIndex: Int = 0
    private var bufferFull: Bool = false
    private var previousYBuffer: [UInt8]?
    private var diffHistory: [Double] = []
    private var baseTime: CMTime?
    private var frameCount: Int = 0
    private var cooldownRemaining: Int = 0
    private var postTriggerFramesRemaining: Int = 0

    init(
        settings: @escaping () -> AutoCaptureSettings,
        format: CameraFormat,
        expectedFps: Double,
        onTrigger: @escaping ([CVPixelBuffer], [CMTime], Double) -> Void,
        onStats: @escaping (Double) -> Void,
        onDataPoint: ((CFTimeInterval, Double) -> Void)? = nil,
        onPeak: ((CFTimeInterval, Double) -> Void)? = nil
    ) {
        self.settings = settings
        self.format = format
        self.expectedFps = expectedFps
        self.onTrigger = onTrigger
        self.onStats = onStats
        self.onDataPoint = onDataPoint
        self.onPeak = onPeak
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let s = settings()
        let bufSize = min(max(s.bufferSize, 10), 300)
        let smoothWindow = min(max(s.smoothingWindow, 1), 21)
        let threshold = max(0.1, s.changeThreshold)
        let roi = s.roi

        if cooldownRemaining > 0 {
            cooldownRemaining -= 1
        }

        // Synthesize timestamp
        let presentationTime: CMTime
        if let base = baseTime {
            let timescale = CMTimeScale(expectedFps.rounded())
            let frameTime = CMTime(value: Int64(frameCount), timescale: max(1, timescale))
            presentationTime = CMTimeAdd(base, frameTime)
        } else {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            baseTime = pts.isValid && pts.isNumeric ? pts : CMTime(value: 0, timescale: 600)
            presentationTime = baseTime!
        }
        frameCount += 1

        // Copy pixel buffer for rolling buffer
        guard let copy = copyPixelBuffer(pixelBuffer) else { return }

        // Store in ring buffer
        if buffer.count < bufSize {
            buffer.append((copy, presentationTime))
            writeIndex = buffer.count
        } else {
            if writeIndex >= buffer.count { writeIndex = 0 }
            buffer[writeIndex] = (copy, presentationTime)
            writeIndex += 1
            bufferFull = true
        }

        if postTriggerFramesRemaining > 0 {
            postTriggerFramesRemaining -= 1
            if postTriggerFramesRemaining == 0 {
                let ordered = orderedBufferForSave()
                if !ordered.0.isEmpty {
                    onTrigger(ordered.0, ordered.1, expectedFps)
                }
            }
        }

        guard bufferFull else {
            previousYBuffer = extractYPlaneROI(pixelBuffer, roi: roi)
            return
        }

        // Compute frame difference in ROI
        guard let prevY = previousYBuffer else {
            previousYBuffer = extractYPlaneROI(pixelBuffer, roi: roi)
            return
        }
        guard let currY = extractYPlaneROI(pixelBuffer, roi: roi) else {
            previousYBuffer = nil
            return
        }
        previousYBuffer = currY

        let diff = meanAbsoluteDifference(prevY, currY)
        diffHistory.append(diff)
        if diffHistory.count > smoothWindow {
            diffHistory.removeFirst()
        }
        let smoothed = diffHistory.isEmpty ? 0 : diffHistory.reduce(0, +) / Double(diffHistory.count)
        onStats(smoothed)

        let now = CACurrentMediaTime()
        onDataPoint?(now, smoothed)

        if smoothed >= threshold, cooldownRemaining == 0, postTriggerFramesRemaining == 0 {
            onPeak?(now, smoothed)
            if onDataPoint == nil {
                // Normal mode: save clip
                let cooldownFrames = Int(round(max(0.5, min(10.0, s.cooldownSeconds)) * expectedFps))
                cooldownRemaining = max(30, cooldownFrames)
                postTriggerFramesRemaining = bufSize / 2
                diffHistory.removeAll()
                previousYBuffer = nil
            } else {
                // Test mode: cooldown only (no save)
                let cooldownFrames = Int(round(max(0.5, min(10.0, s.cooldownSeconds)) * expectedFps))
                cooldownRemaining = max(30, cooldownFrames)
            }
        }
    }

    private func orderedBufferForSave() -> ([CVPixelBuffer], [CMTime]) {
        guard bufferFull, !buffer.isEmpty else { return ([], []) }
        var frames: [(CVPixelBuffer, CMTime)] = []
        let n = buffer.count
        var idx = writeIndex
        for _ in 0..<n {
            if idx >= n { idx = 0 }
            let item = buffer[idx]
            let pb = copyPixelBuffer(item.pixelBuffer)
            if let pb {
                frames.append((pb, item.time))
            }
            idx += 1
        }
        frames.sort { CMTimeCompare($0.1, $1.1) < 0 }
        return (frames.map(\.0), frames.map(\.1))
    }

    private func copyPixelBuffer(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(source)
        let h = CVPixelBufferGetHeight(source)
        var copy: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &copy) == kCVReturnSuccess,
              let dst = copy else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
            CVPixelBufferUnlockBaseAddress(dst, [])
        }
        for plane in 0..<2 {
            let srcAddr = CVPixelBufferGetBaseAddressOfPlane(source, plane)
            let dstAddr = CVPixelBufferGetBaseAddressOfPlane(dst, plane)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
            let height = CVPixelBufferGetHeightOfPlane(source, plane)
            if let srcAddr, let dstAddr {
                memcpy(dstAddr, srcAddr, bytesPerRow * height)
            }
        }
        return dst
    }

    private func extractYPlaneROI(_ pixelBuffer: CVPixelBuffer, roi: CGRect) -> [UInt8]? {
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

    private func meanAbsoluteDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let n = min(a.count, b.count)
        guard n > 0 else { return 0 }
        var sum: Int = 0
        for i in 0..<n {
            sum += Int(a[i]) >= Int(b[i]) ? Int(a[i]) - Int(b[i]) : Int(b[i]) - Int(a[i])
        }
        return Double(sum) / Double(n)
    }
}
