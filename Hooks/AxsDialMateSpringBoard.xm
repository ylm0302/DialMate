#import "AxsDialMateConfig.h"
#import "AxsDialMatePowerMenu.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateUnknownPartHelper.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static char axs_dialmate_doubleTapKey;
static char axs_dialmate_longPressPowerKey;
static char axs_dialmate_didHideKey;
static char axs_dialmate_didHideSearchKey;
static char axs_dialmate_didTransFolderKey;
static CFTimeInterval axs_dialmate_suppressEditingUntil = 0;
static BOOL axs_dialmate_hookedEditingGesture = NO;

static BOOL axs_dialmate_flagEnabled(NSString *key) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] && [config axs_dialmate_flagForKey:key defaultValue:NO];
}

static _Atomic(NSUInteger) axs_dialmate_cachedRepairBadgeCount = 0;
static int axs_dialmate_sbPrefsBadgeToken = NOTIFY_TOKEN_INVALID;
static dispatch_queue_t axs_dialmate_repairBadgeQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.nelson.dialmate.unknownpart.badge", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void axs_dialmate_notifyPreferencesIconBadgeDidChange(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        Class icCls = NSClassFromString(@"SBIconController");
        if (!icCls || ![icCls respondsToSelector:@selector(sharedInstance)]) return;
        id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
        if (!ic || ![ic respondsToSelector:@selector(model)]) return;
        id model = ((id(*)(id, SEL))objc_msgSend)(ic, @selector(model));
        SEL iconSel = @selector(expectedIconForDisplayIdentifier:);
        if (!model || ![model respondsToSelector:iconSel]) return;
        id icon = ((id(*)(id, SEL, id))objc_msgSend)(model, iconSel, @"com.apple.Preferences");
        if (!icon) return;
        SEL noteSel = @selector(noteBadgeDidChange);
        if ([icon respondsToSelector:noteSel]) {
            ((void(*)(id, SEL))objc_msgSend)(icon, noteSel);
        }
    });
}

static void axs_dialmate_refreshRepairBadgeCount(void) {
    if (!axs_dialmate_flagEnabled(AxsDialMateUnknownPartKey)) {
        NSUInteger prev = atomic_exchange(&axs_dialmate_cachedRepairBadgeCount, 0);
        if (prev != 0) axs_dialmate_notifyPreferencesIconBadgeDidChange();
        return;
    }
    dispatch_async(axs_dialmate_repairBadgeQueue(), ^{
        if (!axs_dialmate_flagEnabled(AxsDialMateUnknownPartKey)) {
            atomic_store(&axs_dialmate_cachedRepairBadgeCount, 0);
            axs_dialmate_notifyPreferencesIconBadgeDidChange();
            return;
        }
        static dispatch_once_t dlOnce;
        dispatch_once(&dlOnce, ^{
            dlopen("/System/Library/PrivateFrameworks/CoreFollowUp.framework/CoreFollowUp", RTLD_LAZY | RTLD_LOCAL);
        });
        Class flCls = objc_getClass("FLFollowUpController");
        NSUInteger repairCount = 0;
        if (flCls && [flCls instancesRespondToSelector:@selector(initWithClientIdentifier:)] &&
            [flCls instancesRespondToSelector:@selector(pendingFollowUpItems:)]) {
            @try {
                id controller = ((id(*)(id, SEL, id))objc_msgSend)(
                    [flCls alloc], @selector(initWithClientIdentifier:), nil);
                NSError *err = nil;
                NSArray *items = controller
                    ? ((id(*)(id, SEL, NSError **))objc_msgSend)(controller, @selector(pendingFollowUpItems:), &err)
                    : nil;
                if ([items isKindOfClass:[NSArray class]]) {
                    axs_dialmate_filterUnknownPartFollowUpItems(items, &repairCount);
                }
            } @catch (NSException *e) {
                (void)e;
            }
        }
        NSUInteger prev = atomic_exchange(&axs_dialmate_cachedRepairBadgeCount, repairCount);
        if (prev != repairCount) {
            axs_dialmate_notifyPreferencesIconBadgeDidChange();
        }
    });
}

static BOOL axs_dialmate_parseNumericBadge(id badgeValue, NSInteger *outNumber) {
    if (!badgeValue || !outNumber) return NO;
    if ([badgeValue isKindOfClass:[NSNumber class]]) {
        *outNumber = [(NSNumber *)badgeValue integerValue];
        return YES;
    }
    if ([badgeValue isKindOfClass:[NSString class]]) {
        NSString *str = (NSString *)badgeValue;
        if (!str.length) return NO;
        static NSCharacterSet *nonDigits;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        });
        if ([str rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return NO;
        *outNumber = str.integerValue;
        return YES;
    }
    return NO;
}

static id axs_dialmate_adjustPreferencesBadgeValue(id app, id rawBadge) {
    // 桌面每个 App 图标都会高频调用 badgeValue；无角标或无缓存维修计数时直接原子短路返回。
    if (!rawBadge) return nil;
    NSUInteger repairCount = atomic_load_explicit(&axs_dialmate_cachedRepairBadgeCount, memory_order_relaxed);
    if (repairCount == 0) return rawBadge;
    if (!axs_dialmate_flagEnabled(AxsDialMateUnknownPartKey)) return rawBadge;
    if (!app || ![app respondsToSelector:@selector(bundleIdentifier)]) return rawBadge;
    NSString *bid = [app bundleIdentifier];
    if (![bid isEqualToString:@"com.apple.Preferences"]) return rawBadge;

    NSInteger count = 0;
    if (!axs_dialmate_parseNumericBadge(rawBadge, &count) || count <= 0) return rawBadge;

    if (axs_dialmate_sbPrefsBadgeToken != NOTIFY_TOKEN_INVALID) {
        uint64_t state = 0;
        if (notify_get_state(axs_dialmate_sbPrefsBadgeToken, &state) == NOTIFY_STATUS_OK &&
            (state & AxsDialMatePrefsBadgeStateValidMask) &&
            (state & AxsDialMatePrefsBadgeValueMask) == (uint64_t)count) {
            return rawBadge;
        }
    }

    NSInteger adjusted = count - (NSInteger)repairCount;
    if (adjusted <= 0) return nil;
    return [rawBadge isKindOfClass:[NSString class]]
        ? [NSString stringWithFormat:@"%ld", (long)adjusted]
        : @(adjusted);
}

