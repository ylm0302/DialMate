#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateVibration.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL axs_dialmate_sysFlagEnabled(NSString *key) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] && [config axs_dialmate_flagForKey:key defaultValue:NO];
}

static NSString *axs_dialmate_objectIvarString(id obj, const char *ivarName) {
    if (!obj || !ivarName) return nil;
    Ivar ivar = class_getInstanceVariable([obj class], ivarName);
    if (!ivar) return nil;
    const char *enc = ivar_getTypeEncoding(ivar);
    if (!enc || enc[0] != '@') return nil;
    id val = object_getIvar(obj, ivar);
    return [val isKindOfClass:[NSString class]] ? (NSString *)val : nil;
}

static BOOL axs_dialmate_suppressPasteUserNotificationAlert(id alertItem) {
    if (!alertItem || !axs_dialmate_sysFlagEnabled(@"isDisablePasteAlert")) return NO;
    static Class userNotifCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        userNotifCls = NSClassFromString(@"SBUserNotificationAlert");
    });
    if (!userNotifCls || ![alertItem isKindOfClass:userNotifCls]) return NO;

    NSString *source = axs_dialmate_objectIvarString(alertItem, "_alertSource");
    if (![source isEqualToString:@"pasted"]) return NO;

    if ([alertItem respondsToSelector:@selector(_setActivated:)]) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(alertItem, @selector(_setActivated:), NO);
    }
    if ([alertItem respondsToSelector:@selector(_sendResponseAndCleanUp:)]) {
        // 与 NoPasteAlerts16 一致，向 SBUserNotificationAlert 发送响应并清理。
        ((void(*)(id, SEL, int))objc_msgSend)(alertItem, @selector(_sendResponseAndCleanUp:), 1);
    }
    return YES;
}

