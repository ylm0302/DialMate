#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMateUnknownPartHelper.h"
#import <dlfcn.h>
#import <notify.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <substrate.h>

@protocol AxsDialMateUnknownPartSpecifier <NSObject>
- (NSString *)identifier;
- (NSString *)name;
- (id)propertyForKey:(NSString *)key;
- (Class)detailControllerClass;
- (NSInteger)cellType;
@end

static NSArray *(*axs_dialmate_origPendingItems)(id, SEL, NSError **);
static void (*axs_dialmate_origPendingItemsAsync)(id, SEL, void (^)(NSArray *, NSError *));
static NSUInteger (*axs_dialmate_origPendingCount)(id, SEL, NSError **);
static int (*axs_dialmate_origGenuineBatteryStatus)(id, SEL);
static NSArray *(*axs_dialmate_origAboutSpecifiers)(id, SEL);
static NSArray *(*axs_dialmate_origSystemHealthSpecifiers)(id, SEL);
static void (*axs_dialmate_origSetBadgeNumber)(id, SEL, NSInteger);

static int axs_dialmate_badgeNotifyToken = NOTIFY_TOKEN_INVALID;
static os_unfair_lock axs_dialmate_badgeStateLock = OS_UNFAIR_LOCK_INIT;
static BOOL axs_dialmate_didFilterFollowUpItem = NO;

static BOOL axs_dialmate_isUnknownPartHidden(void) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] &&
           [config axs_dialmate_flagForKey:AxsDialMateUnknownPartKey defaultValue:NO];
}

static BOOL axs_dialmate_unknownPartMethodMatches(Class cls, SEL selector, BOOL isClassMethod,
                                                  char result, const char *arguments) {
    if (!cls) return NO;
    Method method = isClassMethod ? class_getClassMethod(cls, selector)
                                  : class_getInstanceMethod(cls, selector);
    size_t count = strlen(arguments);
    if (!method || method_getNumberOfArguments(method) != count + 2) return NO;
    char type[16];
    method_getReturnType(method, type, sizeof(type));
    if (result == 'N') {
        if (type[0] != 'i' && type[0] != 'q') return NO;
    } else if (type[0] != result) {
        return NO;
    }
    for (size_t i = 0; i < count; i++) {
        method_getArgumentType(method, (unsigned int)i + 2, type, sizeof(type));
        if (type[0] != arguments[i]) return NO;
    }
    return YES;
}

static void axs_dialmate_publishPrefsBadgeState(NSInteger badgeValue, BOOL filteredActive) {
    os_unfair_lock_lock(&axs_dialmate_badgeStateLock);
    if (axs_dialmate_badgeNotifyToken == NOTIFY_TOKEN_INVALID) {
        notify_register_check(AxsDialMatePrefsBadgeStateNotify, &axs_dialmate_badgeNotifyToken);
    }
    int token = axs_dialmate_badgeNotifyToken;
    os_unfair_lock_unlock(&axs_dialmate_badgeStateLock);
    if (token == NOTIFY_TOKEN_INVALID) return;

    uint64_t state = 0;
    if (filteredActive && badgeValue >= 0) {
        state = AxsDialMatePrefsBadgeStateValidMask | ((uint64_t)badgeValue & AxsDialMatePrefsBadgeValueMask);
    }
    notify_set_state(token, state);
}

static void axs_dialmate_noteFollowUpRemoved(NSUInteger removed) {
    if (removed > 0) {
        os_unfair_lock_lock(&axs_dialmate_badgeStateLock);
        axs_dialmate_didFilterFollowUpItem = YES;
        os_unfair_lock_unlock(&axs_dialmate_badgeStateLock);
    }
}

static NSArray *axs_dialmate_pendingItems(id self, SEL _cmd, NSError **error) {
    NSArray *items = axs_dialmate_origPendingItems(self, _cmd, error);
    if (!axs_dialmate_isUnknownPartHidden()) return items;
    NSUInteger removed = 0;
    NSArray *filtered = axs_dialmate_filterUnknownPartFollowUpItems(items, &removed);
    axs_dialmate_noteFollowUpRemoved(removed);
    return filtered;
}