static BOOL axs_dialmate_isDotAccessoryView(UIView *view) {
    if (!view) return NO;
    static Class dotCls, betaCls, recentCls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dotCls = NSClassFromString(@"SBIconDotLabelAccessoryView");
        betaCls = NSClassFromString(@"SBIconBetaLabelAccessoryView");
        recentCls = NSClassFromString(@"SBIconRecentlyUpdatedLabelAccessoryView");
    });
    return (dotCls && [view isKindOfClass:dotCls]) ||
           (betaCls && [view isKindOfClass:betaCls]) ||
           (recentCls && [view isKindOfClass:recentCls]);
}

static BOOL axs_dialmate_viewContainsScrollOrIcon(UIView *view) {
    if (!view) return NO;
    static Class iconCls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iconCls = NSClassFromString(@"SBIconView");
    });
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:[UIScrollView class]]) return YES;
        if (iconCls && [sub isKindOfClass:iconCls]) return YES;
    }
    return NO;
}

@interface AxsDialMateSpringBoardTweaks : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSHashTable<SBDockView *> *dockViews;
@property (nonatomic, strong) NSHashTable<UIView *> *pageControls;
@property (nonatomic, strong) NSHashTable<UIView *> *iconLabels;
@property (nonatomic, strong) NSHashTable<UIView *> *homeBars;
@property (nonatomic, strong) NSHashTable<UIView *> *dotAccessoryViews;
@property (nonatomic, strong) NSHashTable<SBIconView *> *iconViews;
@property (nonatomic, strong) NSHashTable<SBFloatyFolderView *> *floatyFolders;
@property (nonatomic, strong) NSHashTable<UIView *> *folderBackgroundViews;
@property (nonatomic, strong) NSHashTable<SBRootFolderView *> *rootFolders;
@property (nonatomic, strong) NSHashTable<CSTeachableMomentsContainerView *> *lockGrabberContainers;
@property (nonatomic, strong) NSHashTable<CSQuickActionsView *> *lockQuickActionsViews;
@property (nonatomic) BOOL lastHidePrivacyDot;
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_registerDock:(SBDockView *)view;
- (void)axs_dialmate_registerPageControl:(UIView *)view;
- (void)axs_dialmate_registerIconLabel:(UIView *)view;
- (void)axs_dialmate_registerHomeBar:(UIView *)view;
- (void)axs_dialmate_registerDotAccessoryView:(UIView *)view;
- (void)axs_dialmate_registerIconView:(SBIconView *)view;
- (void)axs_dialmate_registerFloatyFolder:(SBFloatyFolderView *)folder;
- (void)axs_dialmate_registerFolderBackgroundView:(UIView *)view;
- (void)axs_dialmate_registerRootFolder:(SBRootFolderView *)view;
- (void)axs_dialmate_registerLockGrabberContainer:(CSTeachableMomentsContainerView *)view;
- (void)axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)view;
- (void)axs_dialmate_attachDoubleTapToView:(UIView *)view;
@end

