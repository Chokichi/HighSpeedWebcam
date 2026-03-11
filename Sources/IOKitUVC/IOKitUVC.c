/*
 * IOKit-based UVC control - no libusb dependency.
 * Tries to send control transfers without opening the device exclusively,
 * allowing use while AVFoundation captures (preview active).
 */
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <IOKit/usb/USBSpec.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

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
#define UVC_CT_ENTITY_ID 1
#define UVC_PU_ENTITY_ID 2

static char g_last_error[256] = {0};

static void set_error(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_last_error, sizeof(g_last_error), fmt, ap);
    va_end(ap);
}

typedef struct {
    IOUSBDeviceInterface **dev;
} IOKitUVCDevice;

void *IOKitUVCOpen(uint16_t vid, uint16_t pid) {
    CFMutableDictionaryRef matchingDict = IOServiceMatching(kIOUSBDeviceClassName);
    if (!matchingDict) {
        set_error("IOServiceMatching failed");
        return NULL;
    }
    int16_t vid16 = (int16_t)vid, pid16 = (int16_t)pid;
    CFNumberRef vidNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt16Type, &vid16);
    CFNumberRef pidNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt16Type, &pid16);
    CFDictionarySetValue(matchingDict, CFSTR("idVendor"), vidNum);
    CFDictionarySetValue(matchingDict, CFSTR("idProduct"), pidNum);
    if (vidNum) CFRelease(vidNum);
    if (pidNum) CFRelease(pidNum);

    io_iterator_t iter = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, matchingDict, &iter);
    if (kr != KERN_SUCCESS) {
        set_error("IOServiceGetMatchingServices failed: 0x%x", kr);
        return NULL;
    }

    io_service_t device = IOIteratorNext(iter);
    IOObjectRelease(iter);
    if (!device) {
        set_error("Device not found");
        return NULL;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kr = IOCreatePlugInInterfaceForService(device, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugIn, &score);
    IOObjectRelease(device);
    if (kr != KERN_SUCCESS || !plugIn) {
        set_error("IOCreatePlugInInterfaceForService failed: 0x%x", kr);
        return NULL;
    }

    IOUSBDeviceInterface **dev = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID100), (LPVOID *)&dev);
    (*plugIn)->Release(plugIn);
    if (hr != S_OK || !dev) {
        set_error("QueryInterface failed");
        return NULL;
    }

    IOKitUVCDevice *d = (IOKitUVCDevice *)malloc(sizeof(IOKitUVCDevice));
    if (!d) {
        (*dev)->Release(dev);
        set_error("malloc failed");
        return NULL;
    }
    d->dev = dev;
    return d;
}

void IOKitUVCClose(void *ref) {
    if (!ref) return;
    IOKitUVCDevice *d = (IOKitUVCDevice *)ref;
    if (d->dev) {
        (*d->dev)->Release(d->dev);
    }
    free(d);
}

static int iokit_uvc_get(void *ref, uint8_t entity, uint8_t cs, uint8_t req, uint16_t *out) {
    IOKitUVCDevice *d = (IOKitUVCDevice *)ref;
    if (!d || !d->dev || !out) return -1;

    IOUSBDevRequest devReq;
    uint8_t buf[4] = {0};
    devReq.bmRequestType = UVC_REQ_TYPE_IN;
    devReq.bRequest = req;
    devReq.wValue = (uint16_t)(cs << 8);
    devReq.wIndex = (uint16_t)(entity << 8);
    devReq.wLength = 4;
    devReq.pData = buf;
    devReq.wLenDone = 0;

    IOReturn kr = (*d->dev)->DeviceRequest(d->dev, &devReq);
    if (kr != kIOReturnSuccess) {
        set_error("DeviceRequest GET failed: 0x%x", kr);
        return -1;
    }
    if (devReq.wLenDone < 2) {
        set_error("DeviceRequest GET short read");
        return -1;
    }
    *out = (uint16_t)buf[0] | ((uint16_t)buf[1] << 8);
    return 0;
}

