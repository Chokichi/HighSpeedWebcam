#!/bin/bash
set -e
cd "$(dirname "$0")"

if pgrep -x HighSpeedWebCam > /dev/null 2>&1; then
    echo "Quitting High Speed WebCam..."
    osascript -e 'tell application "High Speed WebCam" to quit' 2>/dev/null || killall HighSpeedWebCam 2>/dev/null || true
    sleep 1
fi

echo "Building..."
swift build -c release

echo "Creating app bundle..."
rm -rf HighSpeedWebCam.app
mkdir -p HighSpeedWebCam.app/Contents/MacOS
mkdir -p HighSpeedWebCam.app/Contents/Resources

cp .build/release/HighSpeedWebCam HighSpeedWebCam.app/Contents/MacOS/

cat > HighSpeedWebCam.app/Contents/Info.plist << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>HighSpeedWebCam</string>
    <key>CFBundleIdentifier</key>
    <string>com.highspeedwebcam.app</string>
    <key>CFBundleName</key>
    <string>High Speed WebCam</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>NSCameraUsageDescription</key>
    <string>High Speed WebCam needs camera access to capture and record high-frame-rate video from your Global Shutter camera.</string>
</dict>
</plist>
EOF

echo "Launching..."
open HighSpeedWebCam.app
