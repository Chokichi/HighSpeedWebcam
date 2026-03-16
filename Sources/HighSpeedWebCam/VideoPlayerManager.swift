import AVFoundation
import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum PlaybackLoopMode: String, CaseIterable {
    case none = "No loop"
    case full = "Loop full video"
    case clip = "Loop in–out"
}

final class VideoPlayerManager: ObservableObject {
    @Published var player: AVPlayer?
    @Published var currentTime: CMTime = .zero
    @Published var duration: CMTime = .zero
    @Published var isPlaying = false
    @Published var playbackFrameRate: Double = 30
    @Published var loopMode: PlaybackLoopMode = .full
    @Published var clipInPoint: CMTime?
    @Published var clipOutPoint: CMTime?
    @Published var exportProgress: Double?
    @Published var errorMessage: String?
    @Published var loadedURL: URL?
    /// Expected capture frame rate from file metadata (set when recording with this app).
    @Published var expectedFrameRateFromMetadata: Double?
    /// Dropped frame count from file metadata (set when recording with this app).
    @Published var droppedFramesFromMetadata: Int?
    /// Frames dropped at encoder (backpressure) from file metadata.
    @Published var droppedAtEncoderFromMetadata: Int?

    var onFileLoaded: ((URL) -> Void)?

    private var asset: AVAsset?
    private var frameTimestamps: [CMTime]?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var frameLockedTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    static let playbackFrameRatePresets: [Double] = [12, 24, 30, 60, 120]

    var frameDuration: CMTime? {
        guard let asset else { return nil }
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let nominalRate = track.nominalFrameRate
        guard nominalRate > 0 else { return nil }
        return CMTime(value: 1, timescale: CMTimeScale(nominalRate))
    }

    var sourceFrameRate: Double? {
        guard let fd = frameDuration else { return nil }
        return Double(fd.timescale) / Double(fd.value)
    }

    var playbackSpeedMultiplier: Float {
        guard let src = sourceFrameRate, src > 0 else { return 1 }
        guard playbackFrameRate != 0 else { return 0 }
        return Float(playbackFrameRate / src)
    }

    /// Use frame-accurate stepping for playback when slower than realtime (avoids duplicate frames).
    private var useFrameLockedPlayback: Bool {
        guard frameTimestamps != nil else { return false }
        return abs(playbackSpeedMultiplier) < 1.0
    }

    func loadFile(directoryURL: URL? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, .movie]
        panel.allowsMultipleSelection = false
        panel.directoryURL = directoryURL
        guard panel.runModal() == .OK, let url = panel.url else { return }