static int iokit_uvc_set(void *ref, uint8_t entity, uint8_t cs, uint16_t val) {
    IOKitUVCDevice *d = (IOKitUVCDevice *)ref;
    if (!d || !d->dev) return -1;

    IOUSBDevRequest devReq;
    uint8_t buf[4] = { (uint8_t)(val & 0xFF), (uint8_t)(val >> 8), 0, 0 };
    devReq.bmRequestType = UVC_REQ_TYPE_OUT;
    devReq.bRequest = UVC_RC_SET_CUR;
    devReq.wValue = (uint16_t)(cs << 8);
    devReq.wIndex = (uint16_t)(entity << 8);
    devReq.wLength = 2;
    devReq.pData = buf;
    devReq.wLenDone = 0;

    IOReturn kr = (*d->dev)->DeviceRequest(d->dev, &devReq);
    if (kr != kIOReturnSuccess) {
        set_error("DeviceRequest SET failed: 0x%x", kr);
        return -1;
    }
    return 0;
}

int IOKitUVCGetExposure(void *ref, uint16_t *min, uint16_t *max, uint16_t *cur) {
    if (!ref || !min || !max || !cur) return -1;
    if (iokit_uvc_get(ref, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_MIN, min) != 0) return -1;
    if (iokit_uvc_get(ref, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_MAX, max) != 0) return -1;
    if (iokit_uvc_get(ref, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, UVC_RC_GET_CUR, cur) != 0) return -1;
    return 0;
}

int IOKitUVCSetExposure(void *ref, uint16_t val) {
    if (!ref) return -1;
    return iokit_uvc_set(ref, UVC_CT_ENTITY_ID, CT_EXPOSURE_TIME_ABSOLUTE_CONTROL, val);
}

int IOKitUVCGetGain(void *ref, uint16_t *min, uint16_t *max, uint16_t *cur) {
    if (!ref || !min || !max || !cur) return -1;
    if (iokit_uvc_get(ref, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_MIN, min) != 0) return -1;
    if (iokit_uvc_get(ref, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_MAX, max) != 0) return -1;
    if (iokit_uvc_get(ref, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, UVC_RC_GET_CUR, cur) != 0) return -1;
    return 0;
}

int IOKitUVCSetGain(void *ref, uint16_t val) {
    if (!ref) return -1;
    return iokit_uvc_set(ref, UVC_PU_ENTITY_ID, PU_GAIN_CONTROL, val);
}

#define DEF_PU_GETSET(name, cs) \
int IOKitUVCGet##name(void *r, uint16_t *min, uint16_t *max, uint16_t *cur) { \
    if (!r || !min || !max || !cur) return -1; \
    if (iokit_uvc_get(r, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_MIN, min) != 0) return -1; \
    if (iokit_uvc_get(r, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_MAX, max) != 0) return -1; \
    if (iokit_uvc_get(r, UVC_PU_ENTITY_ID, cs, UVC_RC_GET_CUR, cur) != 0) return -1; \
    return 0; \
} \
int IOKitUVCSet##name(void *r, uint16_t val) { \
    if (!r) return -1; \
    return iokit_uvc_set(r, UVC_PU_ENTITY_ID, cs, val); \
}
#define DEF_CT_GETSET(name, cs) \
int IOKitUVCGet##name(void *r, uint16_t *min, uint16_t *max, uint16_t *cur) { \
    if (!r || !min || !max || !cur) return -1; \
    if (iokit_uvc_get(r, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_MIN, min) != 0) return -1; \
    if (iokit_uvc_get(r, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_MAX, max) != 0) return -1; \
    if (iokit_uvc_get(r, UVC_CT_ENTITY_ID, cs, UVC_RC_GET_CUR, cur) != 0) return -1; \
    return 0; \
} \
int IOKitUVCSet##name(void *r, uint16_t val) { \
    if (!r) return -1; \
    return iokit_uvc_set(r, UVC_CT_ENTITY_ID, cs, val); \
}

DEF_PU_GETSET(Brightness, PU_BRIGHTNESS)
DEF_PU_GETSET(Contrast, PU_CONTRAST)
DEF_PU_GETSET(Saturation, PU_SATURATION)
DEF_PU_GETSET(Sharpness, PU_SHARPNESS)
DEF_PU_GETSET(WhiteBalance, PU_WHITE_BALANCE_TEMP)
DEF_PU_GETSET(BacklightComp, PU_BACKLIGHT_COMPENSATION)
DEF_CT_GETSET(AEMode, CT_AE_MODE_CONTROL)

const char *IOKitUVCGetLastError(void) {
    return g_last_error;
}
