#import "AxsDialMateCallBlocker.h"
#import "AxsDialMateBlockedStore.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMateGuardDatabase.h"
#import "AxsDialMateLocationLookup.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <os/log.h>

static const int AxsDialMateTUCallStatusRinging = 4;
static const int AxsDialMateDisconnectReasonMissed = 0;
static const int AxsDialMateDisconnectReasonFiltered = 4;

@interface AxsDialMateCallBlocker ()
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *blockedUUIDs;
@property (nonatomic, strong) dispatch_queue_t lockQueue;
@end

@implementation AxsDialMateCallBlocker

+ (instancetype)axs_dialmate_start {
    static AxsDialMateCallBlocker *blocker;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blocker = [[self alloc] init];
    });
    return blocker;
}

+ (BOOL)axs_dialmate_wasCallBlockedWithUUID:(NSString *)uuidString {
    if (!uuidString.length) return NO;
    NSString *key = uuidString.uppercaseString;
    AxsDialMateCallBlocker *blocker = [self axs_dialmate_start];
    __block BOOL blocked = NO;
    dispatch_sync(blocker.lockQueue, ^{
        blocked = [blocker.blockedUUIDs containsObject:key];
    });
    return blocked;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _blockedUUIDs = [NSMutableOrderedSet orderedSet];
        _lockQueue = dispatch_queue_create("com.nelson.dialmate.blocker", DISPATCH_QUEUE_SERIAL);
        [AxsDialMateConfig axs_dialmate_shared];

        NSString *notificationName = @"TUCallCenterCallStatusChangedNotification";
        void *symbol = dlsym(RTLD_DEFAULT, "TUCallCenterCallStatusChangedNotification");
        if (symbol) {
            NSString *resolved = *(__unsafe_unretained NSString **)symbol;
            if ([resolved isKindOfClass:[NSString class]] && resolved.length) {
                notificationName = resolved;
            }
        }
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_callStatusChanged:)
                                                   name:notificationName
                                                 object:nil];
        // 在后台队列预热 TUCallCenter 单例并初始化本地 GuardDB 目录，不阻塞 SpringBoard 启动。
        dispatch_async(_lockQueue, ^{
            axs_dialmate_ensureGuardDatabaseDirectory(nil);
            Class centerClass = NSClassFromString(@"TUCallCenter");
            if ([centerClass respondsToSelector:@selector(sharedInstance)]) {
                (void)[centerClass sharedInstance];
            }
            os_log(OS_LOG_DEFAULT, "[DialMate] 来电拦截监听已启动");
        });
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)axs_dialmate_callStatusChanged:(NSNotification *)notification {
    TUCall *call = notification.object;
    if (!call) return;
    Class centerClass = NSClassFromString(@"TUCallCenter");
    TUCallCenter *center = [centerClass respondsToSelector:@selector(sharedInstance)]
        ? [centerClass sharedInstance] : nil;
    [self axs_dialmate_handleCall:call center:center];
}

- (NSString *)axs_dialmate_liveCallLabel:(TUCall *)call {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ([call respondsToSelector:@selector(displayContext)]) {
        TUCallDisplayContext *ctx = call.displayContext;
        if (ctx && [ctx respondsToSelector:@selector(callDirectoryLabel)] && ctx.callDirectoryLabel.length) {
            [parts addObject:ctx.callDirectoryLabel];
        }
    }
    if ([call respondsToSelector:@selector(callerNameFromNetwork)] && call.callerNameFromNetwork.length) {
        [parts addObject:call.callerNameFromNetwork];
    }
    if ([call respondsToSelector:@selector(localizedLabel)] && call.localizedLabel.length) {
        [parts addObject:call.localizedLabel];
    }
    return parts.count ? [parts componentsJoinedByString:@" "] : nil;
}

static id axs_dialmate_liveNotificationDispatcher(void) {
    UIApplication *app = [UIApplication sharedApplication];
    @try {
        id sbDispatcher = [app respondsToSelector:@selector(notificationDispatcher)]
            ? [app performSelector:@selector(notificationDispatcher)]
            : [app valueForKey:@"_notificationDispatcher"];
        if (sbDispatcher) {
            if ([sbDispatcher respondsToSelector:@selector(dispatcher)]) {
                id d = [sbDispatcher performSelector:@selector(dispatcher)];
                if (d) return d;
            }
            id d = [sbDispatcher valueForKey:@"_dispatcher"];
            if (d) return d;
        }
    } @catch (NSException *e) {
    }
    return nil;
}

