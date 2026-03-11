import Foundation
import IOKitUVC

/// One UVC control: value and min/max from device.
struct UVCControl: Equatable {
    var value: UInt16
    var min: UInt16
    var max: UInt16
    var supported: Bool

    static let unsupported = UVCControl(value: 0, min: 0, max: 255, supported: false)
}

/// UVC control for cameras that support it (e.g. Global Shutter). Uses IOKit only.
final class UVCController: ObservableObject {
    @Published var exposure = UVCControl.unsupported
    @Published var gain = UVCControl.unsupported
    @Published var brightness = UVCControl.unsupported
    @Published var contrast = UVCControl.unsupported
    @Published var saturation = UVCControl.unsupported
    @Published var sharpness = UVCControl.unsupported
    @Published var whiteBalance = UVCControl.unsupported
    @Published var backlightComp = UVCControl.unsupported
    @Published var aeMode = UVCControl.unsupported

    @Published var isConnected = false
    @Published var errorMessage: String?

    private var iokitRef: UnsafeMutableRawPointer?

    static let globalShutterVID: UInt16 = 0x32E4
    static let globalShutterPID: UInt16 = 0x9281

    static func isUVCControllable(modelID: String) -> Bool {
        modelID.contains("VendorID_13028") && modelID.contains("ProductID_37505")
    }

    func connect() -> Bool {
        disconnect()
        return connectIOKit()
    }

    func disconnect() {
        if let ref = iokitRef {
            IOKitUVCClose(ref)
            iokitRef = nil
        }
        isConnected = false
        resetControls()
    }

    func refresh() -> Bool {
        guard let ref = iokitRef else { return false }
        let ok = refreshOne(ref)
        if ok { errorMessage = nil }
        return ok
    }

    /// Restore controls to sensible defaults (mid-range or typical values).
    func restoreDefaults() {
        guard let ref = iokitRef else { return }
        func setIfSupported(_ control: inout UVCControl, defaultVal: UInt16, setter: (UnsafeMutableRawPointer, UInt16) -> Int32) {
            guard control.supported else { return }
            let lo = min(control.min, control.max)
            let hi = max(control.min, control.max)
            let val: UInt16 = control.min > control.max
                ? (defaultVal == 128 ? 0 : defaultVal)  // Signed range: 0 = center
                : min(max(defaultVal, lo), hi)
            if setter(ref, val) == 0 {
                control = UVCControl(value: val, min: control.min, max: control.max, supported: true)
            }
        }
        setIfSupported(&exposure, defaultVal: 1000) { IOKitUVCSetExposure($0, $1) }
        let gainMid = gain.supported ? (UInt32(min(gain.min, gain.max)) + UInt32(max(gain.min, gain.max))) / 2 : 0
        setIfSupported(&gain, defaultVal: UInt16(gainMid)) { IOKitUVCSetGain($0, $1) }
        setIfSupported(&brightness, defaultVal: 128) { IOKitUVCSetBrightness($0, $1) }
        setIfSupported(&contrast, defaultVal: 128) { IOKitUVCSetContrast($0, $1) }
        setIfSupported(&saturation, defaultVal: 128) { IOKitUVCSetSaturation($0, $1) }
        setIfSupported(&sharpness, defaultVal: 128) { IOKitUVCSetSharpness($0, $1) }
        let wbMid = whiteBalance.supported ? (UInt32(min(whiteBalance.min, whiteBalance.max)) + UInt32(max(whiteBalance.min, whiteBalance.max))) / 2 : 0
        setIfSupported(&whiteBalance, defaultVal: UInt16(wbMid)) { IOKitUVCSetWhiteBalance($0, $1) }
        setIfSupported(&backlightComp, defaultVal: 0) { IOKitUVCSetBacklightComp($0, $1) }
        setIfSupported(&aeMode, defaultVal: 1) { IOKitUVCSetAEMode($0, $1) }
    }