@implementation AxsDialMateSpringBoardTweaks

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateSpringBoardTweaks *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _dockViews = [NSHashTable weakObjectsHashTable];
        _pageControls = [NSHashTable weakObjectsHashTable];
        _iconLabels = [NSHashTable weakObjectsHashTable];
        _homeBars = [NSHashTable weakObjectsHashTable];
        _dotAccessoryViews = [NSHashTable weakObjectsHashTable];
        _iconViews = [NSHashTable weakObjectsHashTable];
        _floatyFolders = [NSHashTable weakObjectsHashTable];
        _folderBackgroundViews = [NSHashTable weakObjectsHashTable];
        _rootFolders = [NSHashTable weakObjectsHashTable];
        _lockGrabberContainers = [NSHashTable weakObjectsHashTable];
        _lockQuickActionsViews = [NSHashTable weakObjectsHashTable];
        _lastHidePrivacyDot = axs_dialmate_flagEnabled(@"isHiddenPrivacyDot");
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_preferencesChanged:)
                                                   name:AxsDialMatePreferencesChanged
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)axs_dialmate_applyDock:(SBDockView *)dock {
    if (!dock || ![dock respondsToSelector:@selector(backgroundView)]) return;
    UIView *bg = dock.backgroundView;
    if (!bg) return;
    BOOL transparent = axs_dialmate_flagEnabled(@"isDockTrans");
    if (transparent) {
        BOOL already = objc_getAssociatedObject(dock, &axs_dialmate_didHideKey) != nil;
        if (already && bg.hidden && bg.alpha <= 0.001) return;
        if (!already) {
            objc_setAssociatedObject(dock, &axs_dialmate_didHideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!bg.hidden) bg.hidden = YES;
        if (bg.alpha > 0.001) bg.alpha = 0.0;
    } else if (objc_getAssociatedObject(dock, &axs_dialmate_didHideKey)) {
        objc_setAssociatedObject(dock, &axs_dialmate_didHideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        bg.hidden = NO;
        bg.alpha = 1.0;
    }
}

- (void)axs_dialmate_applyHiddenView:(UIView *)view hidden:(BOOL)hidden {
    if (!view) return;
    if (hidden) {
        BOOL already = objc_getAssociatedObject(view, &axs_dialmate_didHideKey) != nil;
        if (already && view.hidden && view.alpha <= 0.001) return;
        if (!already) {
            objc_setAssociatedObject(view, &axs_dialmate_didHideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!view.hidden) view.hidden = YES;
        if (view.alpha > 0.001) view.alpha = 0.0;
    } else if (objc_getAssociatedObject(view, &axs_dialmate_didHideKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_didHideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = NO;
        view.alpha = 1.0;
    }
}

- (void)axs_dialmate_applyRootFolder:(SBRootFolderView *)folder {
    if (!folder) return;
    if ([folder respondsToSelector:@selector(setSearchHidden:)]) {
        BOOL disableSpotlight = axs_dialmate_flagEnabled(@"isDisableSpotlight");
        if (disableSpotlight) {
            objc_setAssociatedObject(folder, &axs_dialmate_didHideSearchKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [folder setSearchHidden:YES];
        } else if (objc_getAssociatedObject(folder, &axs_dialmate_didHideSearchKey)) {
            objc_setAssociatedObject(folder, &axs_dialmate_didHideSearchKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [folder setSearchHidden:NO];
        }
    }
}

- (void)axs_dialmate_registerDock:(SBDockView *)view {
    if (!view) return;
    if (![self.dockViews containsObject:view]) [self.dockViews addObject:view];
    [self axs_dialmate_applyDock:view];
}

- (void)axs_dialmate_registerPageControl:(UIView *)view {
    if (!view) return;
    if (![self.pageControls containsObject:view]) [self.pageControls addObject:view];
    [self axs_dialmate_applyHiddenView:view hidden:axs_dialmate_flagEnabled(@"isShowPageIndicator")];
}

- (void)axs_dialmate_registerIconLabel:(UIView *)view {
    if (!view) return;
    if (![self.iconLabels containsObject:view]) [self.iconLabels addObject:view];
    [self axs_dialmate_applyHiddenView:view hidden:axs_dialmate_flagEnabled(@"isHiddenIconNameAll")];
}

- (void)axs_dialmate_applyHomeBar:(UIView *)view hidden:(BOOL)hidden {
    if (!view) return;
    if (hidden) {
        BOOL already = objc_getAssociatedObject(view, &axs_dialmate_didHideKey) != nil;
        if (already && view.alpha <= 0.001) return;
        if (!already) {
            objc_setAssociatedObject(view, &axs_dialmate_didHideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (view.alpha > 0.001) view.alpha = 0.0;
    } else if (objc_getAssociatedObject(view, &axs_dialmate_didHideKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_didHideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.alpha = 1.0;
    }
}

- (void)axs_dialmate_registerHomeBar:(UIView *)view {
    if (!view) return;
    if (![self.homeBars containsObject:view]) [self.homeBars addObject:view];
    [self axs_dialmate_applyHomeBar:view hidden:axs_dialmate_flagEnabled(@"isHiddenHomeBar")];
}

- (void)axs_dialmate_registerDotAccessoryView:(UIView *)view {
    if (!view) return;
    if (![self.dotAccessoryViews containsObject:view]) [self.dotAccessoryViews addObject:view];
    [self axs_dialmate_applyHiddenView:view hidden:axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")];
}

- (void)axs_dialmate_applyIconViewDot:(SBIconView *)iconView {
    if (!iconView) return;
    if ([iconView respondsToSelector:@selector(_updateLabelAccessoryView)]) {
        [iconView _updateLabelAccessoryView];
    } else if ([iconView respondsToSelector:@selector(updateLabelAccessoryView)]) {
        [iconView updateLabelAccessoryView];
    }
    if ([iconView respondsToSelector:@selector(labelAccessoryView)]) {
        UIView *acc = iconView.labelAccessoryView;
        if (axs_dialmate_isDotAccessoryView(acc)) {
            [self axs_dialmate_registerDotAccessoryView:acc];
        }
    }
    [iconView setNeedsLayout];
}

- (void)axs_dialmate_registerIconView:(SBIconView *)view {
    if (!view) return;
    if (![self.iconViews containsObject:view]) [self.iconViews addObject:view];
}

- (void)axs_dialmate_applyFloatyFolder:(SBFloatyFolderView *)folder {
    if (!folder) return;
    BOOL transparent = axs_dialmate_flagEnabled(@"isHideHomeFolder");
    if (transparent) {
        if (objc_getAssociatedObject(folder, &axs_dialmate_didTransFolderKey) != nil) return;
        objc_setAssociatedObject(folder, &axs_dialmate_didTransFolderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([folder respondsToSelector:@selector(setBackgroundAlpha:)]) {
            [folder setBackgroundAlpha:0.0];
        }
    } else if (objc_getAssociatedObject(folder, &axs_dialmate_didTransFolderKey)) {
        objc_setAssociatedObject(folder, &axs_dialmate_didTransFolderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([folder respondsToSelector:@selector(setBackgroundAlpha:)]) {
            [folder setBackgroundAlpha:1.0];
        }
    }
}

- (void)axs_dialmate_registerFloatyFolder:(SBFloatyFolderView *)folder {
    if (!folder) return;
    if (![self.floatyFolders containsObject:folder]) [self.floatyFolders addObject:folder];
    [self axs_dialmate_applyFloatyFolder:folder];
}

- (void)axs_dialmate_registerFolderBackgroundView:(UIView *)view {
    if (!view || axs_dialmate_viewContainsScrollOrIcon(view)) return;
    if (![self.folderBackgroundViews containsObject:view]) [self.folderBackgroundViews addObject:view];
    [self axs_dialmate_applyHiddenView:view hidden:axs_dialmate_flagEnabled(@"isHideHomeFolder")];
}

- (void)axs_dialmate_registerRootFolder:(SBRootFolderView *)view {
    if (!view) return;
    if (![self.rootFolders containsObject:view]) [self.rootFolders addObject:view];
    [self axs_dialmate_attachDoubleTapToView:view];
    [self axs_dialmate_applyRootFolder:view];
}

- (void)axs_dialmate_applyLockGrabberContainer:(CSTeachableMomentsContainerView *)container {
    if (!container) return;
    BOOL hide = axs_dialmate_flagEnabled(@"isHiddenLockGrabber");
    if ([container respondsToSelector:@selector(controlCenterGrabberView)]) {
        [self axs_dialmate_applyHiddenView:container.controlCenterGrabberView hidden:hide];
    }
    if ([container respondsToSelector:@selector(controlCenterGrabberContainerView)]) {
        [self axs_dialmate_applyHiddenView:container.controlCenterGrabberContainerView hidden:hide];
    }
    if ([container respondsToSelector:@selector(controlCenterGrabberEffectContainerView)]) {
        [self axs_dialmate_applyHiddenView:container.controlCenterGrabberEffectContainerView hidden:hide];
    }
    if ([container respondsToSelector:@selector(controlCenterTutorsContainerView)]) {
        [self axs_dialmate_applyHiddenView:container.controlCenterTutorsContainerView hidden:hide];
    }
}

- (void)axs_dialmate_registerLockGrabberContainer:(CSTeachableMomentsContainerView *)view {
    if (!view) return;
    if (![self.lockGrabberContainers containsObject:view]) [self.lockGrabberContainers addObject:view];
    [self axs_dialmate_applyLockGrabberContainer:view];
}

- (void)axs_dialmate_applyQuickActionControl:(UIControl *)control hidden:(BOOL)hidden {
    if (!control) return;
    if (hidden) {
        BOOL already = objc_getAssociatedObject(control, &axs_dialmate_didHideKey) != nil;
        if (already && control.hidden && control.alpha <= 0.001 && !control.userInteractionEnabled) return;
        if (!already) {
            objc_setAssociatedObject(control, &axs_dialmate_didHideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!control.hidden) control.hidden = YES;
        if (control.alpha > 0.001) control.alpha = 0.0;
        if (control.userInteractionEnabled) control.userInteractionEnabled = NO;
    } else if (objc_getAssociatedObject(control, &axs_dialmate_didHideKey)) {
        objc_setAssociatedObject(control, &axs_dialmate_didHideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        control.hidden = NO;
        control.alpha = 1.0;
        control.userInteractionEnabled = YES;
    }
}

- (void)axs_dialmate_applyLockQuickActionsView:(CSQuickActionsView *)view {
    if (!view) return;
    BOOL hideFlash = axs_dialmate_flagEnabled(@"isHiddenLockFlashlight");
    BOOL hideCam = axs_dialmate_flagEnabled(@"isHiddenLockCamera");
    if ([view respondsToSelector:@selector(flashlightButton)]) {
        [self axs_dialmate_applyQuickActionControl:view.flashlightButton hidden:hideFlash];
    }
    if ([view respondsToSelector:@selector(cameraButton)]) {
        [self axs_dialmate_applyQuickActionControl:view.cameraButton hidden:hideCam];
    }
}

- (void)axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)view {
    if (!view) return;
    if (![self.lockQuickActionsViews containsObject:view]) [self.lockQuickActionsViews addObject:view];
    [self axs_dialmate_applyLockQuickActionsView:view];
}

- (void)axs_dialmate_preferencesChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL hideDots = axs_dialmate_flagEnabled(@"isShowPageIndicator");
        BOOL hideNames = axs_dialmate_flagEnabled(@"isHiddenIconNameAll");
        BOOL hideHomeBar = axs_dialmate_flagEnabled(@"isHiddenHomeBar");
        BOOL hidePrivacy = axs_dialmate_flagEnabled(@"isHiddenPrivacyDot");
        BOOL hideFolderBg = axs_dialmate_flagEnabled(@"isHideHomeFolder");
        for (SBDockView *dock in self.dockViews.allObjects) {
            [self axs_dialmate_applyDock:dock];
        }
        for (UIView *dot in self.pageControls.allObjects) {
            [self axs_dialmate_applyHiddenView:dot hidden:hideDots];
        }
        for (UIView *label in self.iconLabels.allObjects) {
            [self axs_dialmate_applyHiddenView:label hidden:hideNames];
        }
        for (UIView *bar in self.homeBars.allObjects) {
            [self axs_dialmate_applyHomeBar:bar hidden:hideHomeBar];
        }
        for (UIView *dotAcc in self.dotAccessoryViews.allObjects) {
            [self axs_dialmate_applyHiddenView:dotAcc hidden:hidePrivacy];
        }
        if (self.lastHidePrivacyDot != hidePrivacy) {
            self.lastHidePrivacyDot = hidePrivacy;
            for (SBIconView *iv in self.iconViews.allObjects) {
                [self axs_dialmate_applyIconViewDot:iv];
            }
        }
        for (SBFloatyFolderView *ff in self.floatyFolders.allObjects) {
            [self axs_dialmate_applyFloatyFolder:ff];
        }
        for (UIView *fbg in self.folderBackgroundViews.allObjects) {
            [self axs_dialmate_applyHiddenView:fbg hidden:hideFolderBg];
        }
        for (SBRootFolderView *folder in self.rootFolders.allObjects) {
            [self axs_dialmate_applyRootFolder:folder];
        }
        for (CSTeachableMomentsContainerView *grabber in self.lockGrabberContainers.allObjects) {
            [self axs_dialmate_applyLockGrabberContainer:grabber];
        }
        for (CSQuickActionsView *qa in self.lockQuickActionsViews.allObjects) {
            [self axs_dialmate_applyLockQuickActionsView:qa];
        }
        axs_dialmate_refreshRepairBadgeCount();
        axs_dialmate_notifyPreferencesIconBadgeDidChange();
    });
}

static id axs_dialmate_iconManager(void) {
    Class icCls = NSClassFromString(@"SBIconController");
    if (!icCls || ![icCls respondsToSelector:@selector(sharedInstance)]) return nil;
    id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
    if (ic && [ic respondsToSelector:@selector(iconManager)]) {
        id mgr = ((id(*)(id, SEL))objc_msgSend)(ic, @selector(iconManager));
        if (mgr) return mgr;
    }
    return nil;
}

static BOOL axs_dialmate_iconControllerIsEditing(void) {
    // iOS 16 桌面编辑态由 SBHIconManager 权威管理；不可仅读 SBIconController 的 UIViewController.isEditing（点「完成」退出后可能残留为 YES）。
    id mgr = axs_dialmate_iconManager();
    if (mgr && [mgr respondsToSelector:@selector(isEditing)]) {
        return ((BOOL(*)(id, SEL))objc_msgSend)(mgr, @selector(isEditing));
    }
    Class icCls = NSClassFromString(@"SBIconController");
    if (!icCls || ![icCls respondsToSelector:@selector(sharedInstance)]) return NO;
    id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
    if (!ic || ![ic respondsToSelector:@selector(isEditing)]) return NO;
    return ((BOOL(*)(id, SEL))objc_msgSend)(ic, @selector(isEditing));
}

static void axs_dialmate_setHomeEditing(BOOL editing) {
    id mgr = axs_dialmate_iconManager();
    if (mgr) {
        if ([mgr respondsToSelector:@selector(setEditing:withFeedbackBehavior:)]) {
            ((void(*)(id, SEL, BOOL, id))objc_msgSend)(mgr, @selector(setEditing:withFeedbackBehavior:), editing, nil);
            return;
        }
        if ([mgr respondsToSelector:@selector(setEditing:)]) {
            ((void(*)(id, SEL, BOOL))objc_msgSend)(mgr, @selector(setEditing:), editing);
            return;
        }
    }
    Class icCls = NSClassFromString(@"SBIconController");
    if (!icCls || ![icCls respondsToSelector:@selector(sharedInstance)]) return;
    id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
    if (ic && [ic respondsToSelector:@selector(setEditing:)]) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(ic, @selector(setEditing:), editing);
    }
}

static void axs_dialmate_exitIconEditing(void) {
    if (axs_dialmate_iconControllerIsEditing()) {
        axs_dialmate_setHomeEditing(NO);
    }
}

static void axs_dialmate_enterIconEditing(void) {
    // 主动从电源菜单点击「编辑桌面」时清除短期编辑抑制窗口，交由 SBHIconManager 正常进入编辑态。
    axs_dialmate_suppressEditingUntil = 0;
    axs_dialmate_setHomeEditing(YES);
}

static BOOL axs_dialmate_viewIsIconOrControl(UIView *view) {
    if (!view) return NO;
    Class iconViewCls = NSClassFromString(@"SBIconView");
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:[UIControl class]] || [v isKindOfClass:[UITextField class]]) return YES;
        if (iconViewCls && [v isKindOfClass:iconViewCls]) return YES;
    }
    return NO;
}

static BOOL axs_dialmate_isBlankGestureLocation(UIGestureRecognizer *gesture) {
    if (!gesture || !gesture.view) return NO;
    CGPoint pt = [gesture locationInView:gesture.view];
    UIView *hit = [gesture.view hitTest:pt withEvent:nil];
    return !axs_dialmate_viewIsIconOrControl(hit);
}

static void axs_dialmate_triggerPowerMenu(void) {
    axs_dialmate_suppressEditingUntil = CACurrentMediaTime() + 0.75;
    axs_dialmate_exitIconEditing();
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];
    AxsDialMatePowerMenuPresenter *pm = AxsDialMatePowerMenuPresenter.axs_dialmate_shared;
    if (!pm.axs_dialmate_enterHomeEditingHandler) {
        pm.axs_dialmate_enterHomeEditingHandler = ^{
            axs_dialmate_enterIconEditing();
        };
    }
    [pm axs_dialmate_show];
}

- (void)axs_dialmate_attachDoubleTapToView:(UIView *)view {
    if (!view) return;
    if (!objc_getAssociatedObject(view, &axs_dialmate_doubleTapKey)) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(axs_dialmate_handleDoubleTap:)];
        tap.numberOfTapsRequired = 2;
        tap.cancelsTouchesInView = NO;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        tap.delegate = self;
        [view addGestureRecognizer:tap];
        objc_setAssociatedObject(view, &axs_dialmate_doubleTapKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!axs_dialmate_hookedEditingGesture && !objc_getAssociatedObject(view, &axs_dialmate_longPressPowerKey)) {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                       action:@selector(axs_dialmate_handleLongPressPower:)];
        lp.minimumPressDuration = 0.45;
        lp.cancelsTouchesInView = NO;
        lp.delaysTouchesBegan = NO;
        lp.delaysTouchesEnded = NO;
        lp.delegate = self;
        [view addGestureRecognizer:lp];
        objc_setAssociatedObject(view, &axs_dialmate_longPressPowerKey, lp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

- (BOOL)axs_dialmate_isBlankHomeTouch:(UITouch *)touch {
    return !axs_dialmate_viewIsIconOrControl(touch.view);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        if (!axs_dialmate_flagEnabled(@"isLongPressPower")) return NO;
        if (axs_dialmate_iconControllerIsEditing()) return NO;
        if (AxsDialMatePowerMenuPresenter.axs_dialmate_shared.isVisible) return NO;
        return [self axs_dialmate_isBlankHomeTouch:touch];
    }
    if (!axs_dialmate_flagEnabled(@"isDubleTapLock")) return NO;
    return [self axs_dialmate_isBlankHomeTouch:touch];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)axs_dialmate_handleDoubleTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateRecognized) return;
    if (!axs_dialmate_flagEnabled(@"isDubleTapLock")) return;
    UIApplication *app = [UIApplication sharedApplication];
    if ([app respondsToSelector:@selector(_simulateLockButtonPress)]) {
        [app _simulateLockButtonPress];
    }
}

- (void)axs_dialmate_handleLongPressPower:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (!axs_dialmate_flagEnabled(@"isLongPressPower")) return;
    if (AxsDialMatePowerMenuPresenter.axs_dialmate_shared.isVisible) return;
    axs_dialmate_triggerPowerMenu();
}

@end

%group AxsDialMateDock
%hook SBDockView
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerDock:(SBDockView *)self];
}
- (void)setBackgroundAlpha:(CGFloat)alpha {
    if (axs_dialmate_flagEnabled(@"isDockTrans")) {
        %orig(0.0);
        [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerDock:(SBDockView *)self];
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMatePageControl
%hook SBIconListPageControl
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerPageControl:(UIView *)self];
}
- (void)setHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isShowPageIndicator")) { %orig(YES); return; }
    %orig;
}
%end
%end

