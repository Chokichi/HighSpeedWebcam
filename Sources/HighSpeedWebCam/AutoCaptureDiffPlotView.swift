import AppKit
import QuartzCore
import SwiftUI

/// Holds rolling difference data and peaks for the auto-capture test plot.
final class AutoCaptureDiffPlotState: ObservableObject {
    struct DataPoint: Identifiable {
        let id = UUID()
        let timestamp: CFTimeInterval
        let diff: Double
    }

    struct Peak: Identifiable {
        let id = UUID()
        let timestamp: CFTimeInterval
        let value: Double
    }

    @Published private(set) var dataPoints: [DataPoint] = []
    @Published private(set) var peaks: [Peak] = []
    @Published var xMaxSeconds: Double = 10.0
    @Published var threshold: Double = 15.0
    @Published private(set) var isRunning: Bool = false

    private let lock = NSLock()
    private var rawPoints: [(CFTimeInterval, Double)] = []
    private var rawPeaks: [(CFTimeInterval, Double)] = []

    static let xMaxSecondsRange = 1.0...60.0

    func start() {
        lock.withLock {
            rawPoints.removeAll()
            rawPeaks.removeAll()
        }
        dataPoints = []
        peaks = []
        isRunning = true
    }

    func stop() {
        isRunning = false
    }

    func addPoint(timestamp: CFTimeInterval, diff: Double) {
        lock.withLock {
            rawPoints.append((timestamp, diff))
        }
        publish()
    }

    func recordPeak(timestamp: CFTimeInterval, value: Double) {
        lock.withLock {
            rawPeaks.append((timestamp, value))
        }
        publish()
    }

    func clear() {
        lock.withLock {
            rawPoints.removeAll()
            rawPeaks.removeAll()
        }
        dataPoints = []
        peaks = []
    }

    private func publish() {
        let now = CACurrentMediaTime()
        let xMax = xMaxSeconds
        let cutoff = now - xMax

        let (pts, pks): ([DataPoint], [Peak]) = lock.withLock {
            rawPoints = rawPoints.filter { $0.0 >= cutoff }
            rawPeaks = rawPeaks.filter { $0.0 >= cutoff }
            return (
                rawPoints.map { DataPoint(timestamp: $0.0, diff: $0.1) },
                rawPeaks.map { Peak(timestamp: $0.0, value: $0.1) }
            )
        }
        if Thread.isMainThread {
            dataPoints = pts
            peaks = pks
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.dataPoints = pts
                self?.peaks = pks
            }
        }
    }

    func csvString() -> String {
        let now = CACurrentMediaTime()
        var lines = ["seconds_ago,diff"]
        for p in dataPoints {
            let age = now - p.timestamp
            lines.append(String(format: "%.4f,%.4f", age, p.diff))
        }
        lines.append("")
        lines.append("# Peaks (seconds_ago,value)")
        for pk in peaks {
            let age = now - pk.timestamp
            lines.append(String(format: "%.4f,%.4f", age, pk.value))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Plot View

struct AutoCaptureDiffPlotView: View {
    @ObservedObject var state: AutoCaptureDiffPlotState
    @ObservedObject var camera: CameraManager
    let onStart: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("ROI Difference Over Time")
                    .font(.headline)
                Spacer()
                if state.isRunning {
                    Button("Stop") { onStop() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                } else {
                    Button("Start") { onStart() }
                        .buttonStyle(.borderedProminent)
                }
            }

            HStack(spacing: 20) {
                HStack {
                    Text("Threshold:")
                    TextField("", value: Binding(
                        get: { camera.autoCaptureSettings.changeThreshold },
                        set: { var s = camera.autoCaptureSettings; s.changeThreshold = $0; camera.autoCaptureSettings = s }
                    ), format: .number)
                        .frame(width: 50)
                }
                .help("Higher = less sensitive")

                VStack(alignment: .leading, spacing: 2) {
                    Text("Smoothing: \(camera.autoCaptureSettings.smoothingWindow) frames")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { Double(camera.autoCaptureSettings.smoothingWindow) },
                        set: { var s = camera.autoCaptureSettings; s.smoothingWindow = Int($0); camera.autoCaptureSettings = s }
                    ), in: Double(AutoCaptureSettings.smoothingRange.lowerBound)...Double(AutoCaptureSettings.smoothingRange.upperBound), step: 2)
                        .frame(width: 120)
                }
            }

            HStack {
                Text("X-axis max (sec):")
                TextField("", value: $state.xMaxSeconds, format: .number)
                    .frame(width: 50)
                Slider(value: $state.xMaxSeconds, in: AutoCaptureDiffPlotState.xMaxSecondsRange, step: 1)
                    .frame(width: 120)
                Spacer()
                Button("Save CSV…") { saveCSV() }
                    .disabled(state.dataPoints.isEmpty)
            }
            .help("Time window: oldest (left) to newest (right). Save data to CSV file.")

            DiffPlotCanvas(state: state, threshold: camera.autoCaptureSettings.changeThreshold)
                .frame(minHeight: 280)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            if !state.peaks.isEmpty {
                Text("Peaks: \(state.peaks.count) threshold crossings detected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(minWidth: 500, minHeight: 380)
    }

    private func saveCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "autocapture_diff_\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try state.csvString().write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            // Could show alert
        }
    }
}

