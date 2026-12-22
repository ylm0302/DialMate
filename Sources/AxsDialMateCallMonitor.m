#import "AxsDialMateCallMonitor.h"
#import "AxsDialMateCallBlocker.h"
#import "AxsDialMateCallState.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecordOverlay.h"
#import "AxsDialMateRecordStore.h"
#import "AxsDialMateVibration.h"
#import <CallKit/CallKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <os/log.h>

@interface AxsDialMateCallMonitor () <CXCallObserverDelegate>
@property (nonatomic, strong) CXCallObserver *observer;
@property (nonatomic, strong) AxsDialMateCallState *states;
@property (nonatomic, strong) dispatch_queue_t callQueue;
@property (nonatomic, strong) NSMutableSet<NSString *> *connectedCallUUIDs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *callMetaCache;
- (void)axs_dialmate_handleExternalToggleRequest;
@end

static NSDictionary *axs_dialmate_metadataDictFromTUCall(TUCall *call, BOOL fallbackOutgoing) {
    NSString *callerName = @"";
    NSString *phoneNumber = @"";
    NSString *direction = fallbackOutgoing ? @"outgoing" : @"incoming";
    NSString *callSource = @"原生通话";

    if (call) {
        if ([call respondsToSelector:@selector(handle)] && call.handle.value.length) {
            phoneNumber = call.handle.value;
        }
        if ([call respondsToSelector:@selector(displayName)] && call.displayName.length) {
            callerName = call.displayName;
        } else if ([call respondsToSelector:@selector(displayContext)] && call.displayContext.name.length) {
            callerName = call.displayContext.name;
        } else if ([call respondsToSelector:@selector(callerNameFromNetwork)] && call.callerNameFromNetwork.length) {
            callerName = call.callerNameFromNetwork;
        }
        if ([call respondsToSelector:@selector(isOutgoing)]) {
            direction = call.isOutgoing ? @"outgoing" : @"incoming";
        }
        if ([call respondsToSelector:@selector(provider)] && call.provider) {
            NSString *provName = call.provider.localizedName ?: @"";
            NSString *provID = call.provider.identifier ?: @"";
            NSString *provBundle = call.provider.bundleIdentifier ?: @"";
            NSString *lower = [[NSString stringWithFormat:@"%@ %@ %@", provName, provID, provBundle] lowercaseString];
            if ([lower containsString:@"wechat"] || [lower containsString:@"xin"] || [lower containsString:@"微信"]) {
                callSource = @"微信 CallKit";
            } else if ([lower containsString:@"facetime"]) {
                callSource = @"FaceTime";
            } else if ([lower containsString:@"telephony"] || [lower containsString:@"mobilephone"] || !provName.length) {
                callSource = @"原生通话";
            } else {
                callSource = provName;
            }
        }
    }

    return @{
        @"callerName": callerName,
        @"phoneNumber": phoneNumber,
        @"direction": direction,
        @"callSource": callSource,
    };
}

static void axs_dialmate_inCallToggleNotifyCallback(CFNotificationCenterRef center, void *observer,
                                                    CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)name; (void)object; (void)info;
    AxsDialMateCallMonitor *mon = (__bridge AxsDialMateCallMonitor *)observer;
    [mon axs_dialmate_handleExternalToggleRequest];
}

@implementation AxsDialMateCallMonitor

+ (instancetype)axs_dialmate_start {
    static AxsDialMateCallMonitor *monitor;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        monitor = [[self alloc] init];
    });
    return monitor;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _callQueue = dispatch_queue_create("com.nelson.dialmate.calls", DISPATCH_QUEUE_SERIAL);
        _states = [[AxsDialMateCallState alloc] init];
        _connectedCallUUIDs = [NSMutableSet set];
        _callMetaCache = [NSMutableDictionary dictionary];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        axs_dialmate_inCallToggleNotifyCallback,
                                        (__bridge CFStringRef)AxsDialMateRecordToggleFromInCallNotify,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        // Observe TUCall status notifications to cache caller metadata safely without off-queue TUCallCenter queries.
        NSString *tuNoteName = @"TUCallCenterCallStatusChangedNotification";
        void *sym = dlsym(RTLD_DEFAULT, "TUCallCenterCallStatusChangedNotification");
        if (sym) {
            NSString *resolved = *(__unsafe_unretained NSString * const *)sym;
            if ([resolved isKindOfClass:[NSString class]] && resolved.length) tuNoteName = resolved;
        }
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_tuCallStatusChanged:)
                                                   name:tuNoteName
                                                 object:nil];

        // 首次获取 calls 可能阻塞，由专用队列完成。
        dispatch_async(_callQueue, ^{
            [AxsDialMateConfig axs_dialmate_shared];
            dispatch_async(dispatch_get_main_queue(), ^{
                [AxsDialMateRecordOverlay axs_dialmate_shared];
            });
            self.observer = [[CXCallObserver alloc] init];
            [self.observer setDelegate:self queue:self.callQueue];
            for (CXCall *call in self.observer.calls) {
                [self.states axs_dialmate_updateCall:call.UUID outgoing:call.isOutgoing
                    connected:call.hasConnected ended:call.hasEnded initial:YES];
                if (call.hasConnected && !call.hasEnded && call.UUID.UUIDString.length) {
                    [self.connectedCallUUIDs addObject:call.UUID.UUIDString];
                }
            }
            os_log(OS_LOG_DEFAULT, "[DialMate] 通话监测已启动");
        });
    }
    return self;
}

