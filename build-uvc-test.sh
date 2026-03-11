#!/bin/bash
# Build UVC control test. Requires libusb: brew install libusb
set -e
cd "$(dirname "$0")"
LIBUSB_PREFIX="/opt/homebrew"
if [[ ! -d "$LIBUSB_PREFIX" ]]; then
  LIBUSB_PREFIX="/usr/local"
fi
echo "Using libusb from $LIBUSB_PREFIX"
clang UVCControlTest.c -o UVCControlTest \
  -I"$LIBUSB_PREFIX/include" \
  -L"$LIBUSB_PREFIX/lib" \
  -lusb-1.0
echo "Built UVCControlTest successfully."
echo "Run with: ./UVCControlTest"
echo "(Close HighSpeedWebCam and other camera apps first)"