%group AxsDialMateIconLegibilityLabel
%hook SBIconLegibilityLabelView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerIconLabel:(UIView *)self];
}
- (void)setHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isHiddenIconNameAll")) { %orig(YES); return; }
    %orig;
}
%end
%end

%group AxsDialMateIconSimpleLabel
%hook SBIconSimpleLabelView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerIconLabel:(UIView *)self];
}
- (void)setHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isHiddenIconNameAll")) { %orig(YES); return; }
    %orig;
}
%end
%end

%group AxsDialMateHomeBarPill
%hook MTLumaDodgePillView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerHomeBar:(UIView *)self];
}
- (void)setAlpha:(CGFloat)alpha {
    if (axs_dialmate_flagEnabled(@"isHiddenHomeBar")) { %orig(0.0); return; }
    %orig;
}
%end
%end

// 隐藏桌面应用名称左侧的 TestFlight 橙点（Beta）与最近更新蓝点（RecentlyUpdated）。
%group AxsDialMateIconDotAccessory
%hook SBIconDotLabelAccessoryView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerDotAccessoryView:(UIView *)self];
}
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerDotAccessoryView:(UIView *)self];
}
- (void)setHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")) { %orig(YES); return; }
    %orig;
}
- (void)setAlpha:(CGFloat)alpha {
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")) { %orig(0.0); return; }
    %orig;
}
%end
%end

