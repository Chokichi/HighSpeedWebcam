/*
 * UVC Control Test - Test script to see if we can control camera settings
 * via UVC/IOKit (libusb) on macOS.
 *
 * Prerequisites: libusb (brew install libusb)
 * Build: clang UVCControlTest.c -o UVCControlTest -I/opt/homebrew/include -L/opt/homebrew/lib -lusb-1.0
 * Run: ./UVCControlTest
 *
 * Note: Close any app using the camera (e.g. HighSpeedWebCam) before running,
 *       or you may get "Device busy" / LIBUSB_ERROR_BUSY.
 *
 * Global Shutter camera: VID 0x32E4 (13028), PID 0x9281 (37505)
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libusb-1.0/libusb.h>

/* UVC Video Class request types */
#define UVC_RC_GET_CUR  0x81
#define UVC_RC_GET_MIN  0x82
#define UVC_RC_GET_MAX  0x83
#define UVC_RC_SET_CUR  0x01
#define UVC_REQ_TYPE_IN  0xA1  /* Class, Interface, Device-to-Host */
#define UVC_REQ_TYPE_OUT 0x21  /* Class, Interface, Host-to-Device */

/* UVC Control Selectors (from USB Video Class spec) */
/* Camera Terminal (CT) - Input Terminal */
#define CT_EXPOSURE_TIME_ABSOLUTE_CONTROL 0x04
#define CT_AE_MODE_CONTROL                 0x02
/* Processing Unit (PU) */
#define PU_BACKLIGHT_COMPENSATION_CONTROL  0x01
#define PU_BRIGHTNESS_CONTROL              0x02
#define PU_CONTRAST_CONTROL                0x03
#define PU_GAIN_CONTROL                    0x04
#define PU_WHITE_BALANCE_TEMPERATURE_CONTROL 0x0A

/* Target VID/PID - Global Shutter from ListCameraFormats "UVC Camera VendorID_13028 ProductID_37505" */
#define TARGET_VID 0x32E4  /* 13028 */
#define TARGET_PID 0x9281  /* 37505 */

static int uvc_get_control(libusb_device_handle *devh, uint8_t iface,
                          uint8_t cs, uint8_t request, uint16_t *out_val) {
    uint8_t buf[4] = {0};
    int r = libusb_control_transfer(devh,
        UVC_REQ_TYPE_IN,
        request,
        (uint16_t)(cs << 8),
        iface,
        buf, sizeof(buf), 1000);
    if (r >= 2) {
        *out_val = buf[0] | (buf[1] << 8);
        return 0;
    }
    return r;
}

