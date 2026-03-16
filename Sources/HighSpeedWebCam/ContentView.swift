import AVFoundation
import AppKit
import SwiftUI

private let seekModifierKey = "HighSpeedWebCam.seekModifier"
private let seekModifierRange = 1...1000

struct ContentView: View {
    @AppStorage(seekModifierKey) private var seekModifier: Int = 10
    @State private var selectedTab = 0
    @StateObject private var camera = CameraManager()
    @StateObject private var fileExplorer = FileExplorerState()
    @StateObject private var playerManager = VideoPlayerManager()
    @StateObject private var uvcController = UVCController()
    @StateObject private var autoCaptureTestState = AutoCaptureTestState()
    @StateObject private var diffPlotState = AutoCaptureDiffPlotState()
    @State private var diffPlotWindow: NSWindow?
    @State private var diffPlotWindowDelegate: DiffPlotWindowDelegate?

    var body: some View {
        TabView(selection: $selectedTab) {
            cameraTab
                .tabItem { Label("Camera", systemImage: "camera") }
                .tag(0)

            PlayerContentView(fileExplorer: fileExplorer, playerManager: playerManager, seekModifier: $seekModifier)
                .tabItem { Label("Player", systemImage: "play.rectangle") }
                .tag(1)

            AutoCaptureTestView(camera: camera, state: autoCaptureTestState)
                .tabItem { Label("Auto-capture test", systemImage: "wand.and.stars") }
                .tag(2)
        }
        .frame(minWidth: 400, minHeight: 400)
        .onChange(of: selectedTab) { newValue in
            if newValue == 1 {
                fileExplorer.loadVideoFiles()
            }
        }
        .onChange(of: camera.urlToPreviewInPlayer) { url in
            guard let url else { return }
            selectedTab = 1
            fileExplorer.recordDirectory(from: url)
            playerManager.load(url: url)
            camera.urlToPreviewInPlayer = nil
        }
        .background(AppKeyMonitor(
            selectedTab: selectedTab,
            seekModifier: min(max(seekModifier, seekModifierRange.lowerBound), seekModifierRange.upperBound),
            onTabSwitchCameraPlayer: { selectedTab = (selectedTab == 0) ? 1 : 0 },
            onSpaceCamera: {
                if camera.recordingCountdownRemaining != nil {
                    camera.cancelCountdown()
                } else if camera.autoCaptureEnabled {
                    if camera.autoCaptureArmed {
                        camera.disarmAutoCapture()
                    } else {
                        camera.armAutoCapture()
                    }
                } else {
                    toggleRecording()
                }
            },
            onSpacePlayer: { playerManager.togglePlayPause() },
            onPlayerLeftDown: { playerManager.stepBackward(by: $0) },
            onPlayerRightDown: { playerManager.stepForward(by: $0) },
            onPlayerSetIn: { playerManager.setClipInPoint() },
            onPlayerSetOut: { playerManager.setClipOutPoint() },
            onPlayerCycleLoop: { playerManager.cycleLoopMode() },
            onTestLeftDown: { autoCaptureTestState.testClipPlayer.stepBackward(by: $0) },
            onTestRightDown: { autoCaptureTestState.testClipPlayer.stepForward(by: $0) }
        ))
    }

