#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <substrate.h>
#import <time.h>

static NSString * const AxsDialMateCPUProtectionKey = @"isThermalCPUProtection";
static NSString * const AxsDialMateCPUPowerUnlockKey = @"isThermalCPUPowerUnlock";
static NSString * const AxsDialMateBrightnessProtectionKey = @"isThermalBrightnessProtection";
static NSString * const AxsDialMateThermalAdviceKey = @"isThermalAdviceHidden";
static char AxsDialMatePendingCPULevel;
static char AxsDialMatePendingBrightness;
static char AxsDialMatePendingCPUCeilings;
static char AxsDialMatePendingDVD1Ceilings;
static char AxsDialMatePendingPackageCeilings;
static os_unfair_lock AxsDialMateCeilingLock = OS_UNFAIR_LOCK_INIT;

static void (*axs_dialmate_originalCPULevel)(id, SEL, int);
static void (*axs_dialmate_originalCPUUpdate)(id, SEL);
static void (*axs_dialmate_originalCPUPowerCeiling)(id, SEL, int, int);
static void (*axs_dialmate_originalDVD1CPUCeiling)(id, SEL, int, int);
static void (*axs_dialmate_originalPackagePowerCeiling)(id, SEL, int, int);
static void (*axs_dialmate_originalBrightness)(id, SEL, NSString *, int);
static void (*axs_dialmate_originalBacklightAction)(id, SEL);
static void (*axs_dialmate_originalBacklightCPMSAction)(id, SEL);
static void (*axs_dialmate_originalPausedCharging)(id, SEL, id, id, id, id);

@protocol AxsDialMateSpecifierProperties <NSObject>
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

static _Atomic(uint64_t) AxsDialMateFreshBatterySample;

static BOOL axs_dialmate_thermalOption(NSDictionary *settings, NSString *key) {
    return [settings[@"enabled"] isEqual:@YES] && [settings[key] isEqual:@YES];
}

static uint64_t axs_dialmate_thermalTime(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static double axs_dialmate_readThermalBatteryTemperature(void) {
    static CFMutableDictionaryRef (*matching)(const char *);
    static uint32_t (*serviceFor)(uint32_t, CFDictionaryRef);
    static CFTypeRef (*property)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t);
    static int (*release)(uint32_t);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
        if (!library) return;
        matching = dlsym(library, "IOServiceMatching");
        serviceFor = dlsym(library, "IOServiceGetMatchingService");
        property = dlsym(library, "IORegistryEntryCreateCFProperty");
        release = dlsym(library, "IOObjectRelease");
    });
    if (!matching || !serviceFor || !property || !release) return NAN;
    CFMutableDictionaryRef query = matching("AppleSmartBattery");
    if (!query) return NAN;
    uint32_t service = serviceFor(0, query);
    if (!service) return NAN;
    CFTypeRef value = property(service, CFSTR("Temperature"), NULL, 0);
    release(service);
    double temperature = NAN;
    if (value) {
        double raw = 0;
        if (CFGetTypeID(value) == CFNumberGetTypeID() && CFNumberGetValue(value, kCFNumberDoubleType, &raw)) temperature = raw / 100.0;
        CFRelease(value);
    }
    return temperature;
}

static void axs_dialmate_sampleThermalBattery(BOOL settingsHost) {
    NSDictionary *settings = AxsDialMateConfig.axs_dialmate_shared.axs_dialmate_snapshot;
    BOOL active = settingsHost ? axs_dialmate_thermalOption(settings, AxsDialMateThermalAdviceKey) :
        axs_dialmate_thermalOption(settings, AxsDialMateCPUProtectionKey) ||
        axs_dialmate_thermalOption(settings, AxsDialMateCPUPowerUnlockKey) ||
        axs_dialmate_thermalOption(settings, AxsDialMateBrightnessProtectionKey);
    double temperature = active ? axs_dialmate_readThermalBatteryTemperature() : NAN;
    // 只在电池温度可信且偏低时调整软限制。读数缺失、过期或过热均交回系统。
    atomic_store(&AxsDialMateFreshBatterySample, temperature > 0 && temperature < 40.0 ? axs_dialmate_thermalTime() : 0);
}

