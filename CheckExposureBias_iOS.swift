// CheckExposureBias_iOS.swift
//
// Use this in an iPad app (or Mac Catalyst target) to test setExposureTargetBias
// and related exposure APIs with your Global Shutter Webcam.
//
// Add to an iOS target, call probeExposureAPIs() from a button or on appear.
// Connect the camera via USB-C before running.
//
// APIs tested: minExposureTargetBias, maxExposureTargetBias, setExposureTargetBias,
// setExposureModeCustom (duration/ISO), exposureDuration, iso
// (All are API_UNAVAILABLE on macOS, available on iOS/iPadOS/macCatalyst)
//

import AVFoundation

func probeExposureAPIs() {
    print("=== AVFoundation Exposure API (iOS/iPadOS) ===\n")

    let devices = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.external, .builtInWideAngleCamera],
        mediaType: .video,
        position: .unspecified
    ).devices

    for device in devices {
        let isGlobalShutter = device.modelID.contains("VendorID_13028") && device.modelID.contains("ProductID_37505")
        print("Device: \(device.localizedName)\(isGlobalShutter ? " [Global Shutter Webcam]" : "")")
        print("  Model ID: \(device.modelID)")
        print("")

        print("  Exposure modes:")
        print("    .locked:                 \(device.isExposureModeSupported(.locked))")
        print("    .continuousAutoExposure: \(device.isExposureModeSupported(.continuousAutoExposure))")
        print("    .custom:                 \(device.isExposureModeSupported(.custom))")
        print("")

        print("  setExposureTargetBias:")
        print("    minExposureTargetBias:   \(device.minExposureTargetBias)")
        print("    maxExposureTargetBias:   \(device.maxExposureTargetBias)")
        let biasRange = device.maxExposureTargetBias - device.minExposureTargetBias
        print("    → \(biasRange != 0 ? "EXPOSED (usable)" : "zero range/fixed")")
        print("")

        if device.isExposureModeSupported(.custom), let format = device.formats.first {
            print("  setExposureModeCustom (duration + ISO):")
            print("    minExposureDuration:  \(format.minExposureDuration.seconds) s")
            print("    maxExposureDuration:  \(format.maxExposureDuration.seconds) s")
            print("    minISO:               \(format.minISO)")
            print("    maxISO:               \(format.maxISO)")
        } else {
            print("  setExposureModeCustom: not supported")
        }
        print("")

        print("  Current state:")
        print("    exposureMode:   \(device.exposureMode.rawValue)")
        print("    exposureDuration: \(device.exposureDuration.seconds) s")
        print("    iso:            \(device.iso)")
        print("")
        print("---")
    }
}