    func setExposure(_ val: UInt16) {
        guard exposure.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: exposure)
        if IOKitUVCSetExposure(ref, clamped) == 0 {
            exposure = UVCControl(value: clamped, min: exposure.min, max: exposure.max, supported: true)
        }
    }
    func setGain(_ val: UInt16) {
        guard gain.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: gain)
        if IOKitUVCSetGain(ref, clamped) == 0 {
            gain = UVCControl(value: clamped, min: gain.min, max: gain.max, supported: true)
        }
    }
    func setBrightness(_ val: UInt16) {
        guard brightness.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: brightness)
        if IOKitUVCSetBrightness(ref, clamped) == 0 {
            brightness = UVCControl(value: clamped, min: brightness.min, max: brightness.max, supported: true)
        }
    }
    func setContrast(_ val: UInt16) {
        guard contrast.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: contrast)
        if IOKitUVCSetContrast(ref, clamped) == 0 {
            contrast = UVCControl(value: clamped, min: contrast.min, max: contrast.max, supported: true)
        }
    }
    func setSaturation(_ val: UInt16) {
        guard saturation.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: saturation)
        if IOKitUVCSetSaturation(ref, clamped) == 0 {
            saturation = UVCControl(value: clamped, min: saturation.min, max: saturation.max, supported: true)
        }
    }
    func setSharpness(_ val: UInt16) {
        guard sharpness.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: sharpness)
        if IOKitUVCSetSharpness(ref, clamped) == 0 {
            sharpness = UVCControl(value: clamped, min: sharpness.min, max: sharpness.max, supported: true)
        }
    }
    func setWhiteBalance(_ val: UInt16) {
        guard whiteBalance.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: whiteBalance)
        if IOKitUVCSetWhiteBalance(ref, clamped) == 0 {
            whiteBalance = UVCControl(value: clamped, min: whiteBalance.min, max: whiteBalance.max, supported: true)
        }
    }
    func setBacklightComp(_ val: UInt16) {
        guard backlightComp.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: backlightComp)
        if IOKitUVCSetBacklightComp(ref, clamped) == 0 {
            backlightComp = UVCControl(value: clamped, min: backlightComp.min, max: backlightComp.max, supported: true)
        }
    }
    func setAEMode(_ val: UInt16) {
        guard aeMode.supported, let ref = iokitRef else { return }
        let clamped = clampToRange(val, control: aeMode)
        if IOKitUVCSetAEMode(ref, clamped) == 0 {
            aeMode = UVCControl(value: clamped, min: aeMode.min, max: aeMode.max, supported: true)
        }
    }

    /// Clamp value to valid range. When min > max (signed semantics), pass through —
    /// the UI sends values already in the signed range (e.g. 0 for center, 65472 for -64).
    private func clampToRange(_ val: UInt16, control: UVCControl) -> UInt16 {
        if control.min > control.max {
            return val  // Signed range: UI validates, don't clamp with swapped lo/hi
        }
        let lo = control.min
        let hi = control.max
        return min(max(val, lo), hi)
    }

    private func resetControls() {
        exposure = .unsupported
        gain = .unsupported
        brightness = .unsupported
        contrast = .unsupported
        saturation = .unsupported
        sharpness = .unsupported
        whiteBalance = .unsupported
        backlightComp = .unsupported
        aeMode = .unsupported
    }

    private func refreshOne(_ ref: UnsafeMutableRawPointer) -> Bool {
        var mn: UInt16 = 0, mx: UInt16 = 0, cur: UInt16 = 0
        if IOKitUVCGetExposure(ref, &mn, &mx, &cur) == 0 { exposure = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetGain(ref, &mn, &mx, &cur) == 0 { gain = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetBrightness(ref, &mn, &mx, &cur) == 0 { brightness = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetContrast(ref, &mn, &mx, &cur) == 0 { contrast = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetSaturation(ref, &mn, &mx, &cur) == 0 { saturation = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetSharpness(ref, &mn, &mx, &cur) == 0 { sharpness = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetWhiteBalance(ref, &mn, &mx, &cur) == 0 { whiteBalance = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetBacklightComp(ref, &mn, &mx, &cur) == 0 { backlightComp = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        if IOKitUVCGetAEMode(ref, &mn, &mx, &cur) == 0 { aeMode = UVCControl(value: cur, min: mn, max: mx, supported: true) }
        return true
    }

    private func connectIOKit() -> Bool {
        guard let ref = IOKitUVCOpen(Self.globalShutterVID, Self.globalShutterPID) else {
            errorMessage = String(cString: IOKitUVCGetLastError())
            return false
        }
        iokitRef = ref
        errorMessage = nil
        _ = refresh()
        isConnected = true
        return true
    }

    deinit {
        disconnect()
    }
}