- (BOOL)axs_dialmate_postNCNotificationWithID:(NSString *)reqID
                                        title:(NSString *)title
                                      message:(NSString *)message {
    Class reqCls = NSClassFromString(@"NCNotificationRequest");
    SEL factorySel = @selector(notificationRequestWithSectionId:notificationId:threadId:title:message:timestamp:destinations:);
    if (!reqCls || ![reqCls respondsToSelector:factorySel]) return NO;

    id dispatcher = axs_dialmate_liveNotificationDispatcher();
    if (!dispatcher || ![dispatcher respondsToSelector:@selector(postNotificationWithRequest:)]) return NO;

    NSSet<NSString *> *dests = [NSSet setWithObjects:
        @"BulletinDestinationBanner",
        @"BulletinDestinationLockScreen",
        @"BulletinDestinationNotificationCenter",
        nil];
    typedef id (*FactoryFn)(id, SEL, NSString *, NSString *, NSString *, NSString *, NSString *, NSDate *, NSSet *);
    id request = ((FactoryFn)objc_msgSend)(reqCls, factorySel,
                                           @"com.apple.mobilephone",
                                           reqID,
                                           @"com.nelson.dialmate.blocked",
                                           title,
                                           message,
                                           [NSDate date],
                                           dests);
    if (!request) return NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [dispatcher performSelector:@selector(postNotificationWithRequest:) withObject:request];
    });
    return YES;
}

- (void)axs_dialmate_postBlockedNotificationForNumber:(NSString *)number
                                               reason:(AxsDialMateBlockReason)reason
                                           guardMatch:(AxsDialMateGuardMatch *)match {
    // disconnectCall:withReason:0 已由系统原生累加未接来电角标，此处仅补发带骚扰分类明细的通知卡片，避免角标重复 +2。
    NSString *displayNum = number.length ? number : @"未知号码";
    NSString *loc = number.length ? axs_dialmate_locationForNumber(number) : nil;
    NSMutableArray<NSString *> *bodyParts = [NSMutableArray array];
    [bodyParts addObject:displayNum];
    if (loc.length) [bodyParts addObject:loc];
    if (match.label.length) {
        NSString *src = [match.sourceBundleID isEqualToString:match.databaseFileName]
            ? [NSString stringWithFormat:@"本地库(%@)", match.databaseFileName]
            : axs_dialmate_friendlyGuardNameForBundleID(match.sourceBundleID);
        [bodyParts addObject:[NSString stringWithFormat:@"%@：%@", src, match.label]];
    }

    NSString *title = [NSString stringWithFormat:@"未接来电 · 已拦截（%@）", axs_dialmate_blockReasonTitle(reason)];
    NSString *body = [bodyParts componentsJoinedByString:@"  "];
    NSString *reqID = [NSString stringWithFormat:@"nelson.dialmate.blocked.%@", NSUUID.UUID.UUIDString];

    if (![self axs_dialmate_postNCNotificationWithID:reqID title:title message:body]) {
        os_log(OS_LOG_DEFAULT, "[DialMate] 无法获取 NCNotificationDispatcher 投递拦截通知");
    }
}

