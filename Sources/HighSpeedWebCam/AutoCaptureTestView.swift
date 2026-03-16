import AVFoundation
import AppKit
import SwiftUI

/// Player for inspecting frames in the test clip, with frame-accurate seeking.
@MainActor
final class TestClipPlayer: ObservableObject {
    @Published var player: AVPlayer?
    @Published var currentFrameIndex: Int = 0
    @Published var duration: CMTime = .zero
    @Published var loadedURL: URL?

    private var asset: AVAsset?
    private var frameTimestamps: [CMTime] = []
    private var timeObserver: Any?

    var totalFrames: Int { frameTimestamps.count }

    func load(url: URL, frameTimestamps: [CMTime]) {
        guard !frameTimestamps.isEmpty else { return }
        if loadedURL == url, self.frameTimestamps.count == frameTimestamps.count { return }
        cleanup()
        let asset = AVAsset(url: url)
        self.asset = asset
        self.frameTimestamps = frameTimestamps
        loadedURL = url

        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        self.player = player
        player.pause()

        Task {
            let dur = try? await asset.load(.duration)
            if let dur { duration = dur }
        }

        let interval = CMTime(seconds: 0.02, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.updateCurrentFrame(from: time)
            }
        }
    }

    func seekToFrame(_ index: Int) {
        guard index >= 0, index < frameTimestamps.count, let p = player else { return }
        p.pause()
        let ts = frameTimestamps[index]
        p.seek(to: ts, toleranceBefore: .zero, toleranceAfter: .zero)
        currentFrameIndex = index
    }

    func stepForward(by n: Int = 1) {
        let next = min(currentFrameIndex + n, totalFrames - 1)
        seekToFrame(next)
    }

    func stepBackward(by n: Int = 1) {
        let prev = max(currentFrameIndex - n, 0)
        seekToFrame(prev)
    }

    private func updateCurrentFrame(from time: CMTime) {
        guard !frameTimestamps.isEmpty else { return }
        var best = 0
        var bestDelta = Double.infinity
        for (i, ts) in frameTimestamps.enumerated() {
            let delta = abs(CMTimeGetSeconds(CMTimeSubtract(time, ts)))
            if delta < bestDelta {
                bestDelta = delta
                best = i
            }
        }
        currentFrameIndex = best
    }

    private func cleanup() {
        if let obs = timeObserver, let p = player {
            p.removeTimeObserver(obs)
        }
        timeObserver = nil
        player?.pause()
        player = nil
        asset = nil
        frameTimestamps = []
        loadedURL = nil
    }
}