static void axs_dialmate_pendingItemsAsync(id self, SEL _cmd, void (^completion)(NSArray *, NSError *)) {
    if (!completion) {
        axs_dialmate_origPendingItemsAsync(self, _cmd, completion);
        return;
    }
    axs_dialmate_origPendingItemsAsync(self, _cmd, ^(NSArray *items, NSError *error) {
        if (!axs_dialmate_isUnknownPartHidden()) {
            completion(items, error);
            return;
        }
        NSUInteger removed = 0;
        NSArray *filtered = axs_dialmate_filterUnknownPartFollowUpItems(items, &removed);
        axs_dialmate_noteFollowUpRemoved(removed);
        completion(filtered, error);
    });
}

static NSUInteger axs_dialmate_pendingCount(id self, SEL _cmd, NSError **error) {
    if (!axs_dialmate_isUnknownPartHidden() || !axs_dialmate_origPendingItems) {
        return axs_dialmate_origPendingCount(self, _cmd, error);
    }
    NSError *itemsError = nil;
    NSArray *items = axs_dialmate_origPendingItems(self, @selector(pendingFollowUpItems:), &itemsError);
    if (!items) {
        if (error) *error = itemsError;
        return 0;
    }
    NSUInteger removed = 0;
    NSArray *filtered = axs_dialmate_filterUnknownPartFollowUpItems(items, &removed);
    axs_dialmate_noteFollowUpRemoved(removed);
    return filtered.count;
}

static int axs_dialmate_genuineBatteryStatus(id cls, SEL _cmd) {
    int status = axs_dialmate_origGenuineBatteryStatus(cls, _cmd);
    // 实测 iOS 16.3 BatteryUsageUI：1=正品，2=非正品/未知部件，0=不支持，-1=未知。
    // 仅将非正品提示（2）映射为 1，保留电池健康容量、维修建议与不支持状态。
    if (status == 2 && axs_dialmate_isUnknownPartHidden()) {
        return 1;
    }
    return status;
}

static void axs_dialmate_setApplicationIconBadgeNumber(id app, SEL _cmd, NSInteger badgeNumber) {
    BOOL filtered = axs_dialmate_isUnknownPartHidden();
    if (filtered) {
        os_unfair_lock_lock(&axs_dialmate_badgeStateLock);
        BOOL sawRepair = axs_dialmate_didFilterFollowUpItem;
        os_unfair_lock_unlock(&axs_dialmate_badgeStateLock);
        axs_dialmate_publishPrefsBadgeState(badgeNumber, sawRepair);
    } else {
        axs_dialmate_publishPrefsBadgeState(0, NO);
    }
    axs_dialmate_origSetBadgeNumber(app, _cmd, badgeNumber);
}

