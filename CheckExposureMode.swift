switch device.exposureMode {
case .locked:
    print("exposureMode: locked")
case .continuousAutoExposure:
    print("exposureMode: continuousAutoExposure")
case .custom:
    print("exposureMode: custom")
@unknown default:
    print("exposureMode: unknown")
}