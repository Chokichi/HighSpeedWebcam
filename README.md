# High Speed WebCam

A macOS app for recording video from high-speed USB cameras (like the Global Shutter Camera) at their full range of resolutions and frame rates.

## Features

- **All format support**: Record at every resolution/fps combination your camera offers
- **640 fps at 160×120**: Full support for the highest frame rate mode
- **Format picker**: Switch between resolutions (160×120 up to 1280×800) and frame rates (10–640 fps)
- **Live preview**: See the camera feed before and during recording
- **Recordings saved to Movies folder**: Files open in Finder when recording stops

## Requirements

- macOS 13 or later
- Global Shutter Camera (or compatible UVC high-speed camera)

## Building & Running

### Option 1: Swift Package Manager (development)

```bash
swift run
```

### Option 2: App Bundle (recommended)

```bash
chmod +x build-app.sh
./build-app.sh
open HighSpeedWebCam.app
```

The app bundle includes the camera usage permission prompt. On first launch, grant camera access when prompted.

## Usage

1. Launch the app
2. Select **Global Shutter Camera** from the Camera menu (or your high-speed camera)
3. Choose a format from the Format menu (e.g., "160×120 @ 640 fps (420v)")
4. Click **Start Recording** to begin
5. Click **Stop Recording** when done — the file will open in Finder

Recordings are saved to `~/Movies/` with filenames like `HighSpeed 2025-03-10 14-30-00.mov`.

## Available Formats (Global Shutter Camera)

| Resolution | Frame Rate | Pixel Format |
|------------|------------|--------------|
| 160×120    | 640 fps    | 420v         |
| 160×120    | 420 fps    | yuvs         |
| 320×240    | 420 fps    | 420v         |
| 320×240    | 120 fps    | yuvs         |
| 640×400    | 210 fps    | 420v         |
| 640×480    | 210 fps    | 420v         |
| 800×600    | 120 fps    | 420v         |
| 1024×768   | 120 fps    | 420v         |
| 1280×720   | 120 fps    | 420v         |
| 1280×800   | 120 fps    | 420v         |
| ... and more |

## Troubleshooting

- **No formats shown**: Ensure the camera is connected and grant camera access in System Settings → Privacy & Security → Camera
- **Recording fails**: Try a lower resolution/fps combination — very high frame rates need fast storage
- **Preview is black**: The session may still be starting; wait a moment or reselect the format
