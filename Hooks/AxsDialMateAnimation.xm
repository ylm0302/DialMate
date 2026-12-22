#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import <dlfcn.h>
#import <math.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <substrate.h>

static NSString * const AxsDialMateAnimEnabledKey = @"isFastAnimation";
static NSString * const AxsDialMateAnimSpeedKey = @"animationSpeed";
static NSString * const AxsDialMateAnimNoBounceKey = @"isFastAnimationNoBounce";
static NSString * const AxsDialMateAnimUIKitKey = @"isFastAnimationUIKit";

static const double AxsDialMateAnimMinSpeed = 0.5;
static const double AxsDialMateAnimMaxSpeed = 5.0;
static const double AxsDialMateAnimDefaultSpeed = 2.0;
static const double AxsDialMateAnimMinResponse = 0.08;
static const double AxsDialMateAnimMinDuration = 0.08;
static const double AxsDialMateAnimMinFactor = 0.2;
static const double AxsDialMateAnimMaxFactor = 2.0;

static _Atomic(BOOL) axs_dialmate_animEnabled = NO;
static _Atomic(double) axs_dialmate_animSpeed = AxsDialMateAnimDefaultSpeed;
static _Atomic(BOOL) axs_dialmate_animNoBounce = NO;
static _Atomic(BOOL) axs_dialmate_animUIKit = NO;

static double axs_dialmate_clampedAnimSpeed(id rawValue) {
    if (![rawValue isKindOfClass:[NSNumber class]]) {
        return AxsDialMateAnimDefaultSpeed;
    }
    double speed = [rawValue doubleValue];
    if (!isfinite(speed) || speed <= 0.0) {
        return AxsDialMateAnimDefaultSpeed;
    }
    return fmax(AxsDialMateAnimMinSpeed, fmin(AxsDialMateAnimMaxSpeed, speed));
}

static void axs_dialmate_refreshAnimationCache(void) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    BOOL masterEnabled = [config axs_dialmate_isEnabled];
    BOOL enabled = masterEnabled && [config axs_dialmate_flagForKey:AxsDialMateAnimEnabledKey defaultValue:NO];
    double speed = axs_dialmate_clampedAnimSpeed([config axs_dialmate_valueForKey:AxsDialMateAnimSpeedKey
                                                                     defaultValue:@(AxsDialMateAnimDefaultSpeed)]);
    BOOL noBounce = enabled && [config axs_dialmate_flagForKey:AxsDialMateAnimNoBounceKey defaultValue:NO];
    BOOL uikit = enabled && [config axs_dialmate_flagForKey:AxsDialMateAnimUIKitKey defaultValue:NO];

    atomic_store_explicit(&axs_dialmate_animEnabled, enabled, memory_order_release);
    atomic_store_explicit(&axs_dialmate_animSpeed, speed, memory_order_release);
    atomic_store_explicit(&axs_dialmate_animNoBounce, noBounce, memory_order_release);
    atomic_store_explicit(&axs_dialmate_animUIKit, uikit, memory_order_release);
}

static inline double axs_dialmate_scaleTiming(double orig, double floorValue) {
    if (!isfinite(orig) || orig <= 0.0) return orig;
    if (!atomic_load_explicit(&axs_dialmate_animEnabled, memory_order_acquire)) return orig;
    double speed = atomic_load_explicit(&axs_dialmate_animSpeed, memory_order_relaxed);
    if (!isfinite(speed) || speed <= 0.0 || fabs(speed - 1.0) < 0.001) return orig;
    // Accelerate only timings above the safety floor so already-short micro animations are not stretched.
    if (speed > 1.0 && orig <= floorValue) return orig;
    double scaled = orig / speed;
    return speed > 1.0 ? fmax(floorValue, scaled) : fmin(AxsDialMateAnimMaxFactor, scaled);
}

static inline double axs_dialmate_scaleFactor(double orig) {
    if (!isfinite(orig) || orig <= 0.0) return orig;
    if (!atomic_load_explicit(&axs_dialmate_animEnabled, memory_order_acquire)) return orig;
    double speed = atomic_load_explicit(&axs_dialmate_animSpeed, memory_order_relaxed);
    if (!isfinite(speed) || speed <= 0.0 || fabs(speed - 1.0) < 0.001) return orig;
    return fmax(AxsDialMateAnimMinFactor, fmin(AxsDialMateAnimMaxFactor, orig / speed));
}