%group AxsDialMateIconLabelAccessory
%hook SBIconView
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerIconView:(SBIconView *)self];
    }
}
- (NSInteger)currentLabelAccessoryType {
    NSInteger type = %orig;
    // 2 = RecentlyUpdated（更新蓝点），3 = Beta（TestFlight 橙点）；保留 1 = iCloud 云朵图标。
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot") && (type == 2 || type == 3)) {
        return 0;
    }
    return type;
}
- (void)_updateLabelAccessoryView {
    %orig;
    SBIconView *iv = (SBIconView *)self;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerIconView:iv];
    if ([iv respondsToSelector:@selector(labelAccessoryView)]) {
        UIView *acc = iv.labelAccessoryView;
        if (axs_dialmate_isDotAccessoryView(acc)) {
            [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerDotAccessoryView:acc];
        }
    }
}
- (void)setLabelAccessoryHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")) {
        UIView *acc = [self respondsToSelector:@selector(labelAccessoryView)] ? ((SBIconView *)self).labelAccessoryView : nil;
        if (!acc || axs_dialmate_isDotAccessoryView(acc)) {
            %orig(YES);
            return;
        }
    }
    %orig;
}
- (void)setLabelAccessoryHidden:(BOOL)hidden animated:(BOOL)animated {
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")) {
        UIView *acc = [self respondsToSelector:@selector(labelAccessoryView)] ? ((SBIconView *)self).labelAccessoryView : nil;
        if (!acc || axs_dialmate_isDotAccessoryView(acc)) {
            %orig(YES, animated);
            return;
        }
    }
    %orig;
}
%end
%end