struct AutoCaptureTestView: View {
    @ObservedObject var camera: CameraManager
    @ObservedObject var state: AutoCaptureTestState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Load clip…") {
                    state.loadFile()
                }
                Button("Use camera settings") {
                    state.testSettings = camera.autoCaptureSettings
                }
                .help("Copy ROI and settings from Camera tab")
                if let url = state.testURL {
                    Text(url.lastPathComponent)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
            }

            if let url = state.testURL {
                ZStack(alignment: .topLeading) {
                    if state.testResult != nil {
                        VideoPlayerView(player: state.testClipPlayer.player)
                            .frame(minWidth: 320, minHeight: 200)
                            .background(Color.black)
                    } else {
                        VideoPreviewForTest(url: url)
                            .frame(minWidth: 320, minHeight: 200)
                            .background(Color.black)
                    }

                    ROIOverlayView(
                        videoWidth: state.videoWidth,
                        videoHeight: state.videoHeight,
                        roi: Binding(
                            get: { state.testSettings.roi },
                            set: { var s = state.testSettings; s.roi = $0; state.testSettings = s }
                        )
                    )
                    .frame(minWidth: 320, minHeight: 200)
                    .allowsHitTesting(state.testResult == nil)
                }

                settingsSection

                HStack {
                    Button("Run test") {
                        Task { await state.runTest() }
                    }
                    .disabled(state.isRunning)

                    if state.isRunning {
                        ProgressView()
                            .scaleEffect(0.7)
                        Text("Processing… \(state.progressCurrent)/\(state.progressTotal) frames")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let result = state.testResult {
                    triggerPreviewSection(result)
                }

                if let error = state.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } else {
                Text("Load a video clip to test auto-capture settings.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .padding()
        .frame(minWidth: 400, minHeight: 400)
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings (same as Camera tab)")
                .font(.headline)

            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Buffer: \(state.testSettings.bufferSize) frames")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { Double(state.testSettings.bufferSize) },
                        set: { var s = state.testSettings; s.bufferSize = Int($0); state.testSettings = s }
                    ), in: Double(AutoCaptureSettings.bufferSizeRange.lowerBound)...Double(AutoCaptureSettings.bufferSizeRange.upperBound), step: 10)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Smoothing: \(state.testSettings.smoothingWindow) frames")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { Double(state.testSettings.smoothingWindow) },
                        set: { var s = state.testSettings; s.smoothingWindow = Int($0); state.testSettings = s }
                    ), in: Double(AutoCaptureSettings.smoothingRange.lowerBound)...Double(AutoCaptureSettings.smoothingRange.upperBound), step: 2)
                }
            }

            HStack(spacing: 16) {
                HStack {
                    Text("Threshold:")
                    TextField("", value: Binding(
                        get: { state.testSettings.changeThreshold },
                        set: { var s = state.testSettings; s.changeThreshold = $0; state.testSettings = s }
                    ), format: .number)
                        .frame(width: 50)
                }
                HStack {
                    Text("Cooldown (sec):")
                    TextField("", value: Binding(
                        get: { state.testSettings.cooldownSeconds },
                        set: { var s = state.testSettings; s.cooldownSeconds = $0; state.testSettings = s }
                    ), format: .number)
                        .frame(width: 50)
                }
            }
        }
    }

    private func triggerPreviewSection(_ result: AutoCaptureTestResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Results")
                .font(.headline)

            Text("\(result.totalFrames) frames @ \(String(format: "%.0f", result.fps)) fps • \(result.triggerFrames.count) trigger(s)")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button(action: { state.testClipPlayer.stepBackward() }) {
                    Image(systemName: "backward.frame.fill")
                }
                .help("Previous frame (←)")
                Button(action: { state.testClipPlayer.stepForward() }) {
                    Image(systemName: "forward.frame.fill")
                }
                .help("Next frame (→)")

                Text("Frame \(state.testClipPlayer.currentFrameIndex + 1) / \(state.testClipPlayer.totalFrames)")
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 120)

                if let triggerIdx = result.triggerFrames.firstIndex(of: state.testClipPlayer.currentFrameIndex) {
                    Text("Trigger \(triggerIdx + 1)")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.green)
                }
            }

            if result.triggerFrames.isEmpty {
                Text("No triggers detected. Try lowering the threshold or adjusting the ROI.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Triggers (click to jump):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(result.triggerFrames.enumerated()), id: \.offset) { i, frame in
                        let time = result.triggerTimes[i]
                        let sec = CMTimeGetSeconds(time)
                        let isCurrent = state.testClipPlayer.currentFrameIndex == frame
                        Button {
                            state.testClipPlayer.seekToFrame(frame)
                        } label: {
                            Text("Trigger \(i + 1): frame \(frame) at \(String(format: "%.2f", sec))s")
                                .font(.system(.body, design: .monospaced))
                                .padding(4)
                                .background(isCurrent ? Color.accentColor.opacity(0.3) : Color.clear)
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

@MainActor
final class AutoCaptureTestState: ObservableObject {
    @Published var testURL: URL?
    @Published var testSettings = AutoCaptureSettings()
    @Published var testResult: AutoCaptureTestResult?
    @Published var isRunning = false
    @Published var errorMessage: String?
    @Published var progressCurrent: Int = 0
    @Published var progressTotal: Int = 0
    @Published var videoWidth: Int = 1280
    @Published var videoHeight: Int = 720
    @Published var testClipPlayer = TestClipPlayer()

    func loadFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, .movie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        testURL = url
        testResult = nil
        errorMessage = nil

        Task {
            let asset = AVAsset(url: url)
            if let track = asset.tracks(withMediaType: .video).first {
                let size = track.naturalSize
                let transform = track.preferredTransform
                var width = Int(size.width)
                var height = Int(size.height)
                if transform.a == 0, abs(transform.b) == 1, abs(transform.c) == 1, transform.d == 0 {
                    swap(&width, &height)
                }
                videoWidth = width
                videoHeight = height
            }
        }
    }

    func runTest() async {
        guard let url = testURL else { return }
        isRunning = true
        errorMessage = nil
        testResult = nil
        progressCurrent = 0
        progressTotal = 0

        do {
            let result = try await AutoCaptureTester.process(url: url, settings: testSettings) { [weak self] current, total in
                Task { @MainActor in
                    self?.progressCurrent = current
                    self?.progressTotal = total
                }
            }
            testResult = result
            if let url = testURL {
                testClipPlayer.load(url: url, frameTimestamps: result.frameTimestamps)
                if let firstTrigger = result.triggerFrames.first {
                    testClipPlayer.seekToFrame(firstTrigger)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        isRunning = false
        progressCurrent = 0
        progressTotal = 0
    }
}

/// Displays first frame of a video for ROI setup.
struct VideoPreviewForTest: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> VideoPreviewNSView {
        let view = VideoPreviewNSView()
        view.load(url: url)
        return view
    }

    func updateNSView(_ nsView: VideoPreviewNSView, context: Context) {
        nsView.load(url: url)
    }
}

final class VideoPreviewNSView: NSView {
    private let imageLayer = CALayer()
    private var currentURL: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        imageLayer.contentsGravity = .resizeAspect
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
    }

    func load(url: URL) {
        guard url != currentURL else { return }
        currentURL = url

        Task { @MainActor in
            let generator = AVAssetImageGenerator(asset: AVAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero

            do {
                let cgImage = try generator.copyCGImage(at: .zero, actualTime: nil)
                imageLayer.contents = cgImage
            } catch {
                imageLayer.contents = nil
            }
        }
    }
}
