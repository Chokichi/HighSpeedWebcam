import AVFoundation
import AppKit
import CoreMedia
import Foundation
import Combine
import QuartzCore

enum RecordingFormat: String, CaseIterable {
    case h264 = "H.264"
    case proRes = "ProRes"
    case proResThenH264 = "ProRes → H.264"
}

final class CameraManager: ObservableObject {
    private static let saveDirectoryKey = "HighSpeedWebCam.recordingSaveDirectory"
    private static let recordingFormatKey = "HighSpeedWebCam.recordingFormat"

    @Published var devices: [AVCaptureDevice] = []
    @Published var selectedDevice: AVCaptureDevice?
    @Published var formats: [CameraFormat] = []
    @Published var selectedFormat: CameraFormat?
    @Published var isRecording = false
    @Published var errorMessage: String?
    @Published var recordingDuration: TimeInterval = 0
    @Published var recordingDelaySeconds: Double = 0
    /// Seconds remaining until recording starts (nil when not counting down).
    @Published var recordingCountdownRemaining: Double?
    /// Frames written so far (updated during recording).
    @Published var recordingFramesWritten: Int = 0
    /// Estimated frames dropped so far (expected from elapsed time × target fps − written).
    @Published var recordingDroppedEstimate: Int = 0
    /// Frames received but not written because encoder was busy (encoder bottleneck).
    @Published var recordingDroppedAtEncoder: Int = 0
    @Published var exposureMode: AVCaptureDevice.ExposureMode = .continuousAutoExposure
    @Published var saveDirectory: URL
    @Published var recordingFormat: RecordingFormat {
        didSet { UserDefaults.standard.set(recordingFormat.rawValue, forKey: Self.recordingFormatKey) }
    }

    // Auto-capture (golf shot) mode
    @Published var autoCaptureEnabled = false
    @Published var autoCaptureArmed = false
    @Published var autoCaptureTestModeActive = false
    @Published var autoCaptureSettings = AutoCaptureSettings()
    @Published var autoCaptureSmoothedDiff: Double = 0
    @Published var autoCaptureLastSavedURL: URL?
    /// When set, ContentView switches to Player tab and loads this URL (no Finder popup).
    @Published var urlToPreviewInPlayer: URL?

    var supportedExposureModes: [AVCaptureDevice.ExposureMode] {
        guard let device = selectedDevice else { return [] }
        return [.locked, .autoExpose, .continuousAutoExposure, .custom].filter { mode in
            device.isExposureModeSupported(mode)
        }
    }

    init() {
        if let saved = UserDefaults.standard.url(forKey: Self.saveDirectoryKey),
           (try? saved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            saveDirectory = saved
        } else {
            saveDirectory = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        }
        if let raw = UserDefaults.standard.string(forKey: Self.recordingFormatKey),
           let fmt = RecordingFormat(rawValue: raw) {
            recordingFormat = fmt
        } else {
            recordingFormat = .h264
        }
        loadDevices()
    }

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera.session", qos: .userInitiated)
    private let recordingQueue = DispatchQueue(label: "camera.recording", qos: .userInitiated)
    private var videoOutput: AVCaptureVideoDataOutput?
    private var assetWriter: AVAssetWriter?
    private var assetWriterInput: AVAssetWriterInput?
    private var recordingDelegate: RecordingSampleBufferDelegate?
    private var recordingStartTime: CFTimeInterval?
    private var recordingTimer: Timer?
    private var countdownTimer: Timer?
    private var countdownStartTime: CFTimeInterval?
    private var outputURL: URL?
    private var recordingTempURL: URL?
    private var delayedStartWorkItem: DispatchWorkItem?
    private var autoCaptureDelegate: AutoCaptureDelegate?

    var captureSession: AVCaptureSession { session }

    // MARK: - Auto-capture

    func armAutoCapture() {
        guard autoCaptureEnabled, !isRecording, selectedFormat != nil else { return }
        autoCaptureArmed = true
        sessionQueue.async { [weak self] in
            self?.setupAutoCaptureDelegate()
        }
    }

    func disarmAutoCapture() {
        autoCaptureArmed = false
        autoCaptureTestModeActive = false
        sessionQueue.async { [weak self] in
            self?.videoOutput?.setSampleBufferDelegate(nil, queue: nil)
            self?.autoCaptureDelegate = nil
        }
    }

