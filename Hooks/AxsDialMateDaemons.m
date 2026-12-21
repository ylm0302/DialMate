#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import <objc/runtime.h>
#import <substrate.h>
#import <string.h>

static NSString * const AxsDialMateAllowLowPowerAutoLockKey = @"isAllowLowPowerAutoLock";
static NSString * const AxsDialMateDisablePasteAlertKey = @"isDisablePasteAlert";

static NSDictionary *(*axs_dialmate_origBatterySaverRestrictions)(id, SEL);
static void (*axs_dialmate_origAnnouncePaste)(id, SEL, id);
static void (*axs_dialmate_origRemoteAnnouncePaste)(id, SEL, id);

static BOOL axs_dialmate_daemonFlagEnabled(NSString *key) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] && [config axs_dialmate_flagForKey:key defaultValue:NO];
}

static BOOL axs_dialmate_daemonMethodMatches(Class cls, SEL selector, BOOL isClassMethod,
                                             char result, const char *arguments) {
    if (!cls) return NO;
    Method method = isClassMethod ? class_getClassMethod(cls, selector)
                                  : class_getInstanceMethod(cls, selector);
    size_t count = strlen(arguments);
    if (!method || method_getNumberOfArguments(method) != count + 2) return NO;
    char type[16];
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != result) return NO;
    for (size_t i = 0; i < count; i++) {
        method_getArgumentType(method, (unsigned int)i + 2, type, sizeof(type));
        if (type[0] != arguments[i]) return NO;
    }
    return YES;
}

static NSDictionary *axs_dialmate_batterySaverRestrictions(id cls, SEL _cmd) {
    if (axs_dialmate_daemonFlagEnabled(AxsDialMateAllowLowPowerAutoLockKey)) {
        return nil;
    }
    return axs_dialmate_origBatterySaverRestrictions(cls, _cmd);
}

static void axs_dialmate_announcePaste(id self, SEL _cmd, id announcement) {
    if (axs_dialmate_daemonFlagEnabled(AxsDialMateDisablePasteAlertKey)) {
        return;
    }
    axs_dialmate_origAnnouncePaste(self, _cmd, announcement);
}

static void axs_dialmate_remoteAnnouncePaste(id self, SEL _cmd, id announcement) {
    if (axs_dialmate_daemonFlagEnabled(AxsDialMateDisablePasteAlertKey)) {
        return;
    }
    axs_dialmate_origRemoteAnnouncePaste(self, _cmd, announcement);
}

static void axs_dialmate_installProfiledHooks(void) {
    Class saverCls = objc_getClass("MCBatterySaverMode");
    SEL sel = @selector(currentBatterySaverRestrictions);
    if (axs_dialmate_daemonMethodMatches(saverCls, sel, YES, '@', "")) {
        MSHookMessageEx(object_getClass(saverCls), sel,
                        (IMP)axs_dialmate_batterySaverRestrictions,
                        (IMP *)&axs_dialmate_origBatterySaverRestrictions);
    }
}

static void axs_dialmate_installDruidHooks(void) {
    SEL sel = @selector(announcePaste:);
    Class localCls = objc_getClass("DRPasteAnnouncer");
    if (axs_dialmate_daemonMethodMatches(localCls, sel, NO, 'v', "@")) {
        MSHookMessageEx(localCls, sel,
                        (IMP)axs_dialmate_announcePaste,
                        (IMP *)&axs_dialmate_origAnnouncePaste);
    }
    Class remoteCls = objc_getClass("DRRemotePasteAnnouncer");
    if (axs_dialmate_daemonMethodMatches(remoteCls, sel, NO, 'v', "@")) {
        MSHookMessageEx(remoteCls, sel,
                        (IMP)axs_dialmate_remoteAnnouncePaste,
                        (IMP *)&axs_dialmate_origRemoteAnnouncePaste);
    }
}

__attribute__((constructor)) static void axs_dialmate_initializeDaemons(void) {
    @autoreleasepool {
        NSString *processName = NSProcessInfo.processInfo.processName;
        if ([processName isEqualToString:@"profiled"]) {
            (void)AxsDialMateConfig.axs_dialmate_shared;
            axs_dialmate_installProfiledHooks();
        } else if ([processName isEqualToString:@"druid"]) {
            (void)AxsDialMateConfig.axs_dialmate_shared;
            axs_dialmate_installDruidHooks();
        }
    }
}
