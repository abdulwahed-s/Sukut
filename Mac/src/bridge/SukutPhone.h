#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, SKPhoneAction) {
    SKPhoneActionDevices, SKPhoneActionInspect, SKPhoneActionStatus, SKPhoneActionPlayStore,
    SKPhoneActionInstall, SKPhoneActionUpdate, SKPhoneActionOpen,
    SKPhoneActionActivate, SKPhoneActionDeactivate
};

@interface SKPhoneDevice : NSObject
@property(copy) NSString *serial, *state, *model, *label, *notReady;
@end

@interface SKPhoneResult : NSObject
@property(copy) NSArray<SKPhoneDevice *> *devices;
@property(copy) NSString *message, *error, *name, *android, *version, *bundledVersion;
@property(nullable) NSNumber *installedCode;
@property NSInteger bundledCode;
@property BOOL ready, playOpened;
@property BOOL missingADB, shortcutUnavailable;
@end

@interface SukutPhone : NSObject
- (void)run:(SKPhoneAction)action device:(nullable SKPhoneDevice *)device
      reply:(void (^)(SKPhoneResult *result))reply NS_SWIFT_UI_ACTOR;
@end
NS_ASSUME_NONNULL_END
