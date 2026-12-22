#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"

@interface AxsDialMateConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
- (void)axs_dialmate_reload;
@end

static void axs_dialmate_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    AxsDialMateConfig *config = (__bridge AxsDialMateConfig *)observer;
    [config axs_dialmate_requestReload];
}

@implementation AxsDialMateConfig

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.nelson.dialmate.preferences", DISPATCH_QUEUE_SERIAL);
        [self axs_dialmate_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axs_dialmate_preferencesDidChange,
            (__bridge CFStringRef)AxsDialMatePreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        [self axs_dialmate_requestReload];
    }
    return self;
}

- (void)axs_dialmate_requestReload {
    dispatch_async(self.reloadQueue, ^{ [self axs_dialmate_reload]; });
}

- (void)axs_dialmate_reload {
    self.snapshot = axs_dialmate_readPreferences();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AxsDialMatePreferencesChanged object:self];
    });
}

- (NSDictionary *)axs_dialmate_snapshot {
    return self.snapshot ?: @{};
}

- (id)axs_dialmate_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (BOOL)axs_dialmate_isEnabled {
    return [self axs_dialmate_flagForKey:@"enabled" defaultValue:NO];
}

- (BOOL)axs_dialmate_flagForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    id value = self.snapshot[key];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : defaultValue;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
