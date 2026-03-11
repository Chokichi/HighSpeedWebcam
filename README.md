# High Speed WebCam

A macOS app for recording and playing back high-speed video from USB cameras (e.g. Global Shutter Camera) at full resolution and frame rate.

## Features

### Camera Tab
- **All format support** — Record at every resolution/fps combination your camera offers (e.g. 160×120 @ 640 fps up to 1280×800 @ 120 fps)
- **Recording formats** — H.264 (direct), ProRes (larger files, fewer drops), or ProRes → H.264 (capture ProRes, transcode on save)
- **Live preview** — See the camera feed before and during recording
- **Frame/drop stats** — Real-time display of frames written and estimated drops (including encoder backpressure)
- **UVC controls** — Manual exposure, gain, brightness, contrast, etc. on compatible cameras
- **Recording delay** — Optional countdown before recording starts
- **Smart file names** — e.g. `HighSpeed_120p_640fps_260311-1430.mov` (resolution, fps, date-time)

### Player Tab
- **Playback** — Open and play MOV/MP4 files with frame-accurate stepping
- **Playback speed** — Choose 12, 24, 30, 60, or 120 fps for slow-motion playback
- **Clip export** — Set in/out points and export clips at your choice of frame rate
- **Loop modes** — No loop, loop full video, or loop in–out range
- **Drop stats** — When viewing recordings from this app, shows expected fps and dropped frame count from metadata

### Keyboard Shortcuts
- **Space** — Start/stop recording (Camera) or play/pause (Player)
- **← / →** — Step one frame back/forward (Player)
- **i / o** — Set in/out point (Player)
- **l** — Cycle loop mode (Player)

## Requirements

- macOS 13 or later
- UVC-compatible high-speed camera (e.g. Global Shutter Camera)

## Building & Running

```bash
./build-app.sh
```

This script will:
1. Quit High Speed WebCam if it's already running
2. Build the release binary
3. Create the app bundle
4. Launch the app

On first launch, grant camera access when prompted.

### Development

```bash
swift run
```

## Usage

### Recording
1. Open the **Camera** tab
2. Select your camera and format (e.g. "160×120 @ 640 fps")
3. Choose **Record as**: H.264, ProRes, or ProRes → H.264
4. Optionally set a recording delay (seconds)
5. Click **Start Recording** (or press Space)
6. Click **Stop Recording** when done — the file opens in Finder

Recordings are saved to `~/Movies/` (or your chosen folder). Filenames include resolution, fps, and timestamp, e.g. `HighSpeed_120p_640fps_260311-1430.mov`.

### Playback & Export
1. Open the **Player** tab
2. Click **Open Video…** or select a file from the sidebar
3. Use the playback controls or step frame by frame
4. Set in/out points with **Set In** (i) and **Set Out** (o) to define a clip
5. Choose **Export clip at:** frame rate and click **Export Clip…**

## Recording Format Tips

- **H.264** — Smallest files; may drop frames at very high fps (e.g. 640 fps)
- **ProRes** — Larger files; typically fewer drops; good for short bursts
- **ProRes → H.264** — Best of both: fast ProRes capture, then H.264 output on save (adds a short transcode delay when stopping)

For fewer dropped frames, connect the camera directly to your Mac (avoid USB hubs).

## Troubleshooting

- **No formats shown** — Ensure the camera is connected and grant camera access in System Settings → Privacy & Security → Camera
- **Dropped frames** — Try ProRes or ProRes → H.264; connect the camera directly; use a lower resolution
- **Preview is black** — Wait a moment for the session to start, or reselect the format