    /// Starts auto-capture in test mode: plots difference over time, no clips saved.
    func startAutoCaptureTestMode(onDataPoint: @escaping (CFTimeInterval, Double) -> Void, onPeak: @escaping (CFTimeInterval, Double) -> Void) {
        guard autoCaptureEnabled, !isRecording, !autoCaptureArmed, selectedFormat != nil else { return }
        autoCaptureArmed = true
        autoCaptureTestModeActive = true
        sessionQueue.async { [weak self] in
            self?.setupAutoCaptureTestDelegate(onDataPoint: onDataPoint, onPeak: onPeak)
        }
    }

    func stopAutoCaptureTestMode() {
        disarmAutoCapture()
    }

    private func setupAutoCaptureDelegate() {
        guard autoCaptureArmed, !autoCaptureTestModeActive, let format = selectedFormat, let output = videoOutput else { return }
        let delegate = AutoCaptureDelegate(
            settings: { [weak self] in self?.autoCaptureSettings ?? AutoCaptureSettings() },
            format: format,
            expectedFps: format.maxFps,
            onTrigger: { [weak self] buffers, times, fps in
                self?.saveAutoCaptureClip(buffers: buffers, times: times, fps: fps)
            },
            onStats: { [weak self] diff in
                DispatchQueue.main.async { self?.autoCaptureSmoothedDiff = diff }
            }
        )
        autoCaptureDelegate = delegate
        output.setSampleBufferDelegate(delegate, queue: recordingQueue)
    }

    private func setupAutoCaptureTestDelegate(onDataPoint: @escaping (CFTimeInterval, Double) -> Void, onPeak: @escaping (CFTimeInterval, Double) -> Void) {
        guard autoCaptureArmed, autoCaptureTestModeActive, let format = selectedFormat, let output = videoOutput else { return }
        let delegate = AutoCaptureDelegate(
            settings: { [weak self] in self?.autoCaptureSettings ?? AutoCaptureSettings() },
            format: format,
            expectedFps: format.maxFps,
            onTrigger: { _, _, _ in },
            onStats: { [weak self] diff in
                DispatchQueue.main.async { self?.autoCaptureSmoothedDiff = diff }
            },
            onDataPoint: { ts, smoothed in
                DispatchQueue.main.async { onDataPoint(ts, smoothed) }
            },
            onPeak: { ts, val in
                DispatchQueue.main.async { onPeak(ts, val) }
            }
        )
        autoCaptureDelegate = delegate
        output.setSampleBufferDelegate(delegate, queue: recordingQueue)
    }

    private func saveAutoCaptureClip(buffers: [CVPixelBuffer], times: [CMTime], fps: Double) {
        guard !buffers.isEmpty, !times.isEmpty else { return }
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyMMdd-HHmmss"
        let dateStr = dateFormatter.string(from: Date())
        let fileName = "Golf_\(Int(fps))fps_\(dateStr).mov"
        let url = saveDirectory.appendingPathComponent(fileName)

        let fmt = recordingFormat
        let writeURL: URL
        if fmt == .proResThenH264 {
            writeURL = saveDirectory.appendingPathComponent("_capture_" + fileName)
        } else {
            writeURL = url
        }

        let format = selectedFormat!
        let width = format.width
        let height = format.height

        let videoSettings: [String: Any]
        if fmt == .h264 {
            let bitrate = min(12_000_000, max(4_000_000, Int(width) * Int(height) * 120))
            videoSettings = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: 1,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel,
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]
        } else {
            videoSettings = [
                AVVideoCodecKey: AVVideoCodecType.proRes422Proxy,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
        }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )

        guard let writer = try? AVAssetWriter(outputURL: writeURL, fileType: .mov) else {
            Task { @MainActor in errorMessage = "Failed to create writer for auto-capture" }
            return
        }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let buffersToWrite = buffers
        let timesToWrite = times

