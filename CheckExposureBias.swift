#!/usr/bin/env swift
// Run with: swift CheckExposureBias.swift
//
// NOTE: setExposureTargetBias, minExposureTargetBias, maxExposureTargetBias,
// setExposureModeCustom (duration/ISO), and exposureDuration/iso are
// API_UNAVAILABLE(macos) — they exist only on iOS and macCatalyst.
// This script reports what macOS *does* expose. To test the full exposure
// API with your Global Shutter Webcam, run CheckExposureBias_iOS.swift
// in an iPad app (or Mac Catalyst build) with the camera connected.
//
import AVFoundation

print("=== AVFoundation Exposure API Support (macOS) ===\n")
print("Connect your Global Shutter Webcam before running.\n")

let devices = AVCaptureDevice.DiscoverySession(
    deviceTypes: [.external, .builtInWideAngleCamera],
    mediaType: .video,
    position: .unspecified
).devices

if devices.isEmpty {
    print("No video capture devices found.")
    exit(1)
}

for device in devices {
    let isGlobalShutter = device.modelID.contains("VendorID_13028") && device.modelID.contains("ProductID_37505")
    print("Device: \(device.localizedName)\(isGlobalShutter ? " [Global Shutter Webcam]" : "")")
    print("  Model ID: \(device.modelID)")
    print("")

    print("  Exposure modes (macOS):")
    print("    .locked:                 \(device.isExposureModeSupported(.locked))")
    print("    .autoExpose:             \(device.isExposureModeSupported(.autoExpose))")
    print("    .continuousAutoExposure: \(device.isExposureModeSupported(.continuousAutoExposure))")
    print("    .custom:                 \(device.isExposureModeSupported(.custom))")
    print("")

    print("  ⚠️  setExposureTargetBias, min/maxExposureTargetBias, setExposureModeCustom,")
    print("      exposureDuration, iso: UNAVAILABLE ON MACOS (iOS/iPadOS only)")
    print("")
    print("  To test these on iPad: use CheckExposureBias_iOS.swift in an iPad app.")
    print("")

    print("---")
}
