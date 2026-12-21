#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import <objc/runtime.h>
#import <substrate.h>

static NSString * const AxsDialMateAllowLowPowerAutoLockKey = @"isAllowLowPowerAutoLock";

@protocol AxsDialMateAutoLockSpecifier <NSObject>
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

@protocol AxsDialMateAutoLockController <NSObject>
- (id<AxsDialMateAutoLockSpecifier>)specifierForID:(NSString *)identifier;
@end

static void (*axs_dialmate_origUpdateAutoLockSpecifier)(id, SEL);

static BOOL axs_dialmate_isLowPowerAutoLockAllowed(void) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] &&
           [config axs_dialmate_flagForKey:AxsDialMateAllowLowPowerAutoLockKey defaultValue:NO];
}

static void axs_dialmate_updateAutoLockSpecifier(id self, SEL _cmd) {
    axs_dialmate_origUpdateAutoLockSpecifier(self, _cmd);
    if (!axs_dialmate_isLowPowerAutoLockAllowed()) return;
    if (![self respondsToSelector:@selector(specifierForID:)]) return;
    id<AxsDialMateAutoLockSpecifier> spec = [(id<AxsDialMateAutoLockController>)self specifierForID:@"AUTOLOCK"];
    if (spec && [spec respondsToSelector:@selector(setProperty:forKey:)]) {
        [spec setProperty:@YES forKey:@"enabled"];
    }
}

static BOOL axs_dialmate_installLowPowerAutoLockPrefsHook(void) {
    static BOOL installed = NO;
    if (installed) return YES;
    Class cls = objc_getClass("DBSSettingsController") ?: objc_getClass("PSUIDisplayController");
    SEL sel = @selector(updateAutoLockSpecifier);
    if (!cls) return NO;
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char retType[16];
    method_getReturnType(method, retType, sizeof(retType));
    if (retType[0] != 'v') return NO;
    installed = YES;
    MSHookMessageEx(cls, sel, (IMP)axs_dialmate_updateAutoLockSpecifier,
                    (IMP *)&axs_dialmate_origUpdateAutoLockSpecifier);
    return YES;
}

__attribute__((constructor)) static void axs_dialmate_initializeLowPowerAutoLockPrefs(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
        (void)AxsDialMateConfig.axs_dialmate_shared;

        __block id bundleObserver = nil;
        void (^tryInstall)(void) = ^{
            if (axs_dialmate_installLowPowerAutoLockPrefsHook() && bundleObserver) {
                [NSNotificationCenter.defaultCenter removeObserver:bundleObserver];
                bundleObserver = nil;
            }
        };

        bundleObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                                         object:nil
                                                                          queue:NSOperationQueue.mainQueue
                                                                     usingBlock:^(NSNotification *note) {
            (void)note;
            tryInstall();
        }];

        dispatch_async(dispatch_get_main_queue(), tryInstall);
    }
}
