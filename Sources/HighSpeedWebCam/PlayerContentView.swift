import CoreMedia
import SwiftUI

private let seekModifierRangeClosed = 1...1000

struct PlayerContentView: View {
    @ObservedObject var fileExplorer: FileExplorerState
    @ObservedObject var playerManager: VideoPlayerManager
    @Binding var seekModifier: Int
    @State private var exportFrameRate: Double = 30
    @State private var drawingShapes: [DrawableShape] = []
    @State private var drawingTool: DrawingTool = .line

    var body: some View {
        HSplitView {
            fileExplorerSidebar
                .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)

            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    VideoPlayerView(player: playerManager.player)
                    PlayerDrawingOverlayView(shapes: $drawingShapes, tool: drawingTool)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(true)
                }
                .frame(minWidth: 320, minHeight: 240)
                .background(Color.black)

            if let error = playerManager.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
                    .padding(4)
            }

            if let progress = playerManager.exportProgress {
                ProgressView(value: progress)
                    .padding(.horizontal)
            }

            Divider()

            VStack(spacing: 12) {
                HStack {
                    Button("Open Video…") {
                        playerManager.loadFile(directoryURL: fileExplorer.currentDirectory)
                    }
                    .help("Open a video file from any location")
                    if playerManager.loadedURL != nil {
                        Text(playerManager.loadedURL!.lastPathComponent)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Text("Draw:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $drawingTool) {
                            Text("Line").tag(DrawingTool.line)
                            Text("Circle").tag(DrawingTool.circle)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 120)
                        Button("Clear") {
                            drawingShapes = []
                        }
                        .disabled(drawingShapes.isEmpty)
                    }
                    .help("Draw lines and circles on the video")
                }

                if playerManager.player != nil {
                    VideoProgressBarView(
                        currentTime: playerManager.currentTime,
                        duration: playerManager.duration,
                        clipInPoint: playerManager.clipInPoint,
                        clipOutPoint: playerManager.clipOutPoint,
                        onSeek: { playerManager.seek(to: $0) }
                    )
                    .padding(.horizontal, 4)

                    HStack(spacing: 8) {
                        Button(action: { playerManager.stepBackward() }) {
                            Image(systemName: "backward.frame.fill")
                        }
                        .help("Previous frame (←)")
                        Button(action: { playerManager.togglePlayPause() }) {
                            Image(systemName: playerManager.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .help("Play / Pause (Space)")
                        Button(action: { playerManager.stepForward() }) {
                            Image(systemName: "forward.frame.fill")
                        }
                        .help("Next frame (→)")

                        timeDisplay
                    }

                    HStack(spacing: 8) {
                        Text("Seek modifier (Shift+←/→):")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("", value: Binding(
                            get: { seekModifier },
                            set: { seekModifier = min(max($0, seekModifierRangeClosed.lowerBound), seekModifierRangeClosed.upperBound) }
                        ), format: .number)
                            .frame(width: 44)
                        Text("×")
                            .foregroundStyle(.secondary)
                    }
                    .help("Frames per step when holding Shift with arrow keys (saved between sessions)")

                    HStack {
                        Text("Playback fps:")
                        TextField("fps", value: $playerManager.playbackFrameRate, format: .number)
                            .frame(width: 70)
                            .onChange(of: playerManager.playbackFrameRate) { _ in
                                if playerManager.isPlaying {
                                    playerManager.play()
                                }
                            }
                            .help("Any value; negative = reverse playback")
                        ForEach(VideoPlayerManager.playbackFrameRatePresets, id: \.self) { fps in
                            Button("\(Int(fps))") {
                                playerManager.playbackFrameRate = fps
                                if playerManager.isPlaying { playerManager.play() }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }

                        Text("Loop:")
                        Picker("", selection: $playerManager.loopMode) {
                            ForEach(PlaybackLoopMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 140)
                        .onChange(of: playerManager.loopMode) { _ in
                            playerManager.updateLoopObservers()
                        }
                        .help("Loop mode (l)")
                    }

                    HStack {
                        Button("Set In") {
                            playerManager.setClipInPoint()
                        }
                        .help("Set in point (i)")
                        Button("Set Out") {
                            playerManager.setClipOutPoint()
                        }
                        .help("Set out point (o)")
                        Button("Clear Range") {
                            playerManager.clearClipRange()
                        }
                        if playerManager.clipInPoint != nil || playerManager.clipOutPoint != nil {
                            Text(clipRangeText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    clipInfoView

                    if playerManager.clipRange != nil {
                        HStack {
                            Text("Export clip at fps:")
                            TextField("fps", value: $exportFrameRate, format: .number)
                                .frame(width: 70)
                                .help("Any value; negative = export reversed")
                            ForEach(VideoPlayerManager.playbackFrameRatePresets, id: \.self) { fps in
                                Button("\(Int(fps))") {
                                    exportFrameRate = fps
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            }
                            Button("Export Clip…") {
                                playerManager.exportClip(outputFrameRate: exportFrameRate)
                            }
                        }
                    }
                }
            }
            .padding()
            }
        }
        .frame(minWidth: 560, minHeight: 450)
        .onAppear {
            playerManager.onFileLoaded = { fileExplorer.recordDirectory(from: $0) }
        }
    }

    private var fileExplorerSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: { fileExplorer.chooseFolder() }) {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("Choose folder")
                Text(fileExplorer.currentDirectory.lastPathComponent)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
            .padding(8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(fileExplorer.videoFiles, id: \.self) { url in
                        Button {
                            fileExplorer.selectFile(at: url)
                            playerManager.load(url: url)
                        } label: {
                            HStack {
                                Image(systemName: "film")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, alignment: .leading)
                                Text(url.lastPathComponent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .font(.system(.body, design: .default))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(fileExplorer.selectedURL == url ? Color.accentColor.opacity(0.3) : Color.clear)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var timeDisplay: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("Actual:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(timeString(playerManager.currentTime))
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 56)
                Text("/")
                Text(timeString(playerManager.duration))
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 56)
            }
            if let src = playerManager.sourceFrameRate, src > 0, playerManager.playbackFrameRate != 0 {
                let fps = playerManager.playbackFrameRate
                let playbackCurrent = CMTimeGetSeconds(playerManager.currentTime) * src / fps
                let playbackDuration = CMTimeGetSeconds(playerManager.duration) * src / abs(fps)
                HStack(spacing: 4) {
                    Text("At \(fps == fps.rounded() ? "\(Int(fps))" : String(format: "%.1f", fps)) fps\(fps < 0 ? " (reverse)" : ""):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(timeString(CMTime(seconds: playbackCurrent, preferredTimescale: 600)))
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 56)
                    Text("/")
                    Text(timeString(CMTime(seconds: playbackDuration, preferredTimescale: 600)))
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 56)
                }
                .font(.caption)
            }
        }
    }

    private var clipRangeText: String {
        let `in` = playerManager.clipInPoint.map { timeString($0) } ?? "—"
        let out = playerManager.clipOutPoint.map { timeString($0) } ?? "—"
        return "In: \(`in`)  Out: \(out)"
    }

    @ViewBuilder
    private var clipInfoView: some View {
        if playerManager.player != nil {
            HStack(spacing: 16) {
                if let total = playerManager.totalFrames {
                    if let fps = playerManager.sourceFrameRate, fps > 0 {
                        let expected = playerManager.expectedFrameRateFromMetadata
                        let dropped = playerManager.droppedFramesFromMetadata
                        if let exp = expected, exp > 0 {
                            if let d = dropped, d > 0 {
                                let enc = playerManager.droppedAtEncoderFromMetadata
                                let dropDetail = (enc ?? 0) > 0 ? ", \(enc!) at encoder" : ""
                                Text("Frames: \(total) @ \(Int(round(fps))) fps (expected \(Int(exp)), \(d) dropped\(dropDetail))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if abs(fps - exp) > 0.5 {
                                let pct = Int(round((1 - fps / exp) * 100))
                                Text("Frames: \(total) @ \(Int(round(fps))) fps (expected \(Int(exp)), \(pct)% dropped)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Frames: \(total) @ \(Int(round(fps))) fps")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Frames: \(total) @ \(Int(round(fps))) fps")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Frames: \(total)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let clip = playerManager.clipFrameCount, playerManager.clipRange != nil {
                    Text("Clip: \(clip)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func timeString(_ time: CMTime) -> String {
        let sec = CMTimeGetSeconds(time)
        guard sec.isFinite else { return "0:00" }
        let m = Int(sec) / 60
        let s = sec.truncatingRemainder(dividingBy: 60)
        return String(format: "%d:%05.2f", m, s)
    }
}