static BOOL axs_dialmate_canAdjustThermalPolicy(NSString *key) {
    NSDictionary *settings = AxsDialMateConfig.axs_dialmate_shared.axs_dialmate_snapshot;
    if (!axs_dialmate_thermalOption(settings, key)) return NO;
    uint64_t sampled = atomic_load(&AxsDialMateFreshBatterySample);
    return sampled && axs_dialmate_thermalTime() - sampled < 3 * NSEC_PER_SEC &&
        NSProcessInfo.processInfo.thermalState < NSProcessInfoThermalStateSerious;
}

static void axs_dialmate_setCPULevel(id controller, SEL selector, int level) {
    BOOL adjust = level > 0 && axs_dialmate_canAdjustThermalPolicy(AxsDialMateCPUProtectionKey);
    objc_setAssociatedObject(controller, &AxsDialMatePendingCPULevel, adjust ? @(level) : nil, OBJC_ASSOCIATION_RETAIN);
    axs_dialmate_originalCPULevel(controller, selector, adjust ? 0 : level);
}

static void axs_dialmate_applyPowerCeiling(id controller, SEL selector, int ceiling, int source,
                                           void *key, void (*original)(id, SEL, int, int)) {
    if (source < 0 || source >= 16) {
        original(controller, selector, ceiling, source);
        return;
    }
    BOOL unlock = ceiling >= 0 && ceiling < 100 && axs_dialmate_canAdjustThermalPolicy(AxsDialMateCPUPowerUnlockKey);
    os_unfair_lock_lock(&AxsDialMateCeilingLock);
    NSMutableDictionary<NSNumber *, NSNumber *> *pending = objc_getAssociatedObject(controller, key);
    if (unlock) {
        if (!pending) {
            pending = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(controller, key, pending, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        pending[@(source)] = @(ceiling);
    } else if (pending) {
        [pending removeObjectForKey:@(source)];
    }
    os_unfair_lock_unlock(&AxsDialMateCeilingLock);
    // 100 表示无功率上限限制；只记录原值并在不满足安全条件时逐项还原。
    original(controller, selector, unlock ? 100 : ceiling, source);
}

static void axs_dialmate_restorePowerCeilings(id controller, SEL selector, void *key,
                                              void (*original)(id, SEL, int, int)) {
    if (!original) return;
    os_unfair_lock_lock(&AxsDialMateCeilingLock);
    NSMutableDictionary<NSNumber *, NSNumber *> *pending = objc_getAssociatedObject(controller, key);
    NSDictionary<NSNumber *, NSNumber *> *snapshot = pending.count ? [pending copy] : nil;
    if (snapshot) [pending removeAllObjects];
    os_unfair_lock_unlock(&AxsDialMateCeilingLock);
    for (NSNumber *source in snapshot) {
        original(controller, selector, snapshot[source].intValue, source.intValue);
    }
}

static void axs_dialmate_setCPUPowerCeiling(id controller, SEL selector, int ceiling, int source) {
    axs_dialmate_applyPowerCeiling(controller, selector, ceiling, source,
                                   &AxsDialMatePendingCPUCeilings, axs_dialmate_originalCPUPowerCeiling);
}

static void axs_dialmate_setDVD1CPUCeiling(id controller, SEL selector, int ceiling, int source) {
    axs_dialmate_applyPowerCeiling(controller, selector, ceiling, source,
                                   &AxsDialMatePendingDVD1Ceilings, axs_dialmate_originalDVD1CPUCeiling);
}

static void axs_dialmate_setPackagePowerCeiling(id controller, SEL selector, int ceiling, int source) {
    axs_dialmate_applyPowerCeiling(controller, selector, ceiling, source,
                                   &AxsDialMatePendingPackageCeilings, axs_dialmate_originalPackagePowerCeiling);
}

static void axs_dialmate_updateCPU(id controller, SEL selector) {
    NSNumber *level = objc_getAssociatedObject(controller, &AxsDialMatePendingCPULevel);
    if (level && !axs_dialmate_canAdjustThermalPolicy(AxsDialMateCPUProtectionKey)) {
        objc_setAssociatedObject(controller, &AxsDialMatePendingCPULevel, nil, OBJC_ASSOCIATION_RETAIN);
        axs_dialmate_originalCPULevel(controller, @selector(setCPULevel:), level.intValue);
    }
    if (!axs_dialmate_canAdjustThermalPolicy(AxsDialMateCPUPowerUnlockKey)) {
        axs_dialmate_restorePowerCeilings(controller, @selector(setCPUPowerCeiling:fromDecisionSource:),
                                          &AxsDialMatePendingCPUCeilings, axs_dialmate_originalCPUPowerCeiling);
        axs_dialmate_restorePowerCeilings(controller, @selector(setCPUPowerCeiling:forDVD1Contributor:),
                                          &AxsDialMatePendingDVD1Ceilings, axs_dialmate_originalDVD1CPUCeiling);
        axs_dialmate_restorePowerCeilings(controller, @selector(setPackagePowerCeiling:fromDecisionSource:),
                                          &AxsDialMatePendingPackageCeilings, axs_dialmate_originalPackagePowerCeiling);
    }
    axs_dialmate_originalCPUUpdate(controller, selector);
}

static void axs_dialmate_setThermalBrightness(id controller, SEL selector, NSString *key, int value) {
    if ([key isEqualToString:@"BacklightBrightness"]) {
        BOOL adjust = value > 0 && value < 100 && axs_dialmate_canAdjustThermalPolicy(AxsDialMateBrightnessProtectionKey);
        objc_setAssociatedObject(controller, &AxsDialMatePendingBrightness, adjust ? @(value) : nil, OBJC_ASSOCIATION_RETAIN);
        if (adjust) value = 100;
    }
    axs_dialmate_originalBrightness(controller, selector, key, value);
}

static void axs_dialmate_restoreThermalBrightness(id controller) {
    NSNumber *value = objc_getAssociatedObject(controller, &AxsDialMatePendingBrightness);
    if (!value || axs_dialmate_canAdjustThermalPolicy(AxsDialMateBrightnessProtectionKey)) return;
    objc_setAssociatedObject(controller, &AxsDialMatePendingBrightness, nil, OBJC_ASSOCIATION_RETAIN);
    axs_dialmate_originalBrightness(controller, @selector(setBrightnessKey:value:), @"BacklightBrightness", value.intValue);
}

static void axs_dialmate_backlightAction(id controller, SEL selector) {
    axs_dialmate_restoreThermalBrightness(controller);
    axs_dialmate_originalBacklightAction(controller, selector);
}

static void axs_dialmate_backlightCPMSAction(id controller, SEL selector) {
    axs_dialmate_restoreThermalBrightness(controller);
    axs_dialmate_originalBacklightCPMSAction(controller, selector);
}

static void axs_dialmate_populatePausedChargingStrings(id cell, SEL selector, id specifier, id percentLabel, id lastChargeText, id lastChargeDate) {
    if (!specifier ||
        ![specifier respondsToSelector:@selector(propertyForKey:)] ||
        ![specifier respondsToSelector:@selector(setProperty:forKey:)]) {
        axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
        return;
    }
    // 设置进程内改为渲染电池页历史提示时按需采样（2 秒内复用），消除常驻 1 秒定时器。
    NSDictionary *settings = AxsDialMateConfig.axs_dialmate_shared.axs_dialmate_snapshot;
    if (!axs_dialmate_thermalOption(settings, AxsDialMateThermalAdviceKey)) {
        axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
        return;
    }
    uint64_t now = axs_dialmate_thermalTime();
    uint64_t sampled = atomic_load(&AxsDialMateFreshBatterySample);
    if (!sampled || now - sampled >= 2 * NSEC_PER_SEC) {
        axs_dialmate_sampleThermalBattery(YES);
    }
    if (!axs_dialmate_canAdjustThermalPolicy(AxsDialMateThermalAdviceKey)) {
        axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
        return;
    }
    static NSString * const pausedKey = @"PLBatteryUIPausedChargingKey";
    static NSString * const stateKey = @"PLBatteryUIPausedChargingStateKey";
    id<AxsDialMateSpecifierProperties> props = (id<AxsDialMateSpecifierProperties>)specifier;
    NSDictionary *paused = [props propertyForKey:pausedKey];
    if (![paused isKindOfClass:NSDictionary.class]) {
        axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
        return;
    }
    int state = [paused[stateKey] intValue];
    // 仅隐藏 iOS 16.3 电池页中的“温度异常曾暂停充电”历史提示（302/502），保留 402 实时暂停与电池健康维修建议。
    int replacement = state == 302 ? 200 : (state == 502 ? 202 : 0);
    if (!replacement) {
        axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
        return;
    }
    NSMutableDictionary *adjusted = [paused mutableCopy];
    adjusted[stateKey] = @(replacement);
    [props setProperty:adjusted forKey:pausedKey];
    axs_dialmate_originalPausedCharging(cell, selector, specifier, percentLabel, lastChargeText, lastChargeDate);
    [props setProperty:paused forKey:pausedKey];
}

static BOOL axs_dialmate_thermalMethodMatches(Class cls, SEL selector, char result, const char *arguments) {
    if (!cls) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    size_t count = strlen(arguments);
    if (!method || method_getNumberOfArguments(method) != count + 2) return NO;
    char type[16];
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != result) return NO;
    for (size_t index = 0; index < count; index++) {
        method_getArgumentType(method, (unsigned int)index + 2, type, sizeof(type));
        if (type[0] != arguments[index]) return NO;
    }
    return YES;
}

static void axs_dialmate_installThermalAdvice(void) {
    if (axs_dialmate_originalPausedCharging) return;
    Class cell = objc_getClass("PLBatteryUIGraphLastChargeCell");
    SEL pausedSelector = @selector(populatePausedChargingStrings:percentLabel:lastChargeText:lastChargeDate:);
    if (axs_dialmate_thermalMethodMatches(cell, pausedSelector, 'v', "@@@@")) {
        MSHookMessageEx(cell, pausedSelector, (IMP)axs_dialmate_populatePausedChargingStrings, (IMP *)&axs_dialmate_originalPausedCharging);
    }
}

static void axs_dialmate_installThermalControls(void) {
    Class cpu = objc_getClass("MitigationController");
    SEL cpuSet = @selector(setCPULevel:);
    SEL cpuUpdate = @selector(updateCPU);
    if (axs_dialmate_thermalMethodMatches(cpu, cpuSet, 'v', "i") && axs_dialmate_thermalMethodMatches(cpu, cpuUpdate, 'v', "")) {
        MSHookMessageEx(cpu, cpuUpdate, (IMP)axs_dialmate_updateCPU, (IMP *)&axs_dialmate_originalCPUUpdate);
        MSHookMessageEx(cpu, cpuSet, (IMP)axs_dialmate_setCPULevel, (IMP *)&axs_dialmate_originalCPULevel);
    }
    SEL cpuCeiling = @selector(setCPUPowerCeiling:fromDecisionSource:);
    if (axs_dialmate_thermalMethodMatches(cpu, cpuCeiling, 'v', "ii")) {
        MSHookMessageEx(cpu, cpuCeiling, (IMP)axs_dialmate_setCPUPowerCeiling, (IMP *)&axs_dialmate_originalCPUPowerCeiling);
    }
    SEL dvd1Ceiling = @selector(setCPUPowerCeiling:forDVD1Contributor:);
    if (axs_dialmate_thermalMethodMatches(cpu, dvd1Ceiling, 'v', "ii")) {
        MSHookMessageEx(cpu, dvd1Ceiling, (IMP)axs_dialmate_setDVD1CPUCeiling, (IMP *)&axs_dialmate_originalDVD1CPUCeiling);
    }
    SEL packageCeiling = @selector(setPackagePowerCeiling:fromDecisionSource:);
    if (axs_dialmate_thermalMethodMatches(cpu, packageCeiling, 'v', "ii")) {
        MSHookMessageEx(cpu, packageCeiling, (IMP)axs_dialmate_setPackagePowerCeiling, (IMP *)&axs_dialmate_originalPackagePowerCeiling);
    }
    Class backlight = objc_getClass("BackLightCC");
    SEL brightness = @selector(setBrightnessKey:value:);
    SEL legacyAction = @selector(defaultAction);
    SEL cpmsAction = @selector(defaultCPMSAction);
    if (axs_dialmate_thermalMethodMatches(backlight, brightness, 'v', "@i") &&
        axs_dialmate_thermalMethodMatches(backlight, legacyAction, 'v', "") &&
        axs_dialmate_thermalMethodMatches(backlight, cpmsAction, 'v', "")) {
        MSHookMessageEx(backlight, legacyAction, (IMP)axs_dialmate_backlightAction, (IMP *)&axs_dialmate_originalBacklightAction);
        MSHookMessageEx(backlight, cpmsAction, (IMP)axs_dialmate_backlightCPMSAction, (IMP *)&axs_dialmate_originalBacklightCPMSAction);
        MSHookMessageEx(backlight, brightness, (IMP)axs_dialmate_setThermalBrightness, (IMP *)&axs_dialmate_originalBrightness);
    }
}

__attribute__((constructor)) static void axs_dialmate_initializeThermal(void) {
    @autoreleasepool {
        BOOL settingsHost = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"];
        if (!settingsHost && ![NSProcessInfo.processInfo.processName isEqualToString:@"thermalmonitord"]) return;
        (void)AxsDialMateConfig.axs_dialmate_shared;

        if (settingsHost) {
            __block id bundleObserver = nil;
            bundleObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notice) {
                    (void)notice;
                    axs_dialmate_installThermalAdvice();
                    if (axs_dialmate_originalPausedCharging && bundleObserver) {
                        [NSNotificationCenter.defaultCenter removeObserver:bundleObserver];
                        bundleObserver = nil;
                    }
                }];
            dispatch_async(dispatch_get_main_queue(), ^{
                axs_dialmate_installThermalAdvice();
                if (axs_dialmate_originalPausedCharging && bundleObserver) {
                    [NSNotificationCenter.defaultCenter removeObserver:bundleObserver];
                    bundleObserver = nil;
                }
            });
            return;
        }

        static dispatch_source_t temperatureTimer;
        dispatch_queue_t queue = dispatch_queue_create("com.axs.dialmate.thermal", DISPATCH_QUEUE_SERIAL);
        [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged object:nil queue:nil
            usingBlock:^(NSNotification *notice) {
                (void)notice;
                dispatch_async(queue, ^{
                    NSDictionary *settings = AxsDialMateConfig.axs_dialmate_shared.axs_dialmate_snapshot;
                    BOOL enabled = axs_dialmate_thermalOption(settings, AxsDialMateCPUProtectionKey) ||
                        axs_dialmate_thermalOption(settings, AxsDialMateCPUPowerUnlockKey) ||
                        axs_dialmate_thermalOption(settings, AxsDialMateBrightnessProtectionKey);
                    if (!enabled) {
                        if (temperatureTimer) dispatch_source_cancel(temperatureTimer);
                        temperatureTimer = nil;
                        atomic_store(&AxsDialMateFreshBatterySample, 0);
                    } else if (!temperatureTimer) {
                        temperatureTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
                        dispatch_source_set_timer(temperatureTimer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
                        dispatch_source_set_event_handler(temperatureTimer, ^{ axs_dialmate_sampleThermalBattery(NO); });
                        dispatch_resume(temperatureTimer);
                    }
                });
            }];
        // 触发一次初始采样状态同步（热启动 thermalmonitord 时无需等待下一次配置变更）。
        dispatch_async(queue, ^{
            NSDictionary *settings = AxsDialMateConfig.axs_dialmate_shared.axs_dialmate_snapshot;
            BOOL enabled = axs_dialmate_thermalOption(settings, AxsDialMateCPUProtectionKey) ||
                axs_dialmate_thermalOption(settings, AxsDialMateCPUPowerUnlockKey) ||
                axs_dialmate_thermalOption(settings, AxsDialMateBrightnessProtectionKey);
            if (enabled && !temperatureTimer) {
                temperatureTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
                dispatch_source_set_timer(temperatureTimer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
                dispatch_source_set_event_handler(temperatureTimer, ^{ axs_dialmate_sampleThermalBattery(NO); });
                dispatch_resume(temperatureTimer);
            }
        });
        axs_dialmate_installThermalControls();
    }
}