        let t0 = timesToWrite.first ?? .zero
        var frameIndex = 0
        input.requestMediaDataWhenReady(on: recordingQueue) {
            while input.isReadyForMoreMediaData, frameIndex < buffersToWrite.count {
                let pt = CMTimeSubtract(timesToWrite[frameIndex], t0)
                adaptor.append(buffersToWrite[frameIndex], withPresentationTime: pt)
                frameIndex += 1
            }
            if frameIndex >= buffersToWrite.count {
                input.markAsFinished()
                writer.finishWriting {
                    if fmt == .proResThenH264 {
                        Self.transcodeProResToH264(from: writeURL, to: url, framesWritten: buffersToWrite.count, dropped: 0, droppedAtEncoder: 0, expectedFps: fps) {
                            try? FileManager.default.removeItem(at: writeURL)
                            Task { @MainActor in
                                self.autoCaptureLastSavedURL = url
                                self.urlToPreviewInPlayer = url
                            }
                        }
                    } else {
                        Self.addDroppedFramesMetadata(to: url, framesWritten: buffersToWrite.count, dropped: 0, droppedAtEncoder: 0, expectedFps: fps) {
                            Task { @MainActor in
                                self.autoCaptureLastSavedURL = url
                                self.urlToPreviewInPlayer = url
                            }
                        }
                    }
                }
            }
        }
    }

    func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = saveDirectory
        panel.message = "Choose where to save recordings"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveDirectory = url
        UserDefaults.standard.set(url, forKey: Self.saveDirectoryKey)
    }

    func loadDevices() {
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.externalUnknown, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        devices = discoverySession.devices
        if selectedDevice == nil, let globalShutter = devices.first(where: { $0.localizedName.contains("Global Shutter") }) {
            selectDevice(globalShutter)
        } else if selectedDevice == nil, let first = devices.first {
            selectDevice(first)
        }
    }

    func refreshDevices() {
        guard !isRecording else { return }
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.externalUnknown, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        devices = discoverySession.devices
        if let current = selectedDevice, !devices.contains(where: { $0.uniqueID == current.uniqueID }) {
            selectedDevice = nil
            selectedFormat = nil
            formats = []
            stopSession()
        } else if selectedDevice == nil, let globalShutter = devices.first(where: { $0.localizedName.contains("Global Shutter") }) {
            selectDevice(globalShutter)
            startSession()
        } else if selectedDevice == nil, let first = devices.first {
            selectDevice(first)
            startSession()
        }
    }

    func selectDevice(_ device: AVCaptureDevice) {
        selectedDevice = device
        loadFormats()
        selectedFormat = formats.first
        // Reset exposure mode to first supported when device changes
        if let first = supportedExposureModes.first, !supportedExposureModes.contains(exposureMode) {
            exposureMode = first
        }
    }

    func loadFormats() {
        guard let device = selectedDevice else {
            formats = []
            return
        }
        formats = device.formats.enumerated().map { CameraFormat(format: $0.element, index: $0.offset) }
        if selectedFormat == nil || !formats.contains(where: { $0.id == selectedFormat?.id }) {
            selectedFormat = formats.first
        }
    }

    func selectFormat(_ format: CameraFormat) {
        selectedFormat = format
    }

    func applyExposureMode() {
        guard !isRecording, let device = selectedDevice,
              device.isExposureModeSupported(exposureMode) else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.exposureMode = self.exposureMode
            } catch {
                Task { @MainActor in
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func configureAndStartSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = self.selectedDevice,
                  let format = self.selectedFormat else { return }

            do {
                self.session.stopRunning()
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }

                self.session.beginConfiguration()

                // Remove existing inputs
                for input in self.session.inputs {
                    self.session.removeInput(input)
                }

                let input = try AVCaptureDeviceInput(device: device)
                guard self.session.canAddInput(input) else { return }
                self.session.addInput(input)

                // Set format and frame rate - must be done while device is locked
                device.activeFormat = format.avFormat
                let frameDuration = format.frameRateRange.minFrameDuration
                device.activeVideoMinFrameDuration = frameDuration
                device.activeVideoMaxFrameDuration = frameDuration

                // Set exposure mode if supported
                if device.isExposureModeSupported(self.exposureMode) {
                    device.exposureMode = self.exposureMode
                }

                // Remove existing outputs
                for output in self.session.outputs {
                    self.session.removeOutput(output)
                }

                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(nil, queue: nil)

                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.videoOutput = output
                }

                self.session.commitConfiguration()
                // Critical: startRunning() must be called while device lock is held,
                // or the session preset will override our activeFormat on macOS
                self.session.startRunning()
            } catch {
                Task { @MainActor in
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func startSession() {
        configureAndStartSession()
    }

    func stopSession() {
        if autoCaptureArmed { disarmAutoCapture() }
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    /// Stops the session and invokes completion once the device is released.
    /// Use before UVC access so libusb can claim the camera.
    func stopSessionForUVC(completion: @escaping () -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            for input in self.session.inputs {
                self.session.removeInput(input)
            }
            self.session.commitConfiguration()
            self.session.stopRunning()
            /* Give the kernel time to release the USB device */
            self.sessionQueue.asyncAfter(deadline: .now() + 0.8) {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    func startRecording() {
        guard !isRecording, let format = selectedFormat else { return }
        if autoCaptureArmed { disarmAutoCapture() }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyMMdd-HHmm"
        let dateStr = dateFormatter.string(from: Date())
        let res = "\(format.height)p"
        let fps = Int(format.maxFps.rounded())
        let fileName = "HighSpeed_\(res)_\(fps)fps_\(dateStr).mov"
        outputURL = saveDirectory.appendingPathComponent(fileName)

        guard outputURL != nil else { return }

        isRecording = true
        recordingDuration = 0
        recordingFramesWritten = 0
        recordingDroppedEstimate = 0
        recordingDroppedAtEncoder = 0
        let delay = max(0, recordingDelaySeconds)

        if delay > 0 {
            recordingCountdownRemaining = delay
            countdownStartTime = CACurrentMediaTime()
            startCountdownTimer()
            let work = DispatchWorkItem { [weak self] in
                self?.performStartRecording()
            }
            delayedStartWorkItem = work
            sessionQueue.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            sessionQueue.async { [weak self] in
                self?.performStartRecording()
            }
        }
    }

    private func stopCountdownTimer() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        if Thread.isMainThread {
            recordingCountdownRemaining = nil
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.recordingCountdownRemaining = nil
            }
        }
    }

    /// Cancels the countdown if one is active (e.g. when space is pressed before recording starts).
    func cancelCountdown() {
        guard delayedStartWorkItem != nil else { return }
        delayedStartWorkItem?.cancel()
        delayedStartWorkItem = nil
        stopCountdownTimer()
        isRecording = false
    }

    private func startCountdownTimer() {
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.countdownStartTime else { return }
                let elapsed = CACurrentMediaTime() - start
                let remaining = self.recordingDelaySeconds - elapsed
                if remaining <= 0 {
                    self.stopCountdownTimer()
                } else {
                    self.recordingCountdownRemaining = remaining
                }
            }
        }
        RunLoop.main.add(countdownTimer!, forMode: .common)
    }

    private func performStartRecording() {
        delayedStartWorkItem = nil
        stopCountdownTimer()
        guard let format = selectedFormat, let outURL = outputURL else {
            Task { @MainActor in isRecording = false }
            return
        }

        let expectedFps = format.maxFps
        let fmt = recordingFormat

        let writeURL: URL
        if fmt == .proResThenH264 {
            writeURL = outURL.deletingLastPathComponent().appendingPathComponent("_capture_" + outURL.lastPathComponent)
            recordingTempURL = writeURL
        } else {
            writeURL = outURL
            recordingTempURL = nil
        }

        do {
                let writer = try AVAssetWriter(outputURL: writeURL, fileType: .mov)
                let metaItem = AVMutableMetadataItem()
                metaItem.keySpace = .quickTimeUserData
                metaItem.key = "expectedFps" as NSString
                metaItem.value = NSNumber(value: expectedFps)
                writer.metadata = [metaItem]

                let videoSettings: [String: Any]
                if fmt == .h264 {
                    let bitrate = min(12_000_000, max(4_000_000, Int(format.width) * Int(format.height) * 120))
                    videoSettings = [
                        AVVideoCodecKey: AVVideoCodecType.h264,
                        AVVideoWidthKey: format.width,
                        AVVideoHeightKey: format.height,
                        AVVideoCompressionPropertiesKey: [
                            AVVideoAverageBitRateKey: bitrate,
                            AVVideoExpectedSourceFrameRateKey: format.maxFps,
                            AVVideoMaxKeyFrameIntervalKey: 1,
                            AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel,
                            AVVideoAllowFrameReorderingKey: false
                        ]
                    ]
                } else {
                    videoSettings = [
                        AVVideoCodecKey: AVVideoCodecType.proRes422Proxy,
                        AVVideoWidthKey: format.width,
                        AVVideoHeightKey: format.height
                    ]
                }

                let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
                input.expectsMediaDataInRealTime = true

                let sourcePixelBufferAttributes: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ]
                let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: sourcePixelBufferAttributes
                )

                if writer.canAdd(input) {
                    writer.add(input)
                }

                writer.startWriting()
                writer.startSession(atSourceTime: .zero)

                self.assetWriter = writer
                self.assetWriterInput = input
                self.recordingStartTime = CACurrentMediaTime()

                Task { @MainActor in
                    self.isRecording = true
                    self.recordingDuration = 0
                    self.startRecordingTimer()
                }

                let startTime = self.recordingStartTime ?? CACurrentMediaTime()
                let useSynth = true
                let delegate = RecordingSampleBufferDelegate(
                    adaptor: adaptor,
                    input: input,
                    expectedFps: expectedFps,
                    startTime: startTime,
                    useSynthesizedTimestamps: useSynth
                ) { [weak self] written, dropped, droppedAtEncoder in
                    DispatchQueue.main.async {
                        self?.recordingFramesWritten = written
                        self?.recordingDroppedEstimate = dropped
                        self?.recordingDroppedAtEncoder = droppedAtEncoder
                    }
                }
                self.recordingDelegate = delegate
                self.videoOutput?.setSampleBufferDelegate(delegate, queue: self.recordingQueue)
        } catch {
            Task { @MainActor in
                self.isRecording = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        if delayedStartWorkItem != nil {
            cancelCountdown()
            return
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.videoOutput?.setSampleBufferDelegate(nil, queue: nil)
            var recordingStats: (framesWritten: Int, dropped: Int, droppedAtEncoder: Int, expectedFps: Double)?
            if let delegate = self.recordingDelegate, let start = self.recordingStartTime {
                let elapsed = CACurrentMediaTime() - start
                let expected = Int(elapsed * delegate.expectedFps)
                let dropped = max(0, expected - delegate.framesWritten)
                recordingStats = (delegate.framesWritten, dropped, delegate.framesSkippedEncoderNotReady, delegate.expectedFps)
                DispatchQueue.main.async {
                    self.recordingFramesWritten = delegate.framesWritten
                    self.recordingDroppedEstimate = dropped
                    self.recordingDroppedAtEncoder = delegate.framesSkippedEncoderNotReady
                }
            }
            self.recordingDelegate = nil

            self.assetWriterInput?.markAsFinished()
            self.assetWriter?.finishWriting { [weak self] in
                guard let self else { return }
                let url = self.outputURL
                let stats = recordingStats
                self.assetWriter = nil
                self.assetWriterInput = nil

                Task { @MainActor in
                    self.isRecording = false
                    self.stopRecordingTimer()
                    self.recordingFramesWritten = 0
                    self.recordingDroppedEstimate = 0
                    self.recordingDroppedAtEncoder = 0
                }

                let tempURL = self.recordingTempURL
                self.recordingTempURL = nil

                if let tempURL, let finalURL = url {
                    let s = stats ?? (framesWritten: 0, dropped: 0, droppedAtEncoder: 0, expectedFps: 0.0)
                    Self.transcodeProResToH264(from: tempURL, to: finalURL, framesWritten: s.framesWritten, dropped: s.dropped, droppedAtEncoder: s.droppedAtEncoder, expectedFps: s.expectedFps) {
                        try? FileManager.default.removeItem(at: tempURL)
                        Task { @MainActor in
                            self.urlToPreviewInPlayer = finalURL
                        }
                    }
                } else if let url, let stats {
                    Self.addDroppedFramesMetadata(to: url, framesWritten: stats.framesWritten, dropped: stats.dropped, droppedAtEncoder: stats.droppedAtEncoder, expectedFps: stats.expectedFps) {
                        Task { @MainActor in
                            self.urlToPreviewInPlayer = url
                        }
                    }
                } else if let url {
                    Task { @MainActor in
                        self.urlToPreviewInPlayer = url
                    }
                }
            }
        }
    }

    private func startRecordingTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let start = self?.recordingStartTime else { return }
                    self?.recordingDuration = CACurrentMediaTime() - start
                }
            }
            RunLoop.main.add(self.recordingTimer!, forMode: .common)
        }
    }

    private func stopRecordingTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.recordingTimer?.invalidate()
            self?.recordingTimer = nil
        }
    }

    /// Transcodes ProRes to H.264 and adds metadata. Used after ProRes capture for ProRes→H.264 mode.
    private static func transcodeProResToH264(from proResURL: URL, to h264URL: URL, framesWritten: Int, dropped: Int, droppedAtEncoder: Int, expectedFps: Double, completion: @escaping () -> Void) {
        let asset = AVURLAsset(url: proResURL)
        let expectedItem = AVMutableMetadataItem()
        expectedItem.keySpace = .quickTimeMetadata
        expectedItem.key = "com.highspeedwebcam.expectedfps" as NSString
        expectedItem.value = NSNumber(value: expectedFps)
        let droppedItem = AVMutableMetadataItem()
        droppedItem.keySpace = .quickTimeMetadata
        droppedItem.key = "com.highspeedwebcam.droppedframes" as NSString
        droppedItem.value = NSNumber(value: dropped)
        let encoderItem = AVMutableMetadataItem()
        encoderItem.keySpace = .quickTimeMetadata
        encoderItem.key = "com.highspeedwebcam.droppedatencoder" as NSString
        encoderItem.value = NSNumber(value: droppedAtEncoder)
        let metadata = [expectedItem, droppedItem, encoderItem]

        Task {
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
                guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                    await MainActor.run { completion() }
                    return
                }
                session.outputURL = h264URL
                session.outputFileType = .mov
                session.metadata = metadata
                await session.export()
            } catch {}
            await MainActor.run { completion() }
        }
    }

    /// Adds droppedFrames, droppedAtEncoder, and expectedFps metadata to a MOV file via passthrough re-mux.
    private static func addDroppedFramesMetadata(to url: URL, framesWritten: Int, dropped: Int, droppedAtEncoder: Int, expectedFps: Double, completion: @escaping () -> Void) {
        let tempURL = url.deletingLastPathComponent().appendingPathComponent("_temp_" + url.lastPathComponent)

        Task {
            do {
                try await Task.sleep(nanoseconds: 300_000_000)  // 0.3s for file to settle
                let asset = AVURLAsset(url: url)

                let expectedItem = AVMutableMetadataItem()
                expectedItem.keySpace = .quickTimeMetadata
                expectedItem.key = "com.highspeedwebcam.expectedfps" as NSString
                expectedItem.value = NSNumber(value: expectedFps)

                let droppedItem = AVMutableMetadataItem()
                droppedItem.keySpace = .quickTimeMetadata
                droppedItem.key = "com.highspeedwebcam.droppedframes" as NSString
                droppedItem.value = NSNumber(value: dropped)

                let encoderItem = AVMutableMetadataItem()
                encoderItem.keySpace = .quickTimeMetadata
                encoderItem.key = "com.highspeedwebcam.droppedatencoder" as NSString
                encoderItem.value = NSNumber(value: droppedAtEncoder)

                let metadata = [expectedItem, droppedItem, encoderItem]

                guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                    await MainActor.run { completion() }
                    return
                }
                session.outputURL = tempURL
                session.outputFileType = .mov
                session.metadata = metadata

                await session.export()
                if session.status == .completed {
                    _ = try? FileManager.default.replaceItemAt(url, withItemAt: tempURL)
                }
            } catch {}
            await MainActor.run { completion() }
        }
    }
}

