#include "UVCBridge.h"
#include <libusb-1.0/libusb.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#define UVC_RC_GET_CUR  0x81
#define UVC_RC_GET_MIN  0x82
#define UVC_RC_GET_MAX  0x83
#define UVC_RC_SET_CUR  0x01
#define UVC_REQ_TYPE_IN  0xA1
#define UVC_REQ_TYPE_OUT 0x21
#define CT_EXPOSURE_TIME_ABSOLUTE_CONTROL 0x04
#define CT_AE_MODE_CONTROL 0x02
#define PU_BACKLIGHT_COMPENSATION 0x01
#define PU_BRIGHTNESS 0x02
#define PU_CONTRAST 0x03
#define PU_GAIN_CONTROL 0x04
#define PU_SATURATION 0x05
#define PU_SHARPNESS 0x06
#define PU_WHITE_BALANCE_TEMP 0x0A

static __thread char g_last_error[256] = {0};

static void set_error(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_last_error, sizeof(g_last_error), fmt, ap);
    va_end(ap);
}

struct UVCDevice {
    libusb_context *ctx;
    libusb_device_handle *handle;
    uint16_t vid, pid;
};

int UVCInit(void) {
    return libusb_init(NULL);
}

void UVCCleanup(void) {
    libusb_exit(NULL);
}

UVCDeviceRef UVCOpen(uint16_t vid, uint16_t pid) {
    libusb_device **devs = NULL;
    libusb_device_handle *handle = NULL;
    ssize_t cnt = libusb_get_device_list(NULL, &devs);
    if (cnt < 0) {
        set_error("libusb_get_device_list: %s", libusb_error_name((int)cnt));
        return NULL;
    }
    for (ssize_t i = 0; i < cnt; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(devs[i], &desc) != 0) continue;
        if (desc.idVendor != vid || desc.idProduct != pid) continue;
        int r = libusb_open(devs[i], &handle);
        libusb_free_device_list(devs, 1);
        if (r != 0) {
            set_error("libusb_open: %s", libusb_error_name(r));
            return NULL;
        }
        /* On macOS, claiming the interface often fails with LIBUSB_ERROR_ACCESS
         * because the kernel UVC driver has exclusive access. UVC control transfers
         * use the default control endpoint and can work without claiming.
         * We skip claim_interface to avoid ACCESS; if control transfers fail, the
         * user may need to quit other camera apps or add a short delay. */
        struct UVCDevice *d = (struct UVCDevice*)malloc(sizeof(struct UVCDevice));
        if (!d) {
            libusb_close(handle);
            return NULL;
        }
        d->ctx = NULL;
        d->handle = handle;
        d->vid = vid;
        d->pid = pid;
        return (UVCDeviceRef)d;
    }
    libusb_free_device_list(devs, 1);
    set_error("Device VID 0x%04X PID 0x%04X not found", vid, pid);
    return NULL;
}

void UVCClose(UVCDeviceRef ref) {
    if (!ref) return;
    struct UVCDevice *d = (struct UVCDevice*)ref;
    libusb_close(d->handle);
    free(d);
}

static int uvc_get(UVCDeviceRef ref, uint8_t entity, uint8_t cs, uint8_t req, uint16_t *out) {
    struct UVCDevice *d = (struct UVCDevice*)ref;
    uint16_t wIndex = (entity << 8) | 0;
    uint8_t buf[4] = {0};
    int r = libusb_control_transfer(d->handle, UVC_REQ_TYPE_IN, req,
        (uint16_t)(cs << 8), wIndex, buf, sizeof(buf), 1000);
    if (r >= 2) {
        *out = buf[0] | (buf[1] << 8);
        return 0;
    }
    if (r < 0) set_error("GET: %s", libusb_error_name(r));
    return r;
}

static int uvc_set(UVCDeviceRef ref, uint8_t entity, uint8_t cs, uint16_t val) {
    struct UVCDevice *d = (struct UVCDevice*)ref;
    uint16_t wIndex = (entity << 8) | 0;
    uint8_t buf[4] = { (uint8_t)(val & 0xFF), (uint8_t)(val >> 8), 0, 0 };
    int r = libusb_control_transfer(d->handle, UVC_REQ_TYPE_OUT, UVC_RC_SET_CUR,
        (uint16_t)(cs << 8), wIndex, buf, 2, 1000);
    if (r < 0) set_error("SET: %s", libusb_error_name(r));
    return r;
}

int UVCGetExposure(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur) {
    if (!dev || !min || !max || !cur) return -1;
    if (uvc_get(dev, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_MIN, min) != 0) return -1;
    if (uvc_get(dev, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_MAX, max) != 0) return -1;
    if (uvc_get(dev, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_CUR, cur) != 0) return -1;
    return 0;
}

int UVCSetExposure(UVCDeviceRef dev, uint16_t val) {
    if (!dev) return -1;
    return uvc_set(dev, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, val);
}

int UVCGetGain(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur) {
    if (!dev || !min || !max || !cur) return -1;
    if (uvc_get(dev, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_MIN, min) != 0) return -1;
    if (uvc_get(dev, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_MAX, max) != 0) return -1;
    if (uvc_get(dev, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_CUR, cur) != 0) return -1;
    return 0;
}

int UVCSetGain(UVCDeviceRef dev, uint16_t val) {
    if (!dev) return -1;
    return uvc_set(dev, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, val);
}

#define DEF_PU_GETSET(name, cs) \
int UVCGet##name(UVCDeviceRef d, uint16_t *min, uint16_t *max, uint16_t *cur) { \
    if (!d || !min || !max || !cur) return -1; \
    if (uvc_get(d, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_MIN, min) != 0) return -1; \
    if (uvc_get(d, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_MAX, max) != 0) return -1; \
    if (uvc_get(d, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_CUR, cur) != 0) return -1; \
    return 0; \
} \
int UVCSet##name(UVCDeviceRef d, uint16_t val) { \
    if (!d) return -1; \
    return uvc_set(d, UVC_PU_ENTITY_ID, cs, val); \
}
#define DEF_CT_GETSET(name, cs) \
int UVCGet##name(UVCDeviceRef d, uint16_t *min, uint16_t *max, uint16_t *cur) { \
    if (!d || !min || !max || !cur) return -1; \
    if (uvc_get(d, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_MIN, min) != 0) return -1; \
    if (uvc_get(d, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_MAX, max) != 0) return -1; \
    if (uvc_get(d, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_CUR, cur) != 0) return -1; \
    return 0; \
} \
int UVCSet##name(UVCDeviceRef d, uint16_t val) { \
    if (!d) return -1; \
    return uvc_set(d, UVC_CT_ENTITY_ID, cs, val); \
}

DEF_PU_GETSET(Brightness, PU_BRIGHTNESS)
DEF_PU_GETSET(Contrast, PU_CONTRAST)
DEF_PU_GETSET(Saturation, PU_SATURATION)
DEF_PU_GETSET(Sharpness, PU_SHARPNESS)
DEF_PU_GETSET(WhiteBalance, PU_WHITE_BALANCE_TEMP)
DEF_PU_GETSET(BacklightComp, PU_BACKLIGHT_COMPENSATION)
DEF_CT_GETSET(AEMode, CT_AE_MODE_CONTROL)

const char* UVCGetLastError(void) {
    return g_last_error;
}
