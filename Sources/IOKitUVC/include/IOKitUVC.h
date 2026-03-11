#ifndef IOKitUVC_h
#define IOKitUVC_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque handle. No init/cleanup - uses IOKit directly. */
void *IOKitUVCOpen(uint16_t vid, uint16_t pid);
void IOKitUVCClose(void *dev);

int IOKitUVCGetExposure(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetExposure(void *dev, uint16_t val);
int IOKitUVCGetGain(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetGain(void *dev, uint16_t val);

int IOKitUVCGetBrightness(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetBrightness(void *dev, uint16_t val);
int IOKitUVCGetContrast(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetContrast(void *dev, uint16_t val);
int IOKitUVCGetSaturation(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetSaturation(void *dev, uint16_t val);
int IOKitUVCGetSharpness(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetSharpness(void *dev, uint16_t val);
int IOKitUVCGetWhiteBalance(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetWhiteBalance(void *dev, uint16_t val);
int IOKitUVCGetBacklightComp(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetBacklightComp(void *dev, uint16_t val);
int IOKitUVCGetAEMode(void *dev, uint16_t *min, uint16_t *max, uint16_t *cur);
int IOKitUVCSetAEMode(void *dev, uint16_t val);

const char *IOKitUVCGetLastError(void);

#ifdef __cplusplus
}
#endif

#endif /* IOKitUVC_h */