static BOOL axs_dialmate_isPastePresentable(id presentable) {
    if (!presentable) return NO;
    if ([presentable respondsToSelector:@selector(requesterIdentifier)]) {
        NSString *requester = [presentable requesterIdentifier];
        if ([requester isKindOfClass:[NSString class]] &&
            [requester rangeOfString:@"paste" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    if ([presentable respondsToSelector:@selector(requestIdentifier)]) {
        NSString *request = [presentable requestIdentifier];
        if ([request isKindOfClass:[NSString class]] &&
            [request rangeOfString:@"paste" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    NSString *clsName = NSStringFromClass([presentable class]);
    return [clsName rangeOfString:@"Paste" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static WFClient *axs_dialmate_wifiClientFromMonitor(id monitor) {
    if (monitor && [monitor respondsToSelector:@selector(client)]) {
        WFClient *client = [(WFWiFiStateMonitor *)monitor client];
        if (client) return client;
    }
    Class clientCls = NSClassFromString(@"WFClient");
    return [clientCls respondsToSelector:@selector(sharedInstance)] ? [clientCls sharedInstance] : nil;
}

static BOOL axs_dialmate_powerOffWifiCompletely(id monitor) {
    Class sbWifiCls = NSClassFromString(@"SBWiFiManager");
    SBWiFiManager *sbWifi = (sbWifiCls && [sbWifiCls respondsToSelector:@selector(sharedInstance)])
        ? [sbWifiCls sharedInstance] : nil;
    if (sbWifi && [sbWifi respondsToSelector:@selector(setWiFiEnabled:)]) {
        [sbWifi setWiFiEnabled:NO];
        return YES;
    }
    WFClient *client = axs_dialmate_wifiClientFromMonitor(monitor);
    if (client && [client respondsToSelector:@selector(setPowered:)]) {
        [client setPowered:NO];
        return YES;
    }
    return NO;
}

static BOOL axs_dialmate_shouldPowerOffWifi(id monitor) {
    if (!axs_dialmate_sysFlagEnabled(@"isCloseWifi")) return NO;
    if (monitor && [monitor respondsToSelector:@selector(state)]) {
        NSInteger state = [(WFWiFiStateMonitor *)monitor state];
        // iOS 16 WFWiFiStateMonitor: 3=power-on, 4=associated (enabled states)
        if (state != 3 && state != 4) return NO;
    } else {
        Class sbWifiCls = NSClassFromString(@"SBWiFiManager");
        SBWiFiManager *sbWifi = (sbWifiCls && [sbWifiCls respondsToSelector:@selector(sharedInstance)])
            ? [sbWifiCls sharedInstance] : nil;
        if (!sbWifi || ![sbWifi respondsToSelector:@selector(wiFiEnabled)] || ![sbWifi wiFiEnabled]) {
            return NO;
        }
    }
    return axs_dialmate_powerOffWifiCompletely(monitor);
}

static BOOL axs_dialmate_isGameGenreString(NSString *genre) {
    if (![genre isKindOfClass:[NSString class]] || !genre.length) return NO;
    return [genre rangeOfString:@"游戏" options:NSCaseInsensitiveSearch].location != NSNotFound ||
           [genre rangeOfString:@"game" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL axs_dialmate_isGameGenreID(uint64_t gid) {
    return gid == 6014 || (gid >= 7001 && gid <= 7019);
}

static BOOL axs_dialmate_detectGameBundleIdentifier(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || !bundleID.length) return NO;
    if ([bundleID hasPrefix:@"com.apple."]) return NO;

    NSURL *bundleURL = nil;

    Class recCls = NSClassFromString(@"LSApplicationRecord");
    if (recCls && [recCls instancesRespondToSelector:@selector(initWithBundleIdentifier:allowPlaceholder:error:)]) {
        @try {
            NSError *err = nil;
            id rec = ((id(*)(id, SEL, id, BOOL, NSError **))objc_msgSend)(
                [recCls alloc], @selector(initWithBundleIdentifier:allowPlaceholder:error:), bundleID, NO, &err);
            if (rec) {
                if ([rec respondsToSelector:@selector(URL)]) {
                    bundleURL = ((id(*)(id, SEL))objc_msgSend)(rec, @selector(URL));
                }
                id meta = [rec respondsToSelector:@selector(iTunesMetadata)]
                    ? ((id(*)(id, SEL))objc_msgSend)(rec, @selector(iTunesMetadata)) : nil;
                if (meta) {
                    if ([meta respondsToSelector:@selector(genreIdentifier)]) {
                        uint64_t gid = ((uint64_t(*)(id, SEL))objc_msgSend)(meta, @selector(genreIdentifier));
                        if (axs_dialmate_isGameGenreID(gid)) return YES;
                    }
                    if ([meta respondsToSelector:@selector(genre)]) {
                        NSString *g = ((id(*)(id, SEL))objc_msgSend)(meta, @selector(genre));
                        if (axs_dialmate_isGameGenreString(g)) return YES;
                    }
                    if ([meta respondsToSelector:@selector(isGameCenterEnabled)]) {
                        BOOL gc = ((BOOL(*)(id, SEL))objc_msgSend)(meta, @selector(isGameCenterEnabled));
                        if (gc) return YES;
                    }
                }
            }
        } @catch (NSException *e) {
            (void)e;
        }
    }

    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (proxyCls && [proxyCls respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
        @try {
            id proxy = ((id(*)(id, SEL, id))objc_msgSend)(proxyCls, @selector(applicationProxyForIdentifier:), bundleID);
            if (proxy) {
                if (!bundleURL && [proxy respondsToSelector:@selector(bundleURL)]) {
                    bundleURL = ((id(*)(id, SEL))objc_msgSend)(proxy, @selector(bundleURL));
                }
                if ([proxy respondsToSelector:@selector(genreID)]) {
                    NSNumber *gidNum = ((id(*)(id, SEL))objc_msgSend)(proxy, @selector(genreID));
                    if ([gidNum isKindOfClass:[NSNumber class]] && axs_dialmate_isGameGenreID(gidNum.unsignedLongLongValue)) {
                        return YES;
                    }
                }
                if ([proxy respondsToSelector:@selector(genre)]) {
                    NSString *g = ((id(*)(id, SEL))objc_msgSend)(proxy, @selector(genre));
                    if (axs_dialmate_isGameGenreString(g)) return YES;
                }
                if ([proxy respondsToSelector:@selector(isGameCenterEnabled)]) {
                    BOOL gc = ((BOOL(*)(id, SEL))objc_msgSend)(proxy, @selector(isGameCenterEnabled));
                    if (gc) return YES;
                }
            }
        } @catch (NSException *e) {
            (void)e;
        }
    }

    if (bundleURL) {
        BOOL hasMetal = NO;
        BOOL statusBarHidden = NO;
        BOOL landscapeOnly = NO;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[bundleURL URLByAppendingPathComponent:@"Info.plist"]];
        if ([info isKindOfClass:[NSDictionary class]]) {
            NSString *cat = info[@"LSApplicationCategoryType"];
            if ([cat isKindOfClass:[NSString class]] &&
                [cat rangeOfString:@"games" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return YES;
            }
            if ([info[@"GCSupportsControllerUserInteraction"] boolValue]) return YES;
            NSArray *gcCtrls = info[@"GCSupportedGameControllers"];
            if ([gcCtrls isKindOfClass:[NSArray class]] && gcCtrls.count > 0) return YES;

            NSArray *orients = info[@"UISupportedInterfaceOrientations"];
            if ([orients isKindOfClass:[NSArray class]] && orients.count > 0) {
                BOOL anyPortrait = NO, anyLandscape = NO;
                for (id item in orients) {
                    if (![item isKindOfClass:[NSString class]]) continue;
                    if ([item containsString:@"Portrait"]) anyPortrait = YES;
                    if ([item containsString:@"Landscape"]) anyLandscape = YES;
                }
                landscapeOnly = (anyLandscape && !anyPortrait);
            }
            id caps = info[@"UIRequiredDeviceCapabilities"];
            hasMetal = ([caps isKindOfClass:[NSArray class]] && [caps containsObject:@"metal"]) ||
                       ([caps isKindOfClass:[NSDictionary class]] && [caps[@"metal"] boolValue]);
            statusBarHidden = [info[@"UIStatusBarHidden"] boolValue];
            if (landscapeOnly && (hasMetal || statusBarHidden)) {
                return YES;
            }
        }

        // Only use embedded game engine frameworks when the app also requires Metal (avoids false positives on
        // chat/super-apps like QQ that bundle Unity/Unreal for optional 3D avatars or mini-programs).
        if (hasMetal) {
            NSString *fwDir = [bundleURL.path stringByAppendingPathComponent:@"Frameworks"];
            NSArray<NSString *> *fws = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:fwDir error:nil];
            for (NSString *fw in fws) {
                NSString *lower = fw.lowercaseString;
                if ([lower isEqualToString:@"unityframework.framework"] ||
                    [lower containsString:@"unity"] ||
                    [lower hasPrefix:@"unreal"] ||
                    [lower hasPrefix:@"ue4"] ||
                    [lower hasPrefix:@"ue5"] ||
                    [lower hasPrefix:@"cocos"] ||
                    [lower hasPrefix:@"godot"] ||
                    [lower isEqualToString:@"gcloud.framework"] ||
                    [lower isEqualToString:@"gcloudcore.framework"] ||
                    [lower hasPrefix:@"gvoice"] ||
                    [lower isEqualToString:@"tersafe.framework"] ||
                    [lower hasPrefix:@"tgpa_"] ||
                    [lower isEqualToString:@"crashsight.framework"] ||
                    [lower hasPrefix:@"fmod"] ||
                    [lower hasPrefix:@"wwise"]) {
                    return YES;
                }
            }
        }
    }

    return NO;
}

@interface AxsDialMateDoubleExitGuard : NSObject
@property (nonatomic) NSTimeInterval lastAttemptTime;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *gameCache;
+ (instancetype)axs_dialmate_shared;
- (BOOL)axs_dialmate_shouldAllowHomeGesture;
@end

@implementation AxsDialMateDoubleExitGuard

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateDoubleExitGuard *guard;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        guard = [[self alloc] init];
    });
    return guard;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _gameCache = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)axs_dialmate_isGameApp:(id)frontApp {
    if (!frontApp || ![frontApp respondsToSelector:@selector(bundleIdentifier)]) return NO;
    NSString *bundleID = [frontApp bundleIdentifier];
    if (![bundleID isKindOfClass:[NSString class]] || !bundleID.length) return NO;
    NSNumber *cached = self.gameCache[bundleID];
    if (cached != nil) return cached.boolValue;
    BOOL isGame = axs_dialmate_detectGameBundleIdentifier(bundleID);
    if (self.gameCache.count > 128) [self.gameCache removeAllObjects];
    self.gameCache[bundleID] = @(isGame);
    return isGame;
}

- (BOOL)axs_dialmate_shouldAllowHomeGesture {
    if (!axs_dialmate_sysFlagEnabled(@"isDoubleExitApp")) return YES;
    UIApplication *app = [UIApplication sharedApplication];
    id frontApp = [app respondsToSelector:@selector(_accessibilityFrontMostApplication)]
        ? [app _accessibilityFrontMostApplication] : nil;
    if (!frontApp) return YES;
    if (![self axs_dialmate_isGameApp:frontApp]) return YES;

    Class coordCls = NSClassFromString(@"SBMainSwitcherControllerCoordinator");
    SBMainSwitcherControllerCoordinator *coord =
        (coordCls && [coordCls respondsToSelector:@selector(sharedInstanceIfExists)])
            ? [coordCls sharedInstanceIfExists] : nil;
    if (coord && [coord respondsToSelector:@selector(isAnySwitcherVisible)] && [coord isAnySwitcherVisible]) {
        return YES;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.lastAttemptTime > 0 && (now - self.lastAttemptTime) <= 2.0) {
        self.lastAttemptTime = 0;
        return YES;
    }
    self.lastAttemptTime = now;
    axs_dialmate_playVibration(AxsDialMateVibrationLevelLow);
    return NO;
}

@end

@interface AxsDialMateSwitcherKiller : NSObject
@property (nonatomic, weak) SBFluidSwitcherViewController *activeSwitcher;
@property (nonatomic) NSTimeInterval lastKillTime;
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_killAllAppsFromContainer:(id)container;
@end

@implementation AxsDialMateSwitcherKiller

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateSwitcherKiller *killer;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        killer = [[self alloc] init];
    });
    return killer;
}

- (SBFluidSwitcherViewController *)axs_dialmate_resolveSwitcherFromContainer:(id)container {
    Class switcherCls = NSClassFromString(@"SBFluidSwitcherViewController");
    if (container && [container respondsToSelector:@selector(delegate)]) {
        id del = [container delegate];
        if (switcherCls && [del isKindOfClass:switcherCls]) return (SBFluidSwitcherViewController *)del;
    }
    if ([container isKindOfClass:[UIResponder class]]) {
        for (UIResponder *r = ((UIResponder *)container).nextResponder; r; r = r.nextResponder) {
            if (switcherCls && [r isKindOfClass:switcherCls]) return (SBFluidSwitcherViewController *)r;
        }
    }
    return self.activeSwitcher;
}

- (NSArray<SBAppLayout *> *)axs_dialmate_layoutsForSwitcher:(SBFluidSwitcherViewController *)vc {
    if (!vc) return @[];
    @try {
        if ([vc respondsToSelector:@selector(appLayouts)]) {
            NSArray<SBAppLayout *> *layouts = vc.appLayouts;
            if ([layouts isKindOfClass:[NSArray class]]) return layouts;
        }
        id ds = [vc respondsToSelector:@selector(dataSource)] ? vc.dataSource : nil;
        if (ds && [ds respondsToSelector:@selector(appLayoutsForSwitcherContentController:)]) {
            NSArray<SBAppLayout *> *layouts = [ds appLayoutsForSwitcherContentController:vc];
            if ([layouts isKindOfClass:[NSArray class]]) return layouts;
        }
    } @catch (NSException *exception) {
        return @[];
    }
    return @[];
}

- (void)axs_dialmate_killAllAppsFromContainer:(id)container {
    if (!axs_dialmate_sysFlagEnabled(@"isKillAllApp")) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.lastKillTime > 0 && (now - self.lastKillTime) < 0.45) return;

    SBFluidSwitcherViewController *vc = [self axs_dialmate_resolveSwitcherFromContainer:container];
    if (!vc) return;
    NSArray<SBAppLayout *> *layouts = [[self axs_dialmate_layoutsForSwitcher:vc] copy];
    if (!layouts.count) return;

    id coordinator = nil;
    if ([vc respondsToSelector:@selector(delegate)] &&
        [vc.delegate respondsToSelector:@selector(_removeAppLayout:forReason:)]) {
        coordinator = vc.delegate;
    }
    if (!coordinator) {
        Class coordCls = NSClassFromString(@"SBMainSwitcherControllerCoordinator");
        if (coordCls && [coordCls respondsToSelector:@selector(sharedInstanceIfExists)]) {
            coordinator = [coordCls sharedInstanceIfExists];
        }
    }

    self.lastKillTime = now;
    axs_dialmate_playVibration(AxsDialMateVibrationLevelMedium);

    @try {
        for (SBAppLayout *layout in layouts) {
            if ([layout respondsToSelector:@selector(type)] && layout.type != 0) continue;
            if (coordinator && [coordinator respondsToSelector:@selector(_removeAppLayout:forReason:)]) {
                [coordinator _removeAppLayout:layout forReason:1];
            } else if ([vc respondsToSelector:@selector(_itemContainerForAppLayoutIfExists:)] &&
                       [vc respondsToSelector:@selector(killContainer:forReason:)]) {
                SBFluidSwitcherItemContainer *item = [vc _itemContainerForAppLayoutIfExists:layout];
                if (item) [vc killContainer:item forReason:1];
            }
        }
    } @catch (NSException *exception) {
    }
}

@end

%group AxsDialMateLowPowerAutoLock
%hook SBIdleTimerDescriptorFactory
- (BOOL)updateIdleTimerSettingsForBatterySaverMode:(id)arg1 {
    if (axs_dialmate_sysFlagEnabled(@"isAllowLowPowerAutoLock")) {
        return NO;
    }
    return %orig;
}
%end
%end

%group AxsDialMatePasteAlertItem
%hook SBAlertItem
+ (void)activateAlertItem:(id)item {
    if (axs_dialmate_suppressPasteUserNotificationAlert(item)) {
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMatePasteAlertItemsController
%hook SBAlertItemsController
- (void)activateAlertItem:(id)item {
    if (axs_dialmate_suppressPasteUserNotificationAlert(item)) {
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMatePasteBanner
%hook BNBannerController
- (BOOL)postPresentable:(id)presentable withOptions:(NSUInteger)options userInfo:(id)userInfo error:(NSError **)error {
    if (axs_dialmate_sysFlagEnabled(@"isDisablePasteAlert") &&
        axs_dialmate_isPastePresentable(presentable)) {
        return YES;
    }
    return %orig;
}
%end
%end

%group AxsDialMateCCWifi
%hook CCUIConnectivityWifiViewController
- (void)_toggleState {
    if (axs_dialmate_sysFlagEnabled(@"isCloseWifi")) {
        CCUIConnectivityWifiViewController *vc = (CCUIConnectivityWifiViewController *)self;
        BOOL isActive = [vc respondsToSelector:@selector(_currentState)] &&
                        [vc respondsToSelector:@selector(_enabledForState:)] &&
                        [vc _enabledForState:[vc _currentState]];
        if (isActive) {
            id monitor = nil;
            @try { monitor = [vc valueForKey:@"_stateMonitor"]; } @catch (NSException *e) {}
            if (axs_dialmate_powerOffWifiCompletely(monitor)) {
                return;
            }
        }
    }
    %orig;
}
%end
%end

%group AxsDialMateCloseWifi
%hook WFControlCenterStateMonitor
- (void)performAction {
    if (axs_dialmate_shouldPowerOffWifi(self)) return;
    %orig;
}
- (void)_performAction:(NSInteger)action {
    if (axs_dialmate_shouldPowerOffWifi(self)) return;
    %orig;
}
- (void)performAction:(void (^)(void))completion {
    if (axs_dialmate_shouldPowerOffWifi(self)) {
        if (completion) completion();
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateCCBT
%hook CCUIConnectivityBluetoothViewController
- (void)_toggleState {
    if (axs_dialmate_sysFlagEnabled(@"isCloseBT")) {
        CCUIConnectivityBluetoothViewController *vc = (CCUIConnectivityBluetoothViewController *)self;
        BluetoothManager *bt = nil;
        @try { bt = [vc valueForKey:@"_bluetoothManager"]; } @catch (NSException *e) {}
        if (!bt) {
            Class btCls = NSClassFromString(@"BluetoothManager");
            if (btCls && [btCls respondsToSelector:@selector(sharedInstance)]) bt = [btCls sharedInstance];
        }
        BOOL isActive = [vc respondsToSelector:@selector(_currentState)] &&
                        [vc respondsToSelector:@selector(_enabledForState:)] &&
                        [vc _enabledForState:[vc _currentState]];
        if (bt && isActive && [bt respondsToSelector:@selector(setPowered:)]) {
            [bt setPowered:NO];
            if ([bt respondsToSelector:@selector(setEnabled:)]) [bt setEnabled:NO];
            return;
        }
    }
    %orig;
}
%end
%end

%group AxsDialMateDoubleExit
%hook SBGrabberTongue
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    BOOL allowed = %orig;
    if (!allowed || !axs_dialmate_sysFlagEnabled(@"isDoubleExitApp")) {
        return allowed;
    }
    // Scope strictly to SBFluidSwitcherGestureManager.deckGrabberTongue (bottom-edge app exit / switcher),
    // never affecting Control Center, Notification Center, or Lock Screen gestures.
    id del = [self respondsToSelector:@selector(delegate)] ? ((SBGrabberTongue *)self).delegate : nil;
    Class mgrCls = NSClassFromString(@"SBFluidSwitcherGestureManager");
    if (!mgrCls || ![del isKindOfClass:mgrCls] ||
        ![del respondsToSelector:@selector(deckGrabberTongue)] ||
        [(SBFluidSwitcherGestureManager *)del deckGrabberTongue] != (SBGrabberTongue *)self) {
        return allowed;
    }
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        return allowed;
    }
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    UIView *coordView = pan.view;
    CGPoint vel = [pan velocityInView:coordView];
    CGPoint trans = [pan translationInView:coordView];
    // Allow horizontal bottom-bar quick app switching without requiring double swipe.
    if (fabs(vel.x) > fabs(vel.y) * 1.35 && fabs(trans.x) > fabs(trans.y) * 1.35) {
        return allowed;
    }
    if (![AxsDialMateDoubleExitGuard.axs_dialmate_shared axs_dialmate_shouldAllowHomeGesture]) {
        return NO;
    }
    return allowed;
}
%end
%end

%group AxsDialMateSwitcherTrack
%hook SBFluidSwitcherViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    AxsDialMateSwitcherKiller.axs_dialmate_shared.activeSwitcher = (SBFluidSwitcherViewController *)self;
}
- (void)viewWillDisappear:(BOOL)animated {
    if (AxsDialMateSwitcherKiller.axs_dialmate_shared.activeSwitcher == self) {
        AxsDialMateSwitcherKiller.axs_dialmate_shared.activeSwitcher = nil;
    }
    %orig;
}
%end
%end

%group AxsDialMatePullDownKillAll
%hook SBFluidSwitcherItemContainer
- (BOOL)_scrollViewShouldPanGestureTryToBegin:(UIPanGestureRecognizer *)gesture {
    BOOL allowed = %orig;
    if (!allowed && axs_dialmate_sysFlagEnabled(@"isKillAllApp") &&
        [gesture isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint v = [gesture velocityInView:(UIView *)self];
        if (v.y > 0.0 && fabs(v.y) > fabs(v.x)) {
            return YES;
        }
    }
    return allowed;
}
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(CGPoint *)targetContentOffset {
    BOOL shouldKillAll = NO;
    if (axs_dialmate_sysFlagEnabled(@"isKillAllApp") && scrollView) {
        UIView *coordView = scrollView.window ?: (UIView *)self;
        CGPoint trans = [scrollView.panGestureRecognizer translationInView:coordView];
        CGFloat restY = [self respondsToSelector:@selector(_contentOffsetAtRest)]
            ? [(SBFluidSwitcherItemContainer *)self _contentOffsetAtRest].y : 0.0;
        CGFloat offsetPull = restY - scrollView.contentOffset.y;
        CGFloat pullDown = MAX(trans.y, offsetPull);
        if (pullDown >= 50.0 && fabs(trans.x) < 60.0) {
            shouldKillAll = YES;
        }
    }
    %orig;
    if (shouldKillAll) {
        __weak id weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [AxsDialMateSwitcherKiller.axs_dialmate_shared axs_dialmate_killAllAppsFromContainer:weakSelf];
        });
    }
}
%end
%end

static BOOL axs_dialmate_installConnectivityHooksIfNeeded(void) {
    static BOOL installed = NO;
    if (installed) return YES;
    if (!axs_dialmate_sysFlagEnabled(@"isCloseWifi") && !axs_dialmate_sysFlagEnabled(@"isCloseBT")) {
        return NO;
    }
    installed = YES;

    // 仅在启用「彻底关 Wi-Fi/蓝牙」时按需加载控制中心与无线私有框架，避免空闲启动开销。
    dlopen("/System/Library/PrivateFrameworks/WiFiKit.framework/WiFiKit", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    dlopen("/System/Library/ControlCenter/Bundles/ConnectivityModule.bundle/ConnectivityModule", RTLD_NOW);

    Class ccWifiCls = NSClassFromString(@"CCUIConnectivityWifiViewController");
    if (ccWifiCls && class_getInstanceMethod(ccWifiCls, @selector(_toggleState))) {
        %init(AxsDialMateCCWifi, CCUIConnectivityWifiViewController = ccWifiCls);
    }

    Class wifiMonCls = NSClassFromString(@"WFControlCenterStateMonitor");
    if (wifiMonCls && class_getInstanceMethod(wifiMonCls, @selector(_performAction:))) {
        %init(AxsDialMateCloseWifi, WFControlCenterStateMonitor = wifiMonCls);
    }

    Class ccBtCls = NSClassFromString(@"CCUIConnectivityBluetoothViewController");
    if (ccBtCls && class_getInstanceMethod(ccBtCls, @selector(_toggleState))) {
        %init(AxsDialMateCCBT, CCUIConnectivityBluetoothViewController = ccBtCls);
    }
    return YES;
}

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        [AxsDialMateConfig axs_dialmate_shared];

        if (!axs_dialmate_installConnectivityHooksIfNeeded()) {
            __block id connObserver = nil;
            connObserver = [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
                                                                           object:nil
                                                                            queue:NSOperationQueue.mainQueue
                                                                       usingBlock:^(NSNotification *note) {
                (void)note;
                if (axs_dialmate_installConnectivityHooksIfNeeded() && connObserver) {
                    [NSNotificationCenter.defaultCenter removeObserver:connObserver];
                    connObserver = nil;
                }
            }];
        }

        Class idleTimerFactoryCls = NSClassFromString(@"SBIdleTimerDescriptorFactory");
        if (idleTimerFactoryCls &&
            class_getInstanceMethod(idleTimerFactoryCls, @selector(updateIdleTimerSettingsForBatterySaverMode:))) {
            %init(AxsDialMateLowPowerAutoLock, SBIdleTimerDescriptorFactory = idleTimerFactoryCls);
        }

        Class alertItemCls = NSClassFromString(@"SBAlertItem");
        if (alertItemCls && class_getClassMethod(alertItemCls, @selector(activateAlertItem:))) {
            %init(AxsDialMatePasteAlertItem, SBAlertItem = alertItemCls);
        }
        Class alertItemsCtrlCls = NSClassFromString(@"SBAlertItemsController");
        if (alertItemsCtrlCls && class_getInstanceMethod(alertItemsCtrlCls, @selector(activateAlertItem:))) {
            %init(AxsDialMatePasteAlertItemsController, SBAlertItemsController = alertItemsCtrlCls);
        }

        Class bannerCls = NSClassFromString(@"BNBannerController");
        if (bannerCls && class_getInstanceMethod(bannerCls, @selector(postPresentable:withOptions:userInfo:error:))) {
            %init(AxsDialMatePasteBanner, BNBannerController = bannerCls);
        }

        Class grabberTongueCls = NSClassFromString(@"SBGrabberTongue");
        if (grabberTongueCls && class_getInstanceMethod(grabberTongueCls, @selector(gestureRecognizerShouldBegin:))) {
            %init(AxsDialMateDoubleExit, SBGrabberTongue = grabberTongueCls);
        }

        Class switcherCls = NSClassFromString(@"SBFluidSwitcherViewController");
        if (switcherCls && class_getInstanceMethod(switcherCls, @selector(viewDidAppear:))) {
            %init(AxsDialMateSwitcherTrack, SBFluidSwitcherViewController = switcherCls);
        }

        Class containerCls = NSClassFromString(@"SBFluidSwitcherItemContainer");
        if (containerCls &&
            class_getInstanceMethod(containerCls, @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:))) {
            %init(AxsDialMatePullDownKillAll, SBFluidSwitcherItemContainer = containerCls);
        }
    }
}
