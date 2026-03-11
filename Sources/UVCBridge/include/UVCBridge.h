#ifndef UVCBridge_h
#define UVCBridge_h

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Global Shutter camera: VID 0x32E4, PID 0x9281.
 * Camera Terminal (entity 1) = exposure, Processing Unit (entity 2) = gain. */
#define UVC_GLOBAL_SHUTTER_VID 0x32E4
#define UVC_GLOBAL_SHUTTER_PID 0x9281
#define UVC_CT_ENTITY_ID 1   /* Camera Terminal - exposure */
#define UVC_PU_ENTITY_ID 2   /* Processing Unit - gain */

/* Opaque handle */
typedef void* UVCDeviceRef;

/* Initialize libusb. Call once at startup. Returns 0 on success. */
int UVCInit(void);

/* Cleanup libusb. Call at shutdown. */
void UVCCleanup(void);

/* Open device by VID/PID. Returns handle or NULL. Caller must call UVCClose. */
UVCDeviceRef UVCOpen(uint16_t vid, uint16_t pid);

/* Close and release device. */
void UVCClose(UVCDeviceRef dev);

/* Get exposure: min, max, current (entity 2, 16-255). Returns 0 on success. */
int UVCGetExposure(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);

/* Set exposure value. Returns 0 on success. */
int UVCSetExposure(UVCDeviceRef dev, uint16_t val);

/* Get gain: min, max, current. Returns 0 on success. */
int UVCGetGain(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);

/* Set gain value. Returns 0 on success. */
int UVCSetGain(UVCDeviceRef dev, uint16_t val);

int UVCGetBrightness(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetBrightness(UVCDeviceRef dev, uint16_t val);
int UVCGetContrast(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetContrast(UVCDeviceRef dev, uint16_t val);
int UVCGetSaturation(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetSaturation(UVCDeviceRef dev, uint16_t val);
int UVCGetSharpness(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetSharpness(UVCDeviceRef dev, uint16_t val);
int UVCGetWhiteBalance(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetWhiteBalance(UVCDeviceRef dev, uint16_t val);
int UVCGetBacklightComp(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetBacklightComp(UVCDeviceRef dev, uint16_t val);
int UVCGetAEMode(UVCDeviceRef dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int UVCSetAEMode(UVCDeviceRef dev, uint16_t val);

/* Last error string (thread-local). */
const char* UVCGetLastError(void);

#ifdef __cplusplus
}
#endif

#endif /* UVCBridge_h */
