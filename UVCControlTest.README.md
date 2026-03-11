# UVC Control Test

A test script to verify whether we can control camera settings (exposure, gain, etc.) via the UVC (USB Video Class) protocol on macOS, bypassing AVFoundation's limitations.

## Prerequisites

- **libusb**: `brew install libusb`
- **Close apps using the camera** (HighSpeedWebCam, FaceTime, Zoom, etc.) before running

## Build

```bash
./build-uvc-test.sh
```

Or manually:

```bash
clang UVCControlTest.c -o UVCControlTest -I/opt/homebrew/include -L/opt/homebrew/lib -lusb-1.0
```

## Run

```bash
./UVCControlTest
```

**macOS USB access:** Direct USB access typically requires root or an entitlement. If you get `LIBUSB_ERROR_ACCESS`:

```bash
sudo ./UVCControlTest
```

## What it tests

1. Finds the Global Shutter camera (VID 0x32E4, PID 0x9281)
2. Claims the Video Control interface
3. Probes UVC controls:
   - Exposure (absolute)
   - AE (auto-exposure) mode
   - Gain, brightness, contrast, white balance
4. Tries different wIndex formats (interface-only and entity|interface) since UVC layouts vary

## Interpreting results

- **Controls printed**: UVC control works; we can add it to the app
- **All probes fail**: Camera may use a different UVC layout; would need descriptor parsing
- **LIBUSB_ERROR_ACCESS**: Run with `sudo` or add USB entitlement to a signed app
- **LIBUSB_ERROR_BUSY**: Another app has the camera; close it first

## Different camera

If you use a different UVC camera, edit `TARGET_VID` and `TARGET_PID` in `UVCControlTest.c`. Find IDs with:

```bash
ioreg -p IOUSB -l | grep -E 'idVendor|idProduct'
```
