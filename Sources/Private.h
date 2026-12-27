// System interfaces that ship with macOS but have no public header.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>

CFTypeRef _Nullable IOAVServiceCreateWithService(CFAllocatorRef _Nullable a, io_service_t s) CF_RETURNS_RETAINED;
IOReturn IOAVServiceReadI2C(CFTypeRef _Nonnull s, uint32_t chip, uint32_t offset, void *_Nonnull out, uint32_t size);
IOReturn IOAVServiceWriteI2C(CFTypeRef _Nonnull s, uint32_t chip, uint32_t addr, void *_Nonnull in, uint32_t size);
CFDictionaryRef _Nullable CoreDisplay_DisplayCreateInfoDictionary(CGDirectDisplayID d) CF_RETURNS_RETAINED;

int DisplayServicesGetBrightness(CGDirectDisplayID d, float *_Nonnull out);
int DisplayServicesSetBrightness(CGDirectDisplayID d, float value);
bool DisplayServicesCanChangeBrightness(CGDirectDisplayID d);
int DisplayServicesRegisterForBrightnessChangeNotifications(CGDirectDisplayID d, void *_Nullable observer, CFNotificationCallback _Nonnull changed);
int DisplayServicesUnregisterForBrightnessChangeNotifications(CGDirectDisplayID d, void *_Nullable observer);

@interface CBBlueLightClient : NSObject
- (BOOL)setEnabled:(BOOL)on;
- (BOOL)getBlueLightStatus:(void *_Nonnull)status;
@end
@interface CBTrueToneClient : NSObject
- (BOOL)supported;
- (BOOL)enabled;
- (BOOL)setEnabled:(BOOL)on;
@end

// QuartzCore
@interface CAFilter : NSObject
+ (id)filterWithType:(NSString *)type;
@end

CFTypeRef _Nullable IOHIDServiceClientCopyEvent(CFTypeRef _Nonnull client, int type, int options, int flags) CF_RETURNS_RETAINED;
double IOHIDEventGetFloatValue(CFTypeRef _Nonnull event, int field);

@interface KeyboardBrightnessClient : NSObject
- (NSArray<NSNumber *> * _Nullable)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(uint64_t)keyboard;
- (float)brightnessForKeyboard:(uint64_t)keyboard;
- (BOOL)setBrightness:(float)value forKeyboard:(uint64_t)keyboard;
@end