static BOOL axs_dialmate_methodReturnsDouble(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NO;
    char *retType = method_copyReturnType(method);
    if (!retType) return NO;
    BOOL isDouble = (retType[0] == 'd');
    free(retType);
    return isDouble;
}

static float (*axs_dialmate_origUIAnimationDragCoefficient)(void) = NULL;

static float axs_dialmate_hookedUIAnimationDragCoefficient(void) {
    float orig = axs_dialmate_origUIAnimationDragCoefficient ? axs_dialmate_origUIAnimationDragCoefficient() : 1.0f;
    if (!isfinite(orig) || orig <= 0.0f) return orig;
    if (!atomic_load_explicit(&axs_dialmate_animUIKit, memory_order_acquire)) return orig;
    double speed = atomic_load_explicit(&axs_dialmate_animSpeed, memory_order_relaxed);
    if (!isfinite(speed) || speed <= 0.0 || fabs(speed - 1.0) < 0.001) return orig;
    double scaled = (double)orig / speed;
    // Clamp to >= 0.2 to prevent iOS 16 layout/rotation/PiP glitches seen at near-zero drag coefficients.
    return (float)fmax(AxsDialMateAnimMinFactor, fmin(AxsDialMateAnimMaxFactor, scaled));
}

// Hook getters instead of setters so cached PTSettings instances respond live and restore immediately when toggled off.
%group AxsDialMateFluidResponse
%hook SBFFluidBehaviorSettings
- (double)response {
    return axs_dialmate_scaleTiming(%orig, AxsDialMateAnimMinResponse);
}
%end
%end

%group AxsDialMateFluidDamping
%hook SBFFluidBehaviorSettings
- (double)dampingRatio {
    double orig = %orig;
    if (atomic_load_explicit(&axs_dialmate_animNoBounce, memory_order_acquire) &&
        isfinite(orig) && orig > 0.0 && orig < 1.0) {
        return 1.0;
    }
    return orig;
}
%end
%end

%group AxsDialMateAnimationSettingsDuration
%hook SBFAnimationSettings
- (double)duration {
    return axs_dialmate_scaleTiming(%orig, AxsDialMateAnimMinDuration);
}
%end
%end

%group AxsDialMateAnimationFactoryFactor
%hook SBFAnimationFactorySettings
- (double)slowDownFactor {
    return axs_dialmate_scaleFactor(%orig);
}
%end
%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        [AxsDialMateConfig axs_dialmate_shared];
        axs_dialmate_refreshAnimationCache();

        [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *notification) {
            (void)notification;
            axs_dialmate_refreshAnimationCache();
        }];

        Class fluidCls = NSClassFromString(@"SBFFluidBehaviorSettings");
        if (axs_dialmate_methodReturnsDouble(fluidCls, @selector(response))) {
            %init(AxsDialMateFluidResponse, SBFFluidBehaviorSettings = fluidCls);
        }
        if (axs_dialmate_methodReturnsDouble(fluidCls, @selector(dampingRatio))) {
            %init(AxsDialMateFluidDamping, SBFFluidBehaviorSettings = fluidCls);
        }

        Class animSettingsCls = NSClassFromString(@"SBFAnimationSettings");
        if (axs_dialmate_methodReturnsDouble(animSettingsCls, @selector(duration))) {
            %init(AxsDialMateAnimationSettingsDuration, SBFAnimationSettings = animSettingsCls);
        }

        Class factorySettingsCls = NSClassFromString(@"SBFAnimationFactorySettings");
        if (axs_dialmate_methodReturnsDouble(factorySettingsCls, @selector(slowDownFactor))) {
            %init(AxsDialMateAnimationFactoryFactor, SBFAnimationFactorySettings = factorySettingsCls);
        }

        void *dragSym = dlsym(RTLD_DEFAULT, "UIAnimationDragCoefficient");
        if (dragSym) {
            MSHookFunction(dragSym,
                           (void *)axs_dialmate_hookedUIAnimationDragCoefficient,
                           (void **)&axs_dialmate_origUIAnimationDragCoefficient);
        }
    }
}