- (AxsDialMateBlockReason)axs_dialmate_handleCall:(TUCall *)call center:(TUCallCenter *)center {
    if (!call || ![call respondsToSelector:@selector(status)] ||
        ![call respondsToSelector:@selector(isIncoming)] ||
        ![call respondsToSelector:@selector(isOutgoing)]) {
        return AxsDialMateBlockReasonNone;
    }
    if (call.status != AxsDialMateTUCallStatusRinging) return AxsDialMateBlockReasonNone;

    BOOL incoming = call.isIncoming;
    BOOL outgoing = call.isOutgoing;
    BOOL emergency = ([call respondsToSelector:@selector(isEmergency)] && call.isEmergency) ||
                     ([call respondsToSelector:@selector(isEmergencyCall)] && call.isEmergencyCall);

    NSString *uuid = [call respondsToSelector:@selector(callUUID)] ? call.callUUID.uppercaseString : nil;
    if (uuid.length) {
        __block BOOL alreadyBlocked = NO;
        dispatch_sync(self.lockQueue, ^{
            alreadyBlocked = [self.blockedUUIDs containsObject:uuid];
        });
        if (alreadyBlocked) return AxsDialMateBlockReasonNone;
    }

    NSString *number = nil;
    if ([call respondsToSelector:@selector(handle)]) {
        TUHandle *handle = call.handle;
        if ([handle respondsToSelector:@selector(value)] && [handle.value isKindOfClass:[NSString class]]) {
            number = handle.value;
        }
    }

    BOOL knownContact = NO;
    if ([call respondsToSelector:@selector(contactIdentifiers)] && call.contactIdentifiers.count > 0) {
        knownContact = YES;
    } else if ([call respondsToSelector:@selector(contactIdentifier)] && call.contactIdentifier.length > 0) {
        knownContact = YES;
    }

    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    BOOL enabled = [settings[@"enabled"] isKindOfClass:[NSNumber class]] && [settings[@"enabled"] boolValue];
    BOOL hookOn = [settings[@"isLanJieHook"] isKindOfClass:[NSNumber class]] && [settings[@"isLanJieHook"] boolValue];
    if (!enabled || !hookOn || !incoming || outgoing || emergency) {
        return AxsDialMateBlockReasonNone;
    }

    // 查询管家数据库（CallDirectory.db / 本地库）并结合系统实时来电标记。
    AxsDialMateGuardMatch *guardMatch = number.length ? axs_dialmate_lookupGuardNumber(number) : nil;
    NSString *liveLabel = [self axs_dialmate_liveCallLabel:call];
    NSString *combinedLabel = nil;
    if (guardMatch.label.length && liveLabel.length) {
        combinedLabel = [NSString stringWithFormat:@"%@ %@", guardMatch.label, liveLabel];
    } else {
        combinedLabel = guardMatch.label ?: liveLabel;
    }

    AxsDialMateBlockReason reason = axs_dialmate_evaluateCallBlockWithGuardLabel(
        settings, number, incoming, outgoing, emergency, knownContact,
        combinedLabel, guardMatch ? guardMatch.blockedByGuard : NO);
    if (reason == AxsDialMateBlockReasonNone) return AxsDialMateBlockReasonNone;

    if (uuid.length) {
        dispatch_sync(self.lockQueue, ^{
            [self.blockedUUIDs addObject:uuid];
            if (self.blockedUUIDs.count > 128) [self.blockedUUIDs removeObjectAtIndex:0];
        });
    }

    NSString *loc = number.length ? axs_dialmate_locationForNumber(number) : nil;
    NSString *guardSrc = nil;
    if (guardMatch.label.length) {
        guardSrc = [guardMatch.sourceBundleID isEqualToString:guardMatch.databaseFileName]
            ? guardMatch.databaseFileName
            : axs_dialmate_friendlyGuardNameForBundleID(guardMatch.sourceBundleID);
    }
    NSString *reasonTitle = axs_dialmate_blockReasonTitle(reason);
    NSTimeInterval blockedAt = [NSDate date].timeIntervalSince1970;
    dispatch_async(self.lockQueue, ^{
        axs_dialmate_appendBlockedCallRecord(uuid, number, loc, reasonTitle,
                                             guardMatch.label ?: liveLabel, guardSrc, blockedAt);
    });

    BOOL notifyAfterBlock = [settings[@"isBlockNotify"] isKindOfClass:[NSNumber class]]
        ? [settings[@"isBlockNotify"] boolValue] : YES;
    if (center) {
        if ([center respondsToSelector:@selector(disconnectCall:withReason:)]) {
            [center disconnectCall:call withReason:notifyAfterBlock
                ? AxsDialMateDisconnectReasonMissed
                : AxsDialMateDisconnectReasonFiltered];
        } else if ([center respondsToSelector:@selector(disconnectCall:)]) {
            [center disconnectCall:call];
        }
    }

    if (notifyAfterBlock) {
        [self axs_dialmate_postBlockedNotificationForNumber:number reason:reason guardMatch:guardMatch];
    }

    os_log(OS_LOG_DEFAULT, "[DialMate] 已拦截来电（%{public}@，通知=%d）",
           axs_dialmate_blockReasonTitle(reason), notifyAfterBlock);
    return reason;
}

@end