static BOOL axs_dialmate_isUnknownPartSpecifier(id spec) {
    if (!spec) return NO;
    id<AxsDialMateUnknownPartSpecifier> s = (id<AxsDialMateUnknownPartSpecifier>)spec;

    NSString *identifier = [spec respondsToSelector:@selector(identifier)] ? s.identifier : nil;
    NSString *name = [spec respondsToSelector:@selector(name)] ? s.name : nil;

    if (axs_dialmate_isExcludedNonRepairIdentifier(identifier)) return NO;

    if (axs_dialmate_stringMatchesUnknownPartIdentifier(identifier) ||
        axs_dialmate_stringMatchesUnknownPartText(name)) {
        return YES;
    }

    if ([spec respondsToSelector:@selector(propertyForKey:)]) {
        id idProp = [s propertyForKey:@"id"];
        if (axs_dialmate_stringMatchesUnknownPartIdentifier(idProp)) return YES;
        id labelProp = [s propertyForKey:@"label"];
        if (axs_dialmate_stringMatchesUnknownPartText(labelProp)) return YES;
        id bundleProp = [s propertyForKey:@"bundle"];
        if ([bundleProp isKindOfClass:[NSString class]] &&
            axs_dialmate_stringMatchesUnknownPartIdentifier((NSString *)bundleProp)) {
            return YES;
        }
    }

    if ([spec respondsToSelector:@selector(detailControllerClass)]) {
        Class detailCls = s.detailControllerClass;
        if (detailCls) {
            NSString *clsName = NSStringFromClass(detailCls);
            NSString *bundleID = [NSBundle bundleForClass:detailCls].bundleIdentifier;
            if (axs_dialmate_stringMatchesUnknownPartIdentifier(clsName) ||
                axs_dialmate_stringMatchesUnknownPartIdentifier(bundleID)) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL axs_dialmate_isGroupCellSpecifier(id spec) {
    if (!spec || ![spec respondsToSelector:@selector(cellType)]) return NO;
    // PSGroupCell == 0 in Preferences.framework
    return ((id<AxsDialMateUnknownPartSpecifier>)spec).cellType == 0;
}

static NSArray *axs_dialmate_aboutSpecifiers(id self, SEL _cmd) {
    NSArray *specs = axs_dialmate_origAboutSpecifiers(self, _cmd);
    if (!axs_dialmate_isUnknownPartHidden() || ![specs isKindOfClass:[NSArray class]] || !specs.count) {
        return specs;
    }

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:specs.count];
    BOOL removedAny = NO;
    BOOL pendingGroup = NO;
    id pendingGroupSpec = nil;
    NSUInteger groupContentKept = 0;

    for (id spec in specs) {
        if (axs_dialmate_isGroupCellSpecifier(spec)) {
            if (pendingGroup && groupContentKept == 0 && pendingGroupSpec) {
                if (axs_dialmate_isUnknownPartSpecifier(pendingGroupSpec)) {
                    removedAny = YES;
                } else {
                    [filtered addObject:pendingGroupSpec];
                }
            }
            if (axs_dialmate_isUnknownPartSpecifier(spec)) {
                pendingGroup = YES;
                pendingGroupSpec = spec;
                groupContentKept = 0;
                removedAny = YES;
            } else {
                pendingGroup = NO;
                pendingGroupSpec = nil;
                groupContentKept = 0;
                [filtered addObject:spec];
            }
            continue;
        }

        if (axs_dialmate_isUnknownPartSpecifier(spec)) {
            removedAny = YES;
            continue;
        }

        if (pendingGroup) {
            if (pendingGroupSpec && groupContentKept == 0) {
                // Only keep the group header if we didn't intentionally drop a repair group;
                // items inside an explicit repair history group are hidden as well.
                removedAny = YES;
                continue;
            }
            groupContentKept++;
        }
        [filtered addObject:spec];
    }

    return removedAny ? [filtered copy] : specs;
}

static NSArray *axs_dialmate_systemHealthInfoSpecifiers(id self, SEL _cmd) {
    if (axs_dialmate_isUnknownPartHidden()) {
        return @[];
    }
    return axs_dialmate_origSystemHealthSpecifiers(self, _cmd);
}

static void axs_dialmate_replaceMethod(Class cls, SEL sel, BOOL isClassMethod,
                                       IMP replacement, IMP *originalOut) {
    Class targetCls = isClassMethod ? object_getClass(cls) : cls;
    if (!targetCls) return;
    MSHookMessageEx(targetCls, sel, replacement, originalOut);
}

static BOOL axs_dialmate_installUnknownPartHooks(void) {
    static BOOL installedFollowUp = NO;
    static BOOL installedBattery = NO;
    static BOOL installedAbout = NO;
    static BOOL installedSystemHealth = NO;
    static BOOL installedBadge = NO;

    if (!installedFollowUp) {
        Class flCls = objc_getClass("FLFollowUpController");
        if (flCls) {
            installedFollowUp = YES;
            SEL itemsSel = @selector(pendingFollowUpItems:);
            if (axs_dialmate_unknownPartMethodMatches(flCls, itemsSel, NO, '@', "^")) {
                axs_dialmate_replaceMethod(flCls, itemsSel, NO,
                    (IMP)axs_dialmate_pendingItems, (IMP *)&axs_dialmate_origPendingItems);
            }
            SEL asyncSel = @selector(pendingFollowUpItemsWithCompletion:);
            if (axs_dialmate_unknownPartMethodMatches(flCls, asyncSel, NO, 'v', "@")) {
                axs_dialmate_replaceMethod(flCls, asyncSel, NO,
                    (IMP)axs_dialmate_pendingItemsAsync, (IMP *)&axs_dialmate_origPendingItemsAsync);
            }
            SEL countSel = @selector(countOfPendingFollowUpItems:);
            if (axs_dialmate_unknownPartMethodMatches(flCls, countSel, NO, 'Q', "^")) {
                axs_dialmate_replaceMethod(flCls, countSel, NO,
                    (IMP)axs_dialmate_pendingCount, (IMP *)&axs_dialmate_origPendingCount);
            }
        }
    }

    if (!installedBattery) {
        Class batCls = objc_getClass("BatteryUIResourceClass");
        SEL statusSel = @selector(genuineBatteryStatus);
        if (batCls && axs_dialmate_unknownPartMethodMatches(batCls, statusSel, YES, 'N', "")) {
            installedBattery = YES;
            axs_dialmate_replaceMethod(batCls, statusSel, YES,
                (IMP)axs_dialmate_genuineBatteryStatus, (IMP *)&axs_dialmate_origGenuineBatteryStatus);
        }
    }

    if (!installedAbout) {
        Class aboutCls = objc_getClass("PSGAboutController");
        SEL specSel = @selector(specifiers);
        if (aboutCls && axs_dialmate_unknownPartMethodMatches(aboutCls, specSel, NO, '@', "")) {
            installedAbout = YES;
            axs_dialmate_replaceMethod(aboutCls, specSel, NO,
                (IMP)axs_dialmate_aboutSpecifiers, (IMP *)&axs_dialmate_origAboutSpecifiers);
        }
    }

    if (!installedSystemHealth) {
        Class shCls = objc_getClass("SystemHealthUI");
        SEL shSel = @selector(getCurrentSystemHealthInfoSpecifiers);
        if (shCls && axs_dialmate_unknownPartMethodMatches(shCls, shSel, NO, '@', "")) {
            installedSystemHealth = YES;
            axs_dialmate_replaceMethod(shCls, shSel, NO,
                (IMP)axs_dialmate_systemHealthInfoSpecifiers, (IMP *)&axs_dialmate_origSystemHealthSpecifiers);
        }
    }

    if (!installedBadge) {
        Class appCls = objc_getClass("UIApplication");
        SEL badgeSel = @selector(setApplicationIconBadgeNumber:);
        if (appCls && axs_dialmate_unknownPartMethodMatches(appCls, badgeSel, NO, 'v', "q")) {
            installedBadge = YES;
            axs_dialmate_replaceMethod(appCls, badgeSel, NO,
                (IMP)axs_dialmate_setApplicationIconBadgeNumber, (IMP *)&axs_dialmate_origSetBadgeNumber);
        }
    }
    return installedFollowUp && installedBattery && installedAbout && installedSystemHealth && installedBadge;
}

__attribute__((constructor)) static void axs_dialmate_initializeUnknownPart(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
        (void)AxsDialMateConfig.axs_dialmate_shared;

        if (!axs_dialmate_isUnknownPartHidden()) {
            axs_dialmate_publishPrefsBadgeState(0, NO);
        }

        __block id bundleObserver = nil;
        void (^tryInstall)(void) = ^{
            if (axs_dialmate_installUnknownPartHooks() && bundleObserver) {
                [NSNotificationCenter.defaultCenter removeObserver:bundleObserver];
                bundleObserver = nil;
            }
        };

        [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) {
            (void)note;
            if (!axs_dialmate_isUnknownPartHidden()) {
                os_unfair_lock_lock(&axs_dialmate_badgeStateLock);
                axs_dialmate_didFilterFollowUpItem = NO;
                os_unfair_lock_unlock(&axs_dialmate_badgeStateLock);
                axs_dialmate_publishPrefsBadgeState(0, NO);
            }
            tryInstall();
        }];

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