        load(url: url)
    }

    func load(url: URL) {
        cleanup()
        let asset = AVAsset(url: url)
        self.asset = asset
        loadedURL = url
        onFileLoaded?(url)

        Task { @MainActor in
            do {
                let duration = try await asset.load(.duration)
                self.duration = duration
                self.currentTime = .zero
                self.clipInPoint = nil
                self.clipOutPoint = nil
                self.expectedFrameRateFromMetadata = nil
                self.droppedFramesFromMetadata = nil
                self.droppedAtEncoderFromMetadata = nil
                if let metadata = try? await asset.load(.metadata) {
                    for item in metadata {
                        let key = (item.key as? String) ?? (item.key as? NSString).map { $0 as String }
                        guard let key, let num = item.value as? NSNumber else { continue }
                        if item.keySpace == .quickTimeMetadata {
                            if key == "com.highspeedwebcam.expectedfps" {
                                self.expectedFrameRateFromMetadata = num.doubleValue
                            } else if key == "com.highspeedwebcam.droppedframes" {
                                self.droppedFramesFromMetadata = num.intValue
                            } else if key == "com.highspeedwebcam.droppedatencoder" {
                                self.droppedAtEncoderFromMetadata = num.intValue
                            }
                        } else if item.keySpace == .quickTimeUserData {
                            if key == "expectedFps" {
                                self.expectedFrameRateFromMetadata = num.doubleValue
                            } else if key == "droppedFrames" {
                                self.droppedFramesFromMetadata = num.intValue
                            }
                        }
                    }
                }

                let playerItem = AVPlayerItem(asset: asset)
                let player = AVPlayer(playerItem: playerItem)
                self.player = player

                addTimeObserver(to: player)
                player.pause()
                isPlaying = false

                Task { @MainActor in
                    let timestamps = await extractFrameTimestamps(from: asset)
                    guard self.asset === asset else { return }
                    self.frameTimestamps = timestamps
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Extracts actual frame presentation timestamps for frame-accurate stepping.
    /// Runs off the main thread to avoid blocking the UI.
    private func extractFrameTimestamps(from asset: AVAsset) async -> [CMTime]? {
        await Task.detached(priority: .userInitiated) {
            guard let track = asset.tracks(withMediaType: .video).first,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            reader.startReading()

            var timestamps: [CMTime] = []
            while let buffer = output.copyNextSampleBuffer() {
                let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
                if pts.isNumeric, pts.isValid {
                    timestamps.append(pts)
                }
            }
            if timestamps.isEmpty { return nil }
            timestamps.sort { CMTimeCompare($0, $1) < 0 }
            return timestamps
        }.value
    }

    private func addTimeObserver(to player: AVPlayer) {
        removeTimeObserver()
        removeEndObserver()
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            self.currentTime = time
            if self.loopMode == .clip,
               let out = self.clipOutPoint,
               CMTimeCompare(time, out) >= 0,
               let `in` = self.clipInPoint {
                player.seek(to: `in`, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        addOrRemoveEndObserver(for: player)
    }

    func updateLoopObservers() {
        guard let p = player else { return }
        removeEndObserver()
        addOrRemoveEndObserver(for: p)
    }

    private func addOrRemoveEndObserver(for player: AVPlayer) {
        guard loopMode == .full, let item = player.currentItem else { return }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            self?.player?.rate = self?.playbackSpeedMultiplier ?? 1
        }
    }

    private func removeTimeObserver() {
        if let observer = timeObserver, let p = player {
            p.removeTimeObserver(observer)
        }
        timeObserver = nil
    }

    private func removeEndObserver() {
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
    }

    private func cleanup() {
        stopFrameLockedPlayback()
        removeTimeObserver()
        removeEndObserver()
        player?.pause()
        player = nil
        asset = nil
        frameTimestamps = nil
        loadedURL = nil
        expectedFrameRateFromMetadata = nil
        droppedFramesFromMetadata = nil
        droppedAtEncoderFromMetadata = nil
    }

    func play() {
        guard let p = player else { return }
        stopFrameLockedPlayback()

        if useFrameLockedPlayback {
            p.rate = 0
            startFrameLockedPlayback()
        } else {
            p.rate = playbackSpeedMultiplier
        }
        isPlaying = true
    }

    func pause() {
        stopFrameLockedPlayback()
        player?.pause()
        isPlaying = false
    }

    private func startFrameLockedPlayback() {
        guard let ts = frameTimestamps, !ts.isEmpty, player != nil else { return }
        let fps = abs(playbackFrameRate)
        guard fps > 0 else { return }
        let interval = 1.0 / fps

        frameLockedTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.frameLockedPlaybackTick()
        }
        frameLockedTimer?.tolerance = interval * 0.1
        RunLoop.main.add(frameLockedTimer!, forMode: .common)
    }

    private func stopFrameLockedPlayback() {
        frameLockedTimer?.invalidate()
        frameLockedTimer = nil
    }

    private func frameLockedPlaybackTick() {
        guard let ts = frameTimestamps, let p = player else { return }
        let reverse = playbackFrameRate < 0
        let (rangeStart, rangeEnd) = playRange

        if reverse {
            let prevTS = ts.last { CMTimeCompare($0, currentTime) < 0 && CMTimeCompare($0, rangeStart) >= 0 }
            if let prevTS {
                p.seek(to: prevTS, toleranceBefore: .zero, toleranceAfter: .zero)
            } else {
                if loopMode == .full || loopMode == .clip {
                    let loopTarget: CMTime = ts.last(where: { CMTimeCompare($0, rangeEnd) <= 0 }) ?? rangeEnd
                    p.seek(to: loopTarget, toleranceBefore: .zero, toleranceAfter: .zero)
                } else {
                    pause()
                }
            }
        } else {
            let nextTS = ts.first { CMTimeCompare($0, currentTime) > 0 && CMTimeCompare($0, rangeEnd) <= 0 }
            if let nextTS {
                p.seek(to: nextTS, toleranceBefore: .zero, toleranceAfter: .zero)
            } else {
                if loopMode == .full || loopMode == .clip {
                    let loopTarget: CMTime = ts.first(where: { CMTimeCompare($0, rangeStart) >= 0 }) ?? rangeStart
                    p.seek(to: loopTarget, toleranceBefore: .zero, toleranceAfter: .zero)
                } else {
                    pause()
                }
            }
        }
    }

    private var playRange: (CMTime, CMTime) {
        if loopMode == .clip, let `in` = clipInPoint, let out = clipOutPoint {
            return (`in`, out)
        }
        return (.zero, duration)
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func stepForward(by n: Int = 1) {
        guard let p = player, n > 0 else { return }
        pause()

        if let ts = frameTimestamps {
            var count = 0
            var targetTS: CMTime?
            for t in ts where CMTimeCompare(t, currentTime) > 0 {
                count += 1
                if count >= n { targetTS = t; break }
            }
            if let targetTS, CMTimeCompare(targetTS, duration) <= 0 {
                p.seek(to: targetTS, toleranceBefore: .zero, toleranceAfter: .zero)
            } else if count > 0, let last = ts.last, CMTimeCompare(last, duration) <= 0 {
                p.seek(to: last, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        } else if let fd = frameDuration {
            let delta = CMTimeMultiplyByFloat64(fd, multiplier: Float64(n))
            let next = CMTimeAdd(currentTime, delta)
            if CMTimeCompare(next, duration) <= 0 {
                p.seek(to: next, toleranceBefore: .zero, toleranceAfter: .zero)
            } else {
                p.seek(to: duration, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    func stepBackward(by n: Int = 1) {
        guard let p = player, n > 0 else { return }
        pause()

        if let ts = frameTimestamps {
            var count = 0
            var targetTS: CMTime?
            for t in ts.reversed() where CMTimeCompare(t, currentTime) < 0 {
                count += 1
                if count >= n { targetTS = t; break }
            }
            if let targetTS, CMTimeCompare(targetTS, .zero) >= 0 {
                p.seek(to: targetTS, toleranceBefore: .zero, toleranceAfter: .zero)
            } else if count > 0, let first = ts.first, CMTimeCompare(first, .zero) >= 0 {
                p.seek(to: first, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        } else if let fd = frameDuration {
            let delta = CMTimeMultiplyByFloat64(fd, multiplier: Float64(n))
            let prev = CMTimeSubtract(currentTime, delta)
            if CMTimeCompare(prev, .zero) >= 0 {
                p.seek(to: prev, toleranceBefore: .zero, toleranceAfter: .zero)
            } else {
                p.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    func seek(to time: CMTime) {
        guard let p = player else { return }
        pause()
        let clamped = CMTimeClampToRange(time, range: CMTimeRange(start: .zero, end: duration))
        p.seek(to: clamped, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setClipInPoint() {
        clipInPoint = currentTime
        if let out = clipOutPoint, CMTimeCompare(currentTime, out) > 0 {
            clipOutPoint = nil
        }
    }

    func setClipOutPoint() {
        clipOutPoint = currentTime
        if let `in` = clipInPoint, CMTimeCompare(currentTime, `in`) < 0 {
            clipInPoint = nil
        }
    }

    func clearClipRange() {
        clipInPoint = nil
        clipOutPoint = nil
    }

    var clipRange: (in: CMTime, out: CMTime)? {
        guard let `in` = clipInPoint, let out = clipOutPoint, CMTimeCompare(`in`, out) < 0 else { return nil }
        return (`in`, out)
    }

    func cycleLoopMode() {
        let modes = PlaybackLoopMode.allCases
        let idx = modes.firstIndex(of: loopMode).map { ($0 + 1) % modes.count } ?? 0
        loopMode = modes[idx]
        updateLoopObservers()
    }

    /// Total frames in the video (at source frame rate).
    var totalFrames: Int? {
        guard let src = sourceFrameRate, src > 0 else { return nil }
        return Int(round(CMTimeGetSeconds(duration) * src))
    }

    /// Frames in the clip range (at source frame rate), or total frames if no clip.
    var clipFrameCount: Int? {
        guard let src = sourceFrameRate, src > 0 else { return nil }
        if let (inPoint, outPoint) = clipRange {
            let sec = CMTimeGetSeconds(CMTimeSubtract(outPoint, inPoint))
            return max(0, Int(round(sec * src)))
        }
        return totalFrames
    }

    func exportClip(outputFrameRate: Double) {
        guard let asset, let (`in`, out) = clipRange else {
            errorMessage = "Set in and out points first"
            return
        }
        guard outputFrameRate != 0 else {
            errorMessage = "Export frame rate cannot be zero"
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.nameFieldStringValue = "Clip \(Date().formatted(date: .abbreviated, time: .shortened)).mov"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        Task {
            await exportClip(from: asset, inPoint: `in`, outPoint: out, outputURL: outputURL, outputFrameRate: outputFrameRate)
        }
    }

    private func exportClip(from asset: AVAsset, inPoint: CMTime, outPoint: CMTime, outputURL: URL, outputFrameRate: Double) async {
        await MainActor.run { exportProgress = 0 }

        let clipDuration = CMTimeSubtract(outPoint, inPoint)
        guard let track = asset.tracks(withMediaType: .video).first else {
            await MainActor.run { errorMessage = "No video track"; exportProgress = nil }
            return
        }

        let reader = try? AVAssetReader(asset: asset)
        guard let reader else {
            await MainActor.run { errorMessage = "Failed to create reader"; exportProgress = nil }
            return
        }
        reader.timeRange = CMTimeRange(start: inPoint, duration: clipDuration)

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(readerOutput)
        reader.startReading()

        var frames: [CVPixelBuffer] = []
        while let sampleBuffer = readerOutput.copyNextSampleBuffer(),
              let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            frames.append(pb)
        }

        let reverse = outputFrameRate < 0
        let effectiveFps = abs(outputFrameRate)
        let timescale: CMTimeScale = 600
        let frameDurationUnits = Int32(600.0 / effectiveFps)
        let size = track.naturalSize
        let transform = track.preferredTransform

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription; exportProgress = nil }
            return
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 20_000_000,
                AVVideoExpectedSourceFrameRateKey: effectiveFps,
                AVVideoMaxKeyFrameIntervalKey: 1
            ]
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false
        writerInput.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
        )
        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = frames.count
        let orderedFrames: [CVPixelBuffer] = reverse ? Array(frames.reversed()) : frames
        var frameIndex = 0

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writerInput.requestMediaDataWhenReady(on: DispatchQueue(label: "export")) { [weak self] in
                guard let self else { return }
                while writerInput.isReadyForMoreMediaData, frameIndex < orderedFrames.count {
                    let pixelBuffer = orderedFrames[frameIndex]
                    let pt = CMTime(value: Int64(frameIndex) * Int64(frameDurationUnits), timescale: timescale)
                    adaptor.append(pixelBuffer, withPresentationTime: pt)
                    frameIndex += 1
                    let idx = frameIndex
                    Task { @MainActor in
                        self.exportProgress = Double(idx) / Double(totalFrames)
                    }
                }
                if frameIndex >= orderedFrames.count {
                    writerInput.markAsFinished()
                    writer.finishWriting {
                        Task { @MainActor in
                            self.exportProgress = nil
                            if writer.status == .completed {
                                NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                            } else {
                                self.errorMessage = writer.error?.localizedDescription ?? "Export failed"
                            }
                        }
                        continuation.resume()
                    }
                }
            }
        }
    }

    deinit {
        cleanup()
    }
}