- (void)axs_dialmate_handleExternalToggleRequest {
    dispatch_async(self.callQueue, ^{
        AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
        if (![cfg axs_dialmate_isEnabled] || ![cfg axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO]) return;
        NSInteger fmtRaw = [[cfg axs_dialmate_valueForKey:@"recordFormat" defaultValue:@(0)] integerValue];
        AxsDialMateRecordFormat fmt = (fmtRaw >= 0 && fmtRaw <= 2)
            ? (AxsDialMateRecordFormat)fmtRaw : AxsDialMateRecordFormatStereoMP3;
        NSString *uuid = self.connectedCallUUIDs.anyObject ?: @"";
        [self axs_dialmate_fetchMetadataAsyncForUUID:uuid outgoing:NO completion:^(NSDictionary *meta) {
            axs_dialmate_sendToggleRecordingCommand(meta[@"callerName"], meta[@"phoneNumber"],
                                                    meta[@"direction"], meta[@"callSource"], fmt, uuid);
        }];
    });
}

- (void)axs_dialmate_tuCallStatusChanged:(NSNotification *)note {
    TUCall *call = [note.object isKindOfClass:NSClassFromString(@"TUCall")] ? (TUCall *)note.object : nil;
    if (!call) return;
    NSString *uuid = ([call respondsToSelector:@selector(callUUID)] && call.callUUID.length) ? call.callUUID : nil;
    if (!uuid.length) return;
    NSDictionary *meta = axs_dialmate_metadataDictFromTUCall(call, NO);
    int status = [call respondsToSelector:@selector(status)] ? call.status : 0;
    dispatch_async(self.callQueue, ^{
        if (status == 6) {
            // Keep cached metadata briefly until CXCallObserver processes end, prune if oversized.
            if (self.callMetaCache.count > 16) [self.callMetaCache removeAllObjects];
        } else {
            self.callMetaCache[uuid.uppercaseString] = meta;
        }
    });
}

- (void)axs_dialmate_fetchMetadataAsyncForUUID:(NSString *)uuid
                                      outgoing:(BOOL)outgoing
                                    completion:(void (^)(NSDictionary *meta))completion {
    if (!completion) return;
    NSDictionary *cached = uuid.length ? self.callMetaCache[uuid.uppercaseString] : nil;
    if (cached && ([cached[@"callerName"] length] > 0 || [cached[@"phoneNumber"] length] > 0)) {
        completion(cached);
        return;
    }

    // TUCallCenter asserts its own serial queue; ALWAYS dispatch onto center.queue before calling currentCalls.
    Class centerCls = NSClassFromString(@"TUCallCenter");
    TUCallCenter *center = [centerCls respondsToSelector:@selector(sharedInstance)]
        ? [centerCls sharedInstance] : nil;
    dispatch_queue_t tuQueue = (center && [center respondsToSelector:@selector(queue)] && center.queue)
        ? center.queue : dispatch_get_main_queue();

    dispatch_async(tuQueue, ^{
        NSArray<TUCall *> *calls = nil;
        if (center) {
            if ([center respondsToSelector:@selector(currentAudioAndVideoCalls)]) {
                calls = center.currentAudioAndVideoCalls;
            }
            if (!calls.count && [center respondsToSelector:@selector(currentCalls)]) {
                calls = center.currentCalls;
            }
        }
        TUCall *matched = nil;
        for (TUCall *c in calls) {
            if (uuid.length && [c respondsToSelector:@selector(callUUID)] &&
                [[c callUUID] caseInsensitiveCompare:uuid] == NSOrderedSame) {
                matched = c;
                break;
            }
        }
        if (!matched && calls.count > 0) matched = calls.firstObject;
        NSDictionary *meta = matched
            ? axs_dialmate_metadataDictFromTUCall(matched, outgoing)
            : (cached ?: @{
                @"callerName": @"",
                @"phoneNumber": @"",
                @"direction": outgoing ? @"outgoing" : @"incoming",
                @"callSource": @"原生通话",
            });
        completion(meta);
    });
}