// MARK: - Canvas

private struct DiffPlotCanvas: NSViewRepresentable {
    @ObservedObject var state: AutoCaptureDiffPlotState
    var threshold: Double

    func makeNSView(context: Context) -> DiffPlotNSView {
        DiffPlotNSView()
    }

    func updateNSView(_ nsView: DiffPlotNSView, context: Context) {
        nsView.update(
            dataPoints: state.dataPoints,
            peaks: state.peaks,
            xMaxSeconds: state.xMaxSeconds,
            threshold: threshold
        )
    }
}

private final class DiffPlotNSView: NSView {
    private var dataPoints: [AutoCaptureDiffPlotState.DataPoint] = []
    private var peaks: [AutoCaptureDiffPlotState.Peak] = []
    private var xMaxSeconds: Double = 10
    private var threshold: Double = 15

    override var isFlipped: Bool { true }

    func update(
        dataPoints: [AutoCaptureDiffPlotState.DataPoint],
        peaks: [AutoCaptureDiffPlotState.Peak],
        xMaxSeconds: Double,
        threshold: Double
    ) {
        self.dataPoints = dataPoints
        self.peaks = peaks
        self.xMaxSeconds = xMaxSeconds
        self.threshold = threshold
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let bounds = self.bounds
        let inset: CGFloat = 50
        let plotRect = bounds.insetBy(dx: inset, dy: inset)
        guard plotRect.width > 0, plotRect.height > 0 else { return }

        let now = CACurrentMediaTime()
        let cutoff = now - xMaxSeconds

        // Y range: 0 to max(threshold, maxDiff) * 1.15
        let maxDiff = dataPoints.map(\.diff).max() ?? 0
        let peakMax = peaks.map(\.value).max() ?? 0
        let yMaxVal = max(threshold, maxDiff, peakMax, 1) * 1.15

        // X: seconds ago. Left = xMaxSeconds (oldest), Right = 0 (newest)
        func xForSecondsAgo(_ secAgo: Double) -> CGFloat {
            let frac = secAgo / xMaxSeconds
            return plotRect.minX + CGFloat(1 - frac) * plotRect.width
        }
        func yForVal(_ val: Double) -> CGFloat {
            let frac = val / yMaxVal
            return plotRect.maxY - CGFloat(frac) * plotRect.height
        }

        // Background
        NSColor.windowBackgroundColor.setFill()
        ctx.fill(bounds)

        // Grid
        NSColor.gridColor.withAlphaComponent(0.3).setStroke()
        ctx.setLineWidth(0.5)
        for i in 1..<5 {
            let y = plotRect.maxY - CGFloat(i) / 5 * plotRect.height
            ctx.move(to: CGPoint(x: plotRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: y))
        }
        for i in 1..<5 {
            let x = plotRect.minX + CGFloat(i) / 5 * plotRect.width
            ctx.move(to: CGPoint(x: x, y: plotRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: plotRect.maxY))
        }
        ctx.strokePath()

        // Threshold line
        NSColor.orange.withAlphaComponent(0.8).setStroke()
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        let threshY = yForVal(threshold)
        ctx.move(to: CGPoint(x: plotRect.minX, y: threshY))
        ctx.addLine(to: CGPoint(x: plotRect.maxX, y: threshY))
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        // Data line
        if dataPoints.count >= 2 {
            NSColor.controlAccentColor.setStroke()
            ctx.setLineWidth(1.5)
            let pts = dataPoints.filter { $0.timestamp >= cutoff }
            for (i, p) in pts.enumerated() {
                let secAgo = now - p.timestamp
                let x = xForSecondsAgo(secAgo)
                let y = yForVal(p.diff)
                if i == 0 {
                    ctx.move(to: CGPoint(x: x, y: y))
                } else {
                    ctx.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.strokePath()
        }

        // Peak markers and labels
        let font = NSFont.systemFont(ofSize: 9)
        let peakAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.systemRed
        ]
        for pk in peaks {
            guard pk.timestamp >= cutoff else { continue }
            let secAgo = now - pk.timestamp
            let x = xForSecondsAgo(secAgo)
            let y = yForVal(pk.value)
            NSColor.red.setFill()
            ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
            let label = String(format: "%.1f", pk.value)
            label.draw(at: CGPoint(x: x - 12, y: y - 14), withAttributes: peakAttrs)
        }

        // Axis labels
        let axisFont = NSFont.systemFont(ofSize: 10)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: axisFont,
            .foregroundColor: NSColor.labelColor
        ]
        // X axis: 0, xMax/4, xMax/2, 3xMax/4, xMax
        for i in 0...4 {
            let sec = Double(i) / 4 * xMaxSeconds
            let x = plotRect.minX + CGFloat(i) / 4 * plotRect.width - 12
            let y = plotRect.maxY + 4
            String(format: "%.0f", sec).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
        }
        // Y axis
        for i in 0...4 {
            let val = Double(i) / 4 * yMaxVal
            let y = plotRect.maxY - CGFloat(i) / 4 * plotRect.height - 6
            String(format: "%.0f", val).draw(at: CGPoint(x: plotRect.minX - 35, y: y), withAttributes: attrs)
        }
        "sec ago".draw(at: CGPoint(x: plotRect.midX - 25, y: plotRect.maxY + 18), withAttributes: attrs)
    }
}