%group AxsDialMateAppRecentlyUpdated
%hook SBApplication
- (BOOL)_isRecentlyUpdated {
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot")) return NO;
    return %orig;
}
%end
%end

%group AxsDialMateAppUnknownPartBadge
%hook SBApplication
- (id)badgeValue {
    id orig = %orig;
    return axs_dialmate_adjustPreferencesBadgeValue(self, orig);
}
- (void)setBadgeValue:(id)value {
    %orig;
    if (axs_dialmate_flagEnabled(AxsDialMateUnknownPartKey) &&
        [self respondsToSelector:@selector(bundleIdentifier)] &&
        [[self bundleIdentifier] isEqualToString:@"com.apple.Preferences"]) {
        axs_dialmate_refreshRepairBadgeCount();
    }
}
%end
%end

%group AxsDialMateIconAccessoryType
%hook SBIcon
- (NSInteger)labelAccessoryType {
    NSInteger type = %orig;
    if (axs_dialmate_flagEnabled(@"isHiddenPrivacyDot") && (type == 2 || type == 3)) {
        return 0;
    }
    return type;
}
%end
%end

// 仅隐藏打开文件夹时的磨砂背景卡片，绝不隐藏 SBFloatyFolderBackgroundClipView（其包含文件夹图标容器）。
%group AxsDialMateFloatyFolder
%hook SBFloatyFolderView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerFloatyFolder:(SBFloatyFolderView *)self];
}
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerFloatyFolder:(SBFloatyFolderView *)self];
}
- (void)setBackgroundAlpha:(CGFloat)alpha {
    if (axs_dialmate_flagEnabled(@"isHideHomeFolder")) {
        %orig(0.0);
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateFolderBackground
%hook SBFolderBackgroundView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerFolderBackgroundView:(UIView *)self];
}
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerFolderBackgroundView:(UIView *)self];
}
- (void)setAlpha:(CGFloat)alpha {
    if (axs_dialmate_flagEnabled(@"isHideHomeFolder") && !axs_dialmate_viewContainsScrollOrIcon((UIView *)self)) {
        %orig(0.0);
        return;
    }
    %orig;
}
- (void)setHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isHideHomeFolder") && !axs_dialmate_viewContainsScrollOrIcon((UIView *)self)) {
        %orig(YES);
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateRootFolder
%hook SBRootFolderView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared axs_dialmate_registerRootFolder:(SBRootFolderView *)self];
}
- (void)setSearchHidden:(BOOL)hidden {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) { %orig(YES); return; }
    %orig;
}
%end
%end