    private var cameraTab: some View {
        ZStack(alignment: .center) {
        HStack(spacing: 0) {
            if UVCController.isUVCControllable(modelID: camera.selectedDevice?.modelID ?? "") {
                UVControlPanel(
                    uvc: uvcController,
                    camera: camera,
                    onConnect: {
                        _ = uvcController.connect()
                        if uvcController.isConnected {
                            if camera.supportedExposureModes.contains(.locked) {
                                camera.exposureMode = .locked
                                camera.applyExposureMode()
                            }
                        }
                    },
                    onDisconnect: {
                        uvcController.disconnect()
                        if camera.supportedExposureModes.contains(.locked) {
                            camera.exposureMode = .locked
                        }
                    },
                    onSettingChanged: {
                        if camera.supportedExposureModes.contains(.locked) {
                            camera.exposureMode = .locked
                            camera.applyExposureMode()
                        }
                    }
                )
                .frame(width: 220)
                Divider()
            }

            VStack(spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        CameraPreviewView(session: camera.captureSession)
                            .frame(minWidth: 320, minHeight: 240)
                            .background(Color.black)

                        if camera.autoCaptureEnabled, let format = camera.selectedFormat {
                            ROIOverlayView(
                                videoWidth: Int(format.width),
                                videoHeight: Int(format.height),
                                roi: Binding(
                                    get: { camera.autoCaptureSettings.roi },
                                    set: { var s = camera.autoCaptureSettings; s.roi = $0; camera.autoCaptureSettings = s }
                                )
                            )
                            .frame(minWidth: 320, minHeight: 240)
                            .allowsHitTesting(camera.autoCaptureEnabled && !camera.autoCaptureArmed)
                        }

                    }

                    Divider()

                VStack(spacing: 12) {
                    if let error = camera.errorMessage {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }

                    HStack {
                        Text("Camera:")
                        Picker("", selection: Binding(
                            get: { camera.selectedDevice?.uniqueID ?? "" },
                            set: { id in
                                if !camera.isRecording, let device = camera.devices.first(where: { $0.uniqueID == id }) {
                                    camera.selectDevice(device)
                                    camera.startSession()
                                }
                            }
                        )) {
                            ForEach(camera.devices, id: \.uniqueID) { device in
                                Text(device.localizedName).tag(device.uniqueID)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 200)
                        .disabled(camera.isRecording)
                        Button(action: { camera.refreshDevices() }) {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Refresh camera list")
                        .disabled(camera.isRecording)
                    }

                    HStack {
                        Text("Format:")
                        Picker("", selection: Binding(
                            get: { camera.selectedFormat?.id ?? "" },
                            set: { id in
                                if !camera.isRecording, let format = camera.formats.first(where: { $0.id == id }) {
                                    camera.selectFormat(format)
                                    camera.startSession()
                                }
                            }
                        )) {
                            ForEach(camera.formats) { format in
                                Text(format.displayName).tag(format.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 350)
                        .disabled(camera.isRecording)
                        .help("For fewer dropped frames: connect the camera directly to your Mac. USB hubs can cause drops.")
                    }

                    HStack {
                        Text("Record as:")
                        Picker("", selection: $camera.recordingFormat) {
                            ForEach(RecordingFormat.allCases, id: \.self) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 160)
                        .disabled(camera.isRecording)
                        .help("H.264: direct. ProRes: larger files, fewer drops. ProRes→H.264: capture ProRes then convert on save.")
                    }

                    if !camera.supportedExposureModes.isEmpty {
                        HStack {
                            Text("Exposure:")
                            Picker("", selection: Binding(
                                get: { camera.exposureMode },
                                set: { mode in
                                    if !camera.isRecording {
                                        camera.exposureMode = mode
                                        camera.applyExposureMode()
                                    }
                                }
                            )) {
                                ForEach(camera.supportedExposureModes, id: \.rawValue) { mode in
                                    Text(exposureModeName(mode)).tag(mode)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(width: 180)
                            .disabled(camera.isRecording)
                        }
                    }

                    HStack {
                        Text("Start delay (sec):")
                        TextField("0", value: $camera.recordingDelaySeconds, format: .number)
                            .frame(width: 50)
                            .disabled(camera.isRecording)
                    }

                    autoCaptureSection

                    HStack {
                        Text("Save to:")
                        Text(camera.saveDirectory.path)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 200)
                        Button("Choose…") {
                            camera.chooseSaveDirectory()
                        }
                        .disabled(camera.isRecording)
                    }

                    HStack(spacing: 16) {
                        if camera.isRecording {
                            Text(String(format: "Recording: %.1fs", camera.recordingDuration))
                                .foregroundStyle(.red)
                                .fontWeight(.medium)
                            if camera.recordingFramesWritten > 0 || camera.recordingDroppedEstimate > 0 {
                                let enc = camera.recordingDroppedAtEncoder
                                let dropText = enc > 0
                                    ? "Dropped: ~\(camera.recordingDroppedEstimate) (\(enc) at encoder)"
                                    : "Dropped: ~\(camera.recordingDroppedEstimate)"
                                Text("Frames: \(camera.recordingFramesWritten)  \(dropText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if camera.autoCaptureEnabled {
                            Button(camera.autoCaptureArmed ? "Disarm" : "Arm") {
                                if camera.autoCaptureArmed {
                                    camera.disarmAutoCapture()
                                } else {
                                    camera.armAutoCapture()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(camera.autoCaptureArmed ? .orange : .accentColor)
                            .keyboardShortcut(.space, modifiers: [])
                            .disabled(camera.isRecording)
                            .help(camera.autoCaptureArmed ? "Stop monitoring for triggers (Space)" : "Start monitoring ROI for motion (Space)")
                        } else {
                            Button(camera.isRecording ? "Stop Recording" : "Start Recording") {
                                toggleRecording()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(camera.isRecording ? .red : .accentColor)
                            .keyboardShortcut(.space, modifiers: [])
                            .help("Start or stop recording (Space)")
                        }
                    }
                }
                .padding()
            }
        }

            if let countdown = camera.recordingCountdownRemaining, countdown > 0 {
                Color.black.opacity(0.6)
                    .ignoresSafeArea()
                GeometryReader { geo in
                    let size = min(geo.size.width, geo.size.height) * 0.7
                    Text(countdown <= 1 ? String(format: "%.1f", countdown) : "\(Int(ceil(countdown)))")
                        .font(.system(size: size, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            camera.startSession()
        }
        .onDisappear {
            camera.stopSession()
            uvcController.disconnect()
        }
        .onChange(of: camera.selectedDevice?.uniqueID) { _ in
            uvcController.disconnect()
        }
        .onChange(of: camera.selectedFormat?.id) { _ in
            if uvcController.isConnected {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    _ = uvcController.refresh()
                }
            }
        }
    }

    @ViewBuilder
    private var autoCaptureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Auto-capture (golf shot)", isOn: $camera.autoCaptureEnabled)
                .disabled(camera.isRecording)
                .help("Detect motion in ROI and save rolling buffer when triggered")

            if camera.autoCaptureEnabled {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Buffer: \(camera.autoCaptureSettings.bufferSize) frames")
                            .font(.caption)
                        Slider(value: Binding(
                            get: { Double(camera.autoCaptureSettings.bufferSize) },
                            set: { var s = camera.autoCaptureSettings; s.bufferSize = Int($0); camera.autoCaptureSettings = s }
                        ), in: Double(AutoCaptureSettings.bufferSizeRange.lowerBound)...Double(AutoCaptureSettings.bufferSizeRange.upperBound), step: 10)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Smoothing: \(camera.autoCaptureSettings.smoothingWindow) frames")
                            .font(.caption)
                        Slider(value: Binding(
                            get: { Double(camera.autoCaptureSettings.smoothingWindow) },
                            set: { var s = camera.autoCaptureSettings; s.smoothingWindow = Int($0); camera.autoCaptureSettings = s }
                        ), in: Double(AutoCaptureSettings.smoothingRange.lowerBound)...Double(AutoCaptureSettings.smoothingRange.upperBound), step: 2)
                    }
                }

                HStack(spacing: 16) {
                    HStack {
                        Text("Threshold:")
                        TextField("", value: Binding(
                            get: { camera.autoCaptureSettings.changeThreshold },
                            set: { var s = camera.autoCaptureSettings; s.changeThreshold = $0; camera.autoCaptureSettings = s }
                        ), format: .number)
                            .frame(width: 50)
                    }
                    .help("Higher = less sensitive")

                    HStack {
                        Text("Cooldown (sec):")
                        TextField("", value: Binding(
                            get: { camera.autoCaptureSettings.cooldownSeconds },
                            set: { var s = camera.autoCaptureSettings; s.cooldownSeconds = $0; camera.autoCaptureSettings = s }
                        ), format: .number)
                            .frame(width: 50)
                    }
                    .help("Seconds to wait before next trigger")

                    Button("Test") {
                        openDiffPlotWindow()
                    }
                    .disabled(camera.isRecording || camera.autoCaptureArmed || camera.selectedFormat == nil)
                    .help("Open live plot of ROI difference (no clips saved)")

                    if camera.autoCaptureArmed {
                        Text("Armed • diff: \(camera.autoCaptureSmoothedDiff, specifier: "%.1f")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if camera.autoCaptureTestModeActive {
                        Text("Test mode • diff: \(camera.autoCaptureSmoothedDiff, specifier: "%.1f")")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if let url = camera.autoCaptureLastSavedURL {
                        Text("Saved: \(url.lastPathComponent)")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private func toggleRecording() {
        if camera.isRecording {
            camera.stopRecording()
        } else {
            camera.startRecording()
        }
    }

    private func openDiffPlotWindow() {
        if let existing = diffPlotWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        diffPlotState.xMaxSeconds = 10
        let view = AutoCaptureDiffPlotView(
            state: diffPlotState,
            camera: camera,
            onStart: {
                diffPlotState.start()
                camera.startAutoCaptureTestMode(
                    onDataPoint: { [diffPlotState] ts, d in
                        diffPlotState.addPoint(timestamp: ts, diff: d)
                    },
                    onPeak: { [diffPlotState] ts, v in
                        diffPlotState.recordPeak(timestamp: ts, value: v)
                    }
                )
            },
            onStop: {
                camera.stopAutoCaptureTestMode()
                diffPlotState.stop()
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(x: 0, y: 0, width: 520, height: 420)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "ROI Difference Test"
        window.contentView = hosting
        window.center()
        window.isReleasedWhenClosed = false
        let delegate = DiffPlotWindowDelegate(onClose: {
            diffPlotWindow = nil
            diffPlotWindowDelegate = nil
            if camera.autoCaptureTestModeActive {
                camera.stopAutoCaptureTestMode()
                diffPlotState.stop()
            }
        })
        diffPlotWindowDelegate = delegate
        window.delegate = delegate
        window.makeKeyAndOrderFront(nil)
        diffPlotWindow = window
    }

    private func exposureModeName(_ mode: AVCaptureDevice.ExposureMode) -> String {
        switch mode {
        case .locked: return "Locked"
        case .autoExpose: return "Auto (once)"
        case .continuousAutoExposure: return "Continuous auto"
        case .custom: return "Custom"
        @unknown default: return "Unknown"
        }
    }
}

private final class DiffPlotWindowDelegate: NSObject, NSWindowDelegate {
    let onClose: () -> Void
    init(onClose: @escaping () -> Void) { self.onClose = onClose }
    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

/// Handles controls where device may report min > max (e.g. signed: 65472 = -64).
private func effectiveRange(control: UVCControl) -> (lo: Double, hi: Double, useSigned: Bool) {
    let rawLo = control.min
    let rawHi = control.max
    if rawLo > rawHi {
        // Likely signed 16-bit: e.g. min=65472 (-64), max=64
        let lo = Double(Int16(bitPattern: rawLo))
        let hi = Double(Int16(bitPattern: rawHi))
        return (min(lo, hi), max(lo, hi), true)
    }
    return (Double(rawLo), Double(rawHi), false)
}

@ViewBuilder
private func uvSliderRow(
    label: String,
    control: UVCControl,
    setter: @escaping (UInt16) -> Void,
    onChange: @escaping () -> Void,
    useLogScale: Bool = false
) -> some View {
    if control.supported {
        let range = effectiveRange(control: control)
        if range.lo <= range.hi {
            let step: Double = range.hi - range.lo > 500 ? max(1, (range.hi - range.lo) / 200) : 1

            if useLogScale && range.lo > 0 && range.hi > range.lo {
                let logLo = log(max(range.lo, 1))
                let logHi = log(range.hi)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(label + ":")
                            .font(.caption)
                        Spacer()
                        Text("\(control.value) (\(Int(range.lo))–\(Int(range.hi)))")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: {
                                let v = max(Double(control.value), 1)
                                return (log(v) - logLo) / (logHi - logLo)
                            },
                            set: { frac in
                                let v = exp(logLo + frac * (logHi - logLo))
                                setter(UInt16(min(max(v.rounded(), range.lo), range.hi)))
                                onChange()
                            }
                        ),
                        in: 0...1,
                        step: 0.01
                    )
                }
            } else {
                let displayValue: Int = range.useSigned
                    ? Int(Int16(bitPattern: control.value))
                    : Int(control.value)
                let displayMin = range.useSigned ? Int(Int16(bitPattern: control.min)) : Int(control.min)
                let displayMax = range.useSigned ? Int(Int16(bitPattern: control.max)) : Int(control.max)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(label + ":")
                            .font(.caption)
                        Spacer()
                        Text("\(displayValue) (\(displayMin)–\(displayMax))")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: {
                                let v = range.useSigned ? Double(Int16(bitPattern: control.value)) : Double(control.value)
                                return Double(min(max(Int(v), Int(range.lo)), Int(range.hi)))
                            },
                            set: { val in
                                let raw = range.useSigned
                                    ? UInt16(bitPattern: Int16(val.rounded()))
                                    : UInt16(val.rounded())
                                setter(raw)
                                onChange()
                            }
                        ),
                        in: range.lo...range.hi,
                        step: step
                    )
                }
            }
        }
    }
}

struct UVControlPanel: View {
    @ObservedObject var uvc: UVCController
    @ObservedObject var camera: CameraManager
    let onConnect: () -> Void
    let onDisconnect: () -> Void
    let onSettingChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("UVC Controls")
                .font(.headline)

            if !uvc.isConnected {
                Button("Enable UVC") {
                    onConnect()
                }
                .disabled(camera.isRecording)
                .help("Connect for manual exposure, gain, and other UVC controls")
            }

            if let err = uvc.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }

            if uvc.isConnected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        uvSliderRow(label: "Exposure", control: uvc.exposure, setter: uvc.setExposure, onChange: onSettingChanged, useLogScale: true)
                        uvSliderRow(label: "Gain", control: uvc.gain, setter: uvc.setGain, onChange: onSettingChanged)
                        uvSliderRow(label: "Brightness", control: uvc.brightness, setter: uvc.setBrightness, onChange: onSettingChanged)
                        uvSliderRow(label: "Contrast", control: uvc.contrast, setter: uvc.setContrast, onChange: onSettingChanged)
                        uvSliderRow(label: "Saturation", control: uvc.saturation, setter: uvc.setSaturation, onChange: onSettingChanged)
                        uvSliderRow(label: "Sharpness", control: uvc.sharpness, setter: uvc.setSharpness, onChange: onSettingChanged)
                        uvSliderRow(label: "White balance", control: uvc.whiteBalance, setter: uvc.setWhiteBalance, onChange: onSettingChanged)
                        uvSliderRow(label: "Backlight comp", control: uvc.backlightComp, setter: uvc.setBacklightComp, onChange: onSettingChanged)
                        uvSliderRow(label: "AE mode", control: uvc.aeMode, setter: uvc.setAEMode, onChange: onSettingChanged)
                    }
                }
                .frame(maxHeight: .infinity)

                Button("Restore defaults") {
                    uvc.restoreDefaults()
                    onSettingChanged()
                }
                .help("Reset UVC controls to default values")

                Button("Disable UVC") {
                    onDisconnect()
                }
                .help("Release UVC and resume preview controls")
            } else {
                Spacer()
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

// Key codes: Space=49, Tab=48, Left=123, Right=124, i=34, o=31, l=37
private struct AppKeyMonitor: NSViewRepresentable {
    let selectedTab: Int
    let seekModifier: Int
    let onTabSwitchCameraPlayer: () -> Void
    let onSpaceCamera: () -> Void
    let onSpacePlayer: () -> Void
    let onPlayerLeftDown: (Int) -> Void
    let onPlayerRightDown: (Int) -> Void
    let onPlayerSetIn: () -> Void
    let onPlayerSetOut: () -> Void
    let onPlayerCycleLoop: () -> Void
    let onTestLeftDown: (Int) -> Void
    let onTestRightDown: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = AppKeyMonitorView()
        view.selectedTab = selectedTab
        view.seekModifier = seekModifier
        view.onTabSwitchCameraPlayer = onTabSwitchCameraPlayer
        view.onSpaceCamera = onSpaceCamera
        view.onSpacePlayer = onSpacePlayer
        view.onPlayerLeftDown = onPlayerLeftDown
        view.onPlayerRightDown = onPlayerRightDown
        view.onPlayerSetIn = onPlayerSetIn
        view.onPlayerSetOut = onPlayerSetOut
        view.onPlayerCycleLoop = onPlayerCycleLoop
        view.onTestLeftDown = onTestLeftDown
        view.onTestRightDown = onTestRightDown
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? AppKeyMonitorView else { return }
        view.selectedTab = selectedTab
        view.seekModifier = seekModifier
        view.onTabSwitchCameraPlayer = onTabSwitchCameraPlayer
        view.onSpaceCamera = onSpaceCamera
        view.onSpacePlayer = onSpacePlayer
        view.onPlayerLeftDown = onPlayerLeftDown
        view.onPlayerRightDown = onPlayerRightDown
        view.onPlayerSetIn = onPlayerSetIn
        view.onPlayerSetOut = onPlayerSetOut
        view.onPlayerCycleLoop = onPlayerCycleLoop
        view.onTestLeftDown = onTestLeftDown
        view.onTestRightDown = onTestRightDown
    }
}

private class AppKeyMonitorView: NSView {
    var selectedTab: Int = 0
    var seekModifier: Int = 10
    var onTabSwitchCameraPlayer: (() -> Void)?
    var onSpaceCamera: (() -> Void)?
    var onSpacePlayer: (() -> Void)?
    var onPlayerLeftDown: ((Int) -> Void)?
    var onPlayerRightDown: ((Int) -> Void)?
    var onPlayerSetIn: (() -> Void)?
    var onPlayerSetOut: (() -> Void)?
    var onPlayerCycleLoop: (() -> Void)?
    var onTestLeftDown: ((Int) -> Void)?
    var onTestRightDown: ((Int) -> Void)?
    private var keyMonitor: Any?
    private var scrubTimer: Timer?
    private var scrubDirection: Int = 0  // -1 left, 1 right, 0 none

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyMonitor.map { NSEvent.removeMonitor($0) }
        keyMonitor = nil
        scrubTimer?.invalidate()
        scrubTimer = nil
        guard window != nil else { return }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 48:  // Tab – switch between Camera and Player (skip if focus is in a text field)
                if event.type == .keyDown, !event.isARepeat {
                    let firstResponder = NSApp.keyWindow?.firstResponder
                    if !(firstResponder is NSTextView) {
                        DispatchQueue.main.async { self.onTabSwitchCameraPlayer?() }
                        return nil
                    }
                }
                return event
            case 49:  // Space – act only on keyUp to avoid double-toggle; consume keyDown too to prevent system beep
                guard event.type == .keyUp, !event.isARepeat else {
                    return (selectedTab == 0 || selectedTab == 1) ? nil : event
                }
                NSApp.keyWindow?.makeFirstResponder(nil)
                if selectedTab == 0 {
                    DispatchQueue.main.async { self.onSpaceCamera?() }
                } else if selectedTab == 1 {
                    DispatchQueue.main.async { self.onSpacePlayer?() }
                } else {
                    return event
                }
                return nil
            case 123:  // Left
                if event.type == .keyDown {
                    let stepCount = event.modifierFlags.contains(.shift)
                        ? min(max(seekModifier, seekModifierRange.lowerBound), seekModifierRange.upperBound) : 1
                    if selectedTab == 2 {
                        if event.isARepeat { startScrub(direction: -1, testMode: true, fast: stepCount > 1) }
                        else { stopScrub(); DispatchQueue.main.async { self.onTestLeftDown?(stepCount) } }
                        return nil
                    }
                    if event.isARepeat { startScrub(direction: -1, testMode: false, fast: stepCount > 1) }
                    else { stopScrub(); DispatchQueue.main.async { self.onPlayerLeftDown?(stepCount) } }
                } else { stopScrub() }
                return (selectedTab == 1 || selectedTab == 2) ? nil : event
            case 124:  // Right
                if event.type == .keyDown {
                    let stepCount = event.modifierFlags.contains(.shift)
                        ? min(max(seekModifier, seekModifierRange.lowerBound), seekModifierRange.upperBound) : 1
                    if selectedTab == 2 {
                        if event.isARepeat { startScrub(direction: 1, testMode: true, fast: stepCount > 1) }
                        else { stopScrub(); DispatchQueue.main.async { self.onTestRightDown?(stepCount) } }
                        return nil
                    }
                    if event.isARepeat { startScrub(direction: 1, testMode: false, fast: stepCount > 1) }
                    else { stopScrub(); DispatchQueue.main.async { self.onPlayerRightDown?(stepCount) } }
                } else { stopScrub() }
                return (selectedTab == 1 || selectedTab == 2) ? nil : event
            case 34:  // i
                if event.type == .keyDown, selectedTab == 1 {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    DispatchQueue.main.async { self.onPlayerSetIn?() }
                    return nil
                }
                return event
            case 31:  // o
                if event.type == .keyDown, selectedTab == 1 {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    DispatchQueue.main.async { self.onPlayerSetOut?() }
                    return nil
                }
                return event
            case 37:  // l
                if event.type == .keyDown, selectedTab == 1 {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    DispatchQueue.main.async { self.onPlayerCycleLoop?() }
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private var scrubTestMode = false
    private var scrubFast = false

    private func startScrub(direction: Int, testMode: Bool = false, fast: Bool = false) {
        guard scrubDirection != direction || scrubTestMode != testMode || scrubFast != fast else { return }
        stopScrub()
        scrubDirection = direction
        scrubTestMode = testMode
        scrubFast = fast
        let stepCount = fast ? min(max(seekModifier, seekModifierRange.lowerBound), seekModifierRange.upperBound) : 1
        scrubTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.scrubTestMode {
                    if self.scrubDirection == -1 { self.onTestLeftDown?(stepCount) }
                    else if self.scrubDirection == 1 { self.onTestRightDown?(stepCount) }
                } else {
                    if self.scrubDirection == -1 { self.onPlayerLeftDown?(stepCount) }
                    else if self.scrubDirection == 1 { self.onPlayerRightDown?(stepCount) }
                }
            }
        }
        RunLoop.main.add(scrubTimer!, forMode: .common)
    }

    private func stopScrub() {
        scrubTimer?.invalidate()
        scrubTimer = nil
        scrubDirection = 0
    }

    deinit {
        keyMonitor.map { NSEvent.removeMonitor($0) }
        scrubTimer?.invalidate()
    }
}