/* Try wIndex = interface only */
static void try_control(libusb_device_handle *devh, uint16_t wIndex,
                       uint8_t cs, const char *name) {
    uint8_t buf[4] = {0};
    int r = libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_MIN,
        (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
    if (r >= 2) {
        uint16_t min_v = buf[0] | (buf[1] << 8);
        libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_MAX,
            (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
        uint16_t max_v = buf[0] | (buf[1] << 8);
        libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_CUR,
            (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
        uint16_t cur_v = buf[0] | (buf[1] << 8);
        printf("  %s: min=%u max=%u current=%u (wIndex=0x%04X)\n", name, min_v, max_v, cur_v, wIndex);
    }
}

/* Try wIndex = (entityID << 8) | interface - some cameras use this */
static void try_control_entity(libusb_device_handle *devh, uint8_t iface,
                              uint8_t entity, uint8_t cs, const char *name) {
    uint16_t wIndex = (entity << 8) | iface;
    uint8_t buf[4] = {0};
    int r = libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_MIN,
        (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
    if (r >= 2) {
        uint16_t min_v = buf[0] | (buf[1] << 8);
        uint16_t max_v = 0, cur_v = 0;
        libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_MAX,
            (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
        max_v = buf[0] | (buf[1] << 8);
        libusb_control_transfer(devh, UVC_REQ_TYPE_IN, UVC_RC_GET_CUR,
            (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
        cur_v = buf[0] | (buf[1] << 8);
        printf("  %s (entity=%u): min=%u max=%u current=%u\n", name, entity, min_v, max_v, cur_v);
    }
}

int main(void) {
    libusb_device **devs;
    libusb_device_handle *devh = NULL;
    ssize_t cnt;
    int r, i, found = 0;

    r = libusb_init(NULL);
    if (r < 0) {
        fprintf(stderr, "libusb_init failed: %s\n", libusb_error_name(r));
        return 1;
    }
    libusb_set_option(NULL, LIBUSB_OPTION_LOG_LEVEL, LIBUSB_LOG_LEVEL_WARNING);

    cnt = libusb_get_device_list(NULL, &devs);
    if (cnt < 0) {
        fprintf(stderr, "libusb_get_device_list failed\n");
        libusb_exit(NULL);
        return 1;
    }

    printf("=== UVC Control Test ===\n\n");
    printf("Looking for Global Shutter camera (VID=0x%04X PID=0x%04X)\n", TARGET_VID, TARGET_PID);
    printf("(Close HighSpeedWebCam and other camera apps first)\n\n");

    for (i = 0; i < cnt; i++) {
        libusb_device *dev = devs[i];
        struct libusb_device_descriptor desc;
        r = libusb_get_device_descriptor(dev, &desc);
        if (r < 0) continue;
        if (desc.idVendor != TARGET_VID || desc.idProduct != TARGET_PID) continue;

        printf("Found device: VID 0x%04X PID 0x%04X\n", desc.idVendor, desc.idProduct);

        r = libusb_open(dev, &devh);
        if (r < 0) {
            fprintf(stderr, "  libusb_open failed: %s\n", libusb_error_name(r));
            if (r == LIBUSB_ERROR_ACCESS) fprintf(stderr, "  (Try running with sudo, or grant camera access)\n");
            if (r == LIBUSB_ERROR_BUSY) fprintf(stderr, "  (Close apps using the camera first)\n");
            continue;
        }

        /* Detach kernel driver if necessary (macOS UVC driver) */
        for (int iface = 0; iface < 4; iface++) {
            if (libusb_kernel_driver_active(devh, iface) == 1) {
                libusb_detach_kernel_driver(devh, iface);
            }
        }

        r = libusb_claim_interface(devh, 0);
        if (r < 0) {
            fprintf(stderr, "  libusb_claim_interface(0) failed: %s\n", libusb_error_name(r));
            if (r == LIBUSB_ERROR_ACCESS)
                fprintf(stderr, "  Try: sudo ./UVCControlTest\n");
            fprintf(stderr, "  (Or add com.apple.security.device.usb entitlement to a signed app)\n");
            libusb_close(devh);
            devh = NULL;
            continue;
        }

        found = 1;
        printf("\n--- Format 1: wIndex = interface number ---\n");
        try_control(devh, 0, CT_AE_MODE_CONTROL, "AE Mode");
        try_control(devh, 0, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, "Exposure (absolute)");
        try_control(devh, 0, PU_BRIGHTNESS_CONTROL, "Brightness");
        try_control(devh, 0, PU_CONTRAST_CONTROL, "Contrast");
        try_control(devh, 0, PU_GAIN_CONTROL, "Gain");
        try_control(devh, 0, PU_WHITE_BALANCE_TEMPERATURE_CONTROL, "White Balance Temp");

        printf("\n--- Format 2: wIndex = (entity<<8)|interface (probe entities 1-6) ---\n");
        for (int entity = 1; entity <= 6; entity++) {
            try_control_entity(devh, 0, entity, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, "Exposure");
            try_control_entity(devh, 0, entity, PU_GAIN_CONTROL, "Gain");
        }

        printf("\n--- Interface 1 ---\n");
        libusb_release_interface(devh, 0);
        if (libusb_claim_interface(devh, 1) == 0) {
            try_control(devh, 1, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, "Exposure");
            try_control(devh, 1, PU_GAIN_CONTROL, "Gain");
            libusb_release_interface(devh, 1);
        }
        libusb_claim_interface(devh, 0);
        break;
    }

    libusb_free_device_list(devs, 1);

    if (devh) {
        libusb_release_interface(devh, 0);
        libusb_close(devh);
    }

    if (!found) {
        printf("Could not access camera (device may have been found but claim failed).\n");
        printf("List USB devices: ioreg -p IOUSB -l | grep -E 'idVendor|idProduct'\n");
        printf("Update TARGET_VID/TARGET_PID if your camera uses different IDs.\n");
    } else {
        printf("\n--- Test complete ---\n");
        printf("If controls were read successfully, UVC control is possible.\n");
        printf("If all failed, the camera may use a different interface/selector layout.\n");
    }

    libusb_exit(NULL);
    return found ? 0 : 1;
}