- (void)axs_dialmate_handleCallRecordingForCall:(CXCall *)call
                                     eventKey:(NSString *)key
                                       config:(AxsDialMateConfig *)config {
    BOOL recordEnabled = [config axs_dialmate_isEnabled] &&
                         [config axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO];
    NSString *uuid = call.UUID.UUIDString ?: @"";

    BOOL connectedEvent = [key isEqualToString:@"isCallVibration"] || [key isEqualToString:@"inCallVibration"];
    BOOL endedEvent = [key isEqualToString:@"isOldVibration"] || [key isEqualToString:@"inCallOldVibration"];

    if (connectedEvent && uuid.length) {
        [self.connectedCallUUIDs addObject:uuid];
    } else if (endedEvent && uuid.length) {
        [self.connectedCallUUIDs removeObject:uuid];
        [self.callMetaCache removeObjectForKey:uuid.uppercaseString];
    }

    if (!recordEnabled) {
        if (endedEvent && self.connectedCallUUIDs.count == 0) {
            [[AxsDialMateRecordOverlay axs_dialmate_shared] axs_dialmate_updateActiveCall:NO
                                                                              callerName:nil
                                                                             phoneNumber:nil
                                                                               direction:nil
                                                                              callSource:nil
                                                                                callUUID:nil];
        }
        return;
    }

    if (connectedEvent) {
        NSInteger mode = [[config axs_dialmate_valueForKey:@"recordMode" defaultValue:@(0)] integerValue];
        NSInteger fmtRaw = [[config axs_dialmate_valueForKey:@"recordFormat" defaultValue:@(0)] integerValue];
        AxsDialMateRecordFormat fmt = (fmtRaw >= 0 && fmtRaw <= 2)
            ? (AxsDialMateRecordFormat)fmtRaw : AxsDialMateRecordFormatStereoMP3;

        [self axs_dialmate_fetchMetadataAsyncForUUID:uuid outgoing:call.isOutgoing completion:^(NSDictionary *meta) {
            NSString *callerName = meta[@"callerName"] ?: @"";
            NSString *phoneNumber = meta[@"phoneNumber"] ?: @"";
            NSString *direction = meta[@"direction"] ?: (call.isOutgoing ? @"outgoing" : @"incoming");
            NSString *callSource = meta[@"callSource"] ?: @"原生通话";

            [[AxsDialMateRecordOverlay axs_dialmate_shared] axs_dialmate_updateActiveCall:YES
                                                                              callerName:callerName
                                                                             phoneNumber:phoneNumber
                                                                               direction:direction
                                                                              callSource:callSource
                                                                                callUUID:uuid];

            if (mode == AxsDialMateRecordModeAuto) {
                axs_dialmate_sendStartRecordingCommand(callerName, phoneNumber, direction, callSource, fmt, uuid);
            }
        }];
    } else if (endedEvent) {
        if (self.connectedCallUUIDs.count == 0) {
            if (axs_dialmate_isRecordingActive(NULL)) {
                axs_dialmate_sendStopRecordingCommand();
            }
            [[AxsDialMateRecordOverlay axs_dialmate_shared] axs_dialmate_updateActiveCall:NO
                                                                              callerName:nil
                                                                             phoneNumber:nil
                                                                               direction:nil
                                                                              callSource:nil
                                                                                callUUID:nil];
        }
    }
}

- (void)callObserver:(CXCallObserver *)callObserver callChanged:(CXCall *)call {
    (void)callObserver;
    NSString *key = [self.states axs_dialmate_updateCall:call.UUID outgoing:call.isOutgoing
        connected:call.hasConnected ended:call.hasEnded initial:NO];
    if (!key) return;
    if ([AxsDialMateCallBlocker axs_dialmate_wasCallBlockedWithUUID:call.UUID.UUIDString]) return;
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (![config axs_dialmate_isEnabled]) return;

    [self axs_dialmate_handleCallRecordingForCall:call eventKey:key config:config];

    if ([config axs_dialmate_flagForKey:@"isVibration" defaultValue:YES] &&
        [config axs_dialmate_flagForKey:key defaultValue:YES]) {
        AxsDialMateVibrationLevel level = axs_dialmate_vibrationLevelFromValue(
            [config axs_dialmate_valueForKey:@"vibrationLevel" defaultValue:@(AxsDialMateVibrationLevelMedium)]);
        axs_dialmate_playVibration(level);
    }
    BOOL endedEvent = [key isEqualToString:@"isOldVibration"] || [key isEqualToString:@"inCallOldVibration"];
    if (endedEvent && [config axs_dialmate_flagForKey:@"isRetHome" defaultValue:NO]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIApplication *app = [UIApplication sharedApplication];
            if ([app respondsToSelector:@selector(_simulateHomeButtonPress)]) {
                [app _simulateHomeButtonPress];
            }
        });
    }
}

@end