private final class RecordingSampleBufferDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let input: AVAssetWriterInput
    let expectedFps: Double
    let startTime: CFTimeInterval
    let useSynthesizedTimestamps: Bool
    let onStats: (Int, Int, Int) -> Void
    var baseTime: CMTime?
    var framesWritten: Int = 0
    var framesSkippedEncoderNotReady: Int = 0
    var lastStatsUpdate: CFTimeInterval = 0

    init(adaptor: AVAssetWriterInputPixelBufferAdaptor, input: AVAssetWriterInput, expectedFps: Double, startTime: CFTimeInterval, useSynthesizedTimestamps: Bool, onStats: @escaping (Int, Int, Int) -> Void) {
        self.adaptor = adaptor
        self.input = input
        self.expectedFps = expectedFps
        self.startTime = startTime
        self.useSynthesizedTimestamps = useSynthesizedTimestamps
        self.onStats = onStats
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard input.isReadyForMoreMediaData else {
            framesSkippedEncoderNotReady += 1
            reportStatsIfNeeded()
            return
        }

        let presentationTime: CMTime
        if useSynthesizedTimestamps {
            let timescale = CMTimeScale(expectedFps.rounded())
            presentationTime = CMTime(value: Int64(framesWritten), timescale: max(1, timescale))
        } else {
            let samplePTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard samplePTS.isValid, samplePTS.seconds.isFinite else { return }
            if let base = baseTime {
                presentationTime = CMTimeSubtract(samplePTS, base)
            } else {
                baseTime = samplePTS
                presentationTime = .zero
            }
            guard presentationTime.seconds >= 0 else { return }
        }

        adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
        framesWritten += 1
        reportStatsIfNeeded()
    }

    private func reportStatsIfNeeded() {
        let now = CACurrentMediaTime()
        guard now - lastStatsUpdate >= 0.5 else { return }
        lastStatsUpdate = now
        let elapsed = now - startTime
        let expected = Int(elapsed * expectedFps)
        let dropped = max(0, expected - framesWritten)
        onStats(framesWritten, dropped, framesSkippedEncoderNotReady)
    }
}