%group AxsDialMateSearchGesture
%hook SBSearchGesture
- (BOOL)searchScrollViewShouldRecognize:(id)scrollView {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return NO;
    return %orig;
}
- (void)revealAnimated:(BOOL)animated {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
%end
%end

%group AxsDialMateSearchPresenter
%hook SBSearchPresenter
- (BOOL)_canPresent {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return NO;
    return %orig;
}
- (void)presentSearchAnimated:(BOOL)animated {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
%end
%end

%group AxsDialMateRootFolderController
%hook SBRootFolderController
- (void)rootFolderViewWantsSearchPresented:(id)view {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
- (void)presentSpotlightAnimated:(BOOL)animated completionHandler:(id)completion {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
%end
%end

%group AxsDialMateIconManager
%hook SBHIconManager
- (BOOL)presentSpotlightFromSource:(NSUInteger)source animated:(BOOL)animated completionHandler:(id)completion {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return NO;
    return %orig;
}
- (BOOL)canPresentOverscrollLibraryForPageTransition {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return NO;
    return %orig;
}
- (void)_updateOverscrollModalLibraryForScrollToPresented:(BOOL)presented {
    if (presented && axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return;
    %orig;
}
%end
%end

%group AxsDialMateIconManagerEditingGesture
%hook SBHIconManager
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if (axs_dialmate_flagEnabled(@"isLongPressPower") &&
        gesture && gesture.state == UIGestureRecognizerStateBegan &&
        !axs_dialmate_iconControllerIsEditing() &&
        axs_dialmate_isBlankGestureLocation(gesture)) {
        gesture.enabled = NO;
        gesture.enabled = YES;
        if (!AxsDialMatePowerMenuPresenter.axs_dialmate_shared.isVisible) {
            axs_dialmate_triggerPowerMenu();
        }
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateIconControllerEditingGesture
%hook SBIconController
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if (axs_dialmate_flagEnabled(@"isLongPressPower") &&
        gesture && gesture.state == UIGestureRecognizerStateBegan &&
        !axs_dialmate_iconControllerIsEditing() &&
        axs_dialmate_isBlankGestureLocation(gesture)) {
        gesture.enabled = NO;
        gesture.enabled = YES;
        if (!AxsDialMatePowerMenuPresenter.axs_dialmate_shared.isVisible) {
            axs_dialmate_triggerPowerMenu();
        }
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateRootFolderEditingGesture
%hook SBRootFolderController
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if (axs_dialmate_flagEnabled(@"isLongPressPower") &&
        gesture && gesture.state == UIGestureRecognizerStateBegan &&
        !axs_dialmate_iconControllerIsEditing() &&
        axs_dialmate_isBlankGestureLocation(gesture)) {
        gesture.enabled = NO;
        gesture.enabled = YES;
        if (!AxsDialMatePowerMenuPresenter.axs_dialmate_shared.isVisible) {
            axs_dialmate_triggerPowerMenu();
        }
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateRootFolderEditingSuppress
%hook SBHIconManager
- (void)setEditing:(BOOL)editing {
    if (editing && axs_dialmate_flagEnabled(@"isLongPressPower") && CACurrentMediaTime() < axs_dialmate_suppressEditingUntil) {
        return;
    }
    %orig;
}
- (void)setEditing:(BOOL)editing withFeedbackBehavior:(id)behavior {
    if (editing && axs_dialmate_flagEnabled(@"isLongPressPower") && CACurrentMediaTime() < axs_dialmate_suppressEditingUntil) {
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateIconControllerSearch
%hook SBIconController
- (BOOL)searchPresenterCanPresent:(id)presenter {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return NO;
    return %orig;
}
- (void)_handleSearchAffordanceTap {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
- (void)handleSpotlightPresentationFromViewController:(id)viewController {
    if (axs_dialmate_flagEnabled(@"isDisableSpotlight")) return;
    %orig;
}
%end
%end

%group AxsDialMateIconControllerLibrary
%hook SBIconController
- (BOOL)isAppLibrarySupported {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return NO;
    return %orig;
}
- (BOOL)isAppLibraryAllowed {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return NO;
    return %orig;
}
- (BOOL)isModalAppLibrarySupported {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return NO;
    return %orig;
}
- (void)presentLibraryForIconManager:(id)manager windowScene:(id)scene animated:(BOOL)animated {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return;
    %orig;
}
- (void)presentLibraryFromOverlayControllerAnimated:(BOOL)animated completion:(id)completion {
    if (axs_dialmate_flagEnabled(@"isDisableAppLibrary")) return;
    %orig;
}
%end
%end

%group AxsDialMateLowPower
%hook SBAlertItemsController
- (void)activateAlertItem:(id)item {
    if (axs_dialmate_flagEnabled(@"isShowLowPower") &&
        [NSStringFromClass([item class]) isEqualToString:@"SBLowPowerAlertItem"]) {
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateDisableNotificationWakeCanTurnOn
%hook SBNCScreenController
- (BOOL)canTurnOnScreenForNotificationRequest:(id)request {
    if (axs_dialmate_flagEnabled(@"isDisableNotificationWake")) {
        return NO;
    }
    return %orig;
}
%end
%end

%group AxsDialMateDisableNotificationWakeTurnOn
%hook SBNCScreenController
- (void)_turnOnScreen {
    if (axs_dialmate_flagEnabled(@"isDisableNotificationWake")) {
        return;
    }
    %orig;
}
%end
%end

%group AxsDialMateZeroWakeAnimation
%hook SBScreenWakeAnimationController
+ (NSTimeInterval)backlightFadeDurationForSource:(NSInteger)source isWake:(BOOL)isWake {
    if (axs_dialmate_flagEnabled(@"isZeroWakeAnimation")) {
        return 0.0;
    }
    return %orig;
}
%end
%end

%group AxsDialMateLockGrabber
%hook CSTeachableMomentsContainerView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockGrabberContainer:(CSTeachableMomentsContainerView *)self];
}
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockGrabberContainer:(CSTeachableMomentsContainerView *)self];
}
- (void)_layoutControlCenterGrabberAndGlyph {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockGrabberContainer:(CSTeachableMomentsContainerView *)self];
}
%end
%end

%group AxsDialMateLockGrabberController
%hook CSTeachableMomentsContainerViewController
- (BOOL)_shouldTeachAboutControlCenter {
    if (axs_dialmate_flagEnabled(@"isHiddenLockGrabber")) return NO;
    return %orig;
}
%end
%end

%group AxsDialMateLockQuickActions
%hook CSQuickActionsView
- (void)didMoveToWindow {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)self];
}
- (void)layoutSubviews {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)self];
}
- (void)_layoutQuickActionButtons {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)self];
}
- (void)refreshSupportedButtons {
    %orig;
    [AxsDialMateSpringBoardTweaks.axs_dialmate_shared
        axs_dialmate_registerLockQuickActionsView:(CSQuickActionsView *)self];
}
%end
%end

%group AxsDialMateLockQuickActionsController
%hook CSQuickActionsViewController
- (void)fireActionForButton:(UIControl *)button {
    CSQuickActionsView *qa = [self respondsToSelector:@selector(quickActionsViewIfLoaded)]
        ? [self quickActionsViewIfLoaded] : nil;
    if (qa && button) {
        if ([qa respondsToSelector:@selector(flashlightButton)] &&
            button == qa.flashlightButton &&
            axs_dialmate_flagEnabled(@"isHiddenLockFlashlight")) {
            return;
        }
        if ([qa respondsToSelector:@selector(cameraButton)] &&
            button == qa.cameraButton &&
            axs_dialmate_flagEnabled(@"isHiddenLockCamera")) {
            return;
        }
    }
    %orig;
}
%end
%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        [AxsDialMateConfig axs_dialmate_shared];

        Class dockCls = NSClassFromString(@"SBDockView");
        if (dockCls && class_getInstanceMethod(dockCls, @selector(setBackgroundAlpha:))) {
            %init(AxsDialMateDock, SBDockView = dockCls);
        }
        Class pageCls = NSClassFromString(@"SBIconListPageControl");
        if (pageCls) %init(AxsDialMatePageControl, SBIconListPageControl = pageCls);

        Class legibilityCls = NSClassFromString(@"SBIconLegibilityLabelView");
        if (legibilityCls) %init(AxsDialMateIconLegibilityLabel, SBIconLegibilityLabelView = legibilityCls);

        Class simpleCls = NSClassFromString(@"SBIconSimpleLabelView");
        if (simpleCls) %init(AxsDialMateIconSimpleLabel, SBIconSimpleLabelView = simpleCls);

        Class pillCls = NSClassFromString(@"MTLumaDodgePillView");
        if (pillCls) %init(AxsDialMateHomeBarPill, MTLumaDodgePillView = pillCls);

        Class dotAccCls = NSClassFromString(@"SBIconDotLabelAccessoryView");
        if (dotAccCls) {
            %init(AxsDialMateIconDotAccessory, SBIconDotLabelAccessoryView = dotAccCls);
        }

        Class iconViewCls = NSClassFromString(@"SBIconView");
        if (iconViewCls) {
            %init(AxsDialMateIconLabelAccessory, SBIconView = iconViewCls);
        }

        Class iconCls = NSClassFromString(@"SBIcon");
        if (iconCls && class_getInstanceMethod(iconCls, @selector(labelAccessoryType))) {
            %init(AxsDialMateIconAccessoryType, SBIcon = iconCls);
        }

        Class appCls = NSClassFromString(@"SBApplication");
        if (appCls && class_getInstanceMethod(appCls, @selector(_isRecentlyUpdated))) {
            %init(AxsDialMateAppRecentlyUpdated, SBApplication = appCls);
        }
        if (appCls && class_getInstanceMethod(appCls, @selector(badgeValue))) {
            notify_register_check(AxsDialMatePrefsBadgeStateNotify, &axs_dialmate_sbPrefsBadgeToken);
            %init(AxsDialMateAppUnknownPartBadge, SBApplication = appCls);
            axs_dialmate_refreshRepairBadgeCount();
            int followUpToken = NOTIFY_TOKEN_INVALID;
            notify_register_dispatch("com.apple.corefollowup.items_changed",
                                     &followUpToken,
                                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                                     ^(int token) {
                (void)token;
                axs_dialmate_refreshRepairBadgeCount();
            });
        }

        Class floatyFolderCls = NSClassFromString(@"SBFloatyFolderView");
        if (floatyFolderCls && class_getInstanceMethod(floatyFolderCls, @selector(setBackgroundAlpha:))) {
            %init(AxsDialMateFloatyFolder, SBFloatyFolderView = floatyFolderCls);
        }

        Class folderBgCls = NSClassFromString(@"SBFolderBackgroundView");
        if (folderBgCls) {
            %init(AxsDialMateFolderBackground, SBFolderBackgroundView = folderBgCls);
        }

        Class rootFolderCls = NSClassFromString(@"SBRootFolderView");
        if (rootFolderCls) %init(AxsDialMateRootFolder, SBRootFolderView = rootFolderCls);

        Class searchGestureCls = NSClassFromString(@"SBSearchGesture");
        if (searchGestureCls &&
            class_getInstanceMethod(searchGestureCls, @selector(searchScrollViewShouldRecognize:)) &&
            class_getInstanceMethod(searchGestureCls, @selector(revealAnimated:))) {
            %init(AxsDialMateSearchGesture, SBSearchGesture = searchGestureCls);
        }

        Class searchPresenterCls = NSClassFromString(@"SBSearchPresenter");
        if (searchPresenterCls &&
            class_getInstanceMethod(searchPresenterCls, @selector(_canPresent)) &&
            class_getInstanceMethod(searchPresenterCls, @selector(presentSearchAnimated:))) {
            %init(AxsDialMateSearchPresenter, SBSearchPresenter = searchPresenterCls);
        }

        Class rootControllerCls = NSClassFromString(@"SBRootFolderController");
        if (rootControllerCls &&
            class_getInstanceMethod(rootControllerCls, @selector(rootFolderViewWantsSearchPresented:)) &&
            class_getInstanceMethod(rootControllerCls, @selector(presentSpotlightAnimated:completionHandler:))) {
            %init(AxsDialMateRootFolderController, SBRootFolderController = rootControllerCls);
        }

        Class iconMgrCls = NSClassFromString(@"SBHIconManager");
        if (iconMgrCls && class_getInstanceMethod(iconMgrCls, @selector(canPresentOverscrollLibraryForPageTransition))) {
            %init(AxsDialMateIconManager, SBHIconManager = iconMgrCls);
        }
        if (iconMgrCls && class_getInstanceMethod(iconMgrCls, @selector(_handleEditingGesture:))) {
            axs_dialmate_hookedEditingGesture = YES;
            %init(AxsDialMateIconManagerEditingGesture, SBHIconManager = iconMgrCls);
        }
        if (iconMgrCls &&
            class_getInstanceMethod(iconMgrCls, @selector(setEditing:)) &&
            class_getInstanceMethod(iconMgrCls, @selector(setEditing:withFeedbackBehavior:))) {
            %init(AxsDialMateRootFolderEditingSuppress, SBHIconManager = iconMgrCls);
        }

        Class iconCtrlCls = NSClassFromString(@"SBIconController");
        if (!axs_dialmate_hookedEditingGesture && iconCtrlCls &&
            class_getInstanceMethod(iconCtrlCls, @selector(_handleEditingGesture:))) {
            axs_dialmate_hookedEditingGesture = YES;
            %init(AxsDialMateIconControllerEditingGesture, SBIconController = iconCtrlCls);
        }
        if (!axs_dialmate_hookedEditingGesture && rootControllerCls &&
            class_getInstanceMethod(rootControllerCls, @selector(_handleEditingGesture:))) {
            axs_dialmate_hookedEditingGesture = YES;
            %init(AxsDialMateRootFolderEditingGesture, SBRootFolderController = rootControllerCls);
        }
        if (iconCtrlCls &&
            class_getInstanceMethod(iconCtrlCls, @selector(searchPresenterCanPresent:)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(_handleSearchAffordanceTap)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(handleSpotlightPresentationFromViewController:))) {
            %init(AxsDialMateIconControllerSearch, SBIconController = iconCtrlCls);
        }
        if (iconCtrlCls &&
            class_getInstanceMethod(iconCtrlCls, @selector(isAppLibrarySupported)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(isAppLibraryAllowed)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(isModalAppLibrarySupported)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(presentLibraryForIconManager:windowScene:animated:)) &&
            class_getInstanceMethod(iconCtrlCls, @selector(presentLibraryFromOverlayControllerAnimated:completion:))) {
            %init(AxsDialMateIconControllerLibrary, SBIconController = iconCtrlCls);
        }

        Class alertCls = NSClassFromString(@"SBAlertItemsController");
        if (alertCls && class_getInstanceMethod(alertCls, @selector(activateAlertItem:))) {
            %init(AxsDialMateLowPower, SBAlertItemsController = alertCls);
        }

        Class ncScreenCls = NSClassFromString(@"SBNCScreenController");
        if (ncScreenCls && class_getInstanceMethod(ncScreenCls, @selector(canTurnOnScreenForNotificationRequest:))) {
            %init(AxsDialMateDisableNotificationWakeCanTurnOn, SBNCScreenController = ncScreenCls);
        }
        if (ncScreenCls && class_getInstanceMethod(ncScreenCls, @selector(_turnOnScreen))) {
            %init(AxsDialMateDisableNotificationWakeTurnOn, SBNCScreenController = ncScreenCls);
        }

        Class wakeAnimCls = NSClassFromString(@"SBScreenWakeAnimationController");
        if (wakeAnimCls && class_getClassMethod(wakeAnimCls, @selector(backlightFadeDurationForSource:isWake:))) {
            %init(AxsDialMateZeroWakeAnimation, SBScreenWakeAnimationController = wakeAnimCls);
        }

        Class lockGrabberCls = NSClassFromString(@"CSTeachableMomentsContainerView");
        if (lockGrabberCls) {
            %init(AxsDialMateLockGrabber, CSTeachableMomentsContainerView = lockGrabberCls);
        }

        Class lockGrabberCtrlCls = NSClassFromString(@"CSTeachableMomentsContainerViewController");
        if (lockGrabberCtrlCls && class_getInstanceMethod(lockGrabberCtrlCls, @selector(_shouldTeachAboutControlCenter))) {
            %init(AxsDialMateLockGrabberController, CSTeachableMomentsContainerViewController = lockGrabberCtrlCls);
        }

        Class quickActionsCls = NSClassFromString(@"CSQuickActionsView");
        if (quickActionsCls) {
            %init(AxsDialMateLockQuickActions, CSQuickActionsView = quickActionsCls);
        }

        Class quickActionsCtrlCls = NSClassFromString(@"CSQuickActionsViewController");
        if (quickActionsCtrlCls && class_getInstanceMethod(quickActionsCtrlCls, @selector(fireActionForButton:))) {
            %init(AxsDialMateLockQuickActionsController, CSQuickActionsViewController = quickActionsCtrlCls);
        }
    }
}
