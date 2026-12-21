#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecordStore.h"
#import "AxsDialMateRecordingsViewController.h"
#import <objc/runtime.h>

static char axs_dialmate_recVCKey;
static char axs_dialmate_activeHostTabKey;
static char axs_dialmate_origTabBarItemKey;
static char axs_dialmate_customTabBarItemKey;
static char axs_dialmate_origNavVCsKey;
static char axs_dialmate_origRootVCKey;
static char axs_dialmate_replacedNavFlagKey;
static char axs_dialmate_tabPrefObsKey;

static BOOL axs_dialmate_phoneTabIntegrationEnabled(AxsDialMateRecordPhoneTabTarget *targetOut) {
    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    BOOL enabled = [cfg axs_dialmate_isEnabled] &&
                   [cfg axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO] &&
                   [cfg axs_dialmate_flagForKey:@"isIntegratePhoneTab" defaultValue:NO];
    NSInteger target = [[cfg axs_dialmate_valueForKey:@"recordPhoneTabTarget" defaultValue:@(1)] integerValue];
    if (targetOut) {
        *targetOut = (target == AxsDialMateRecordPhoneTabFavorites)
            ? AxsDialMateRecordPhoneTabFavorites
            : AxsDialMateRecordPhoneTabVoicemail;
    }
    return enabled;
}

static UIViewController *axs_dialmate_targetTabController(PhoneTabBarController *tabBar,
                                                          AxsDialMateRecordPhoneTabTarget target) {
    if (!tabBar) return nil;
    if (target == AxsDialMateRecordPhoneTabFavorites) {
        if ([tabBar respondsToSelector:@selector(favoritesNavigationController)] && tabBar.favoritesNavigationController) {
            return tabBar.favoritesNavigationController;
        }
        return tabBar.viewControllers.firstObject;
    }
    if ([tabBar respondsToSelector:@selector(voicemailViewController)] && tabBar.voicemailViewController) {
        return tabBar.voicemailViewController;
    }
    return tabBar.viewControllers.lastObject;
}

static AxsDialMateRecordingsViewController *axs_dialmate_recordingsVCForTabBar(PhoneTabBarController *tabBar) {
    AxsDialMateRecordingsViewController *vc = objc_getAssociatedObject(tabBar, &axs_dialmate_recVCKey);
    if (!vc) {
        vc = [[AxsDialMateRecordingsViewController alloc] init];
        objc_setAssociatedObject(tabBar, &axs_dialmate_recVCKey, vc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return vc;
}

static UITabBarItem *axs_dialmate_customRecordTabBarItem(UIViewController *tabVC) {
    UITabBarItem *item = objc_getAssociatedObject(tabVC, &axs_dialmate_customTabBarItemKey);
    if (!item) {
        UIImage *icon = [UIImage systemImageNamed:@"recordingtape"] ?: [UIImage systemImageNamed:@"waveform.circle"];
        UIImage *selIcon = [UIImage systemImageNamed:@"recordingtape"] ?: [UIImage systemImageNamed:@"waveform.circle.fill"];
        item = [[UITabBarItem alloc] initWithTitle:@"通话录音" image:icon selectedImage:selIcon];
        item.tag = tabVC.tabBarItem ? tabVC.tabBarItem.tag : 0;
        objc_setAssociatedObject(tabVC, &axs_dialmate_customTabBarItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return item;
}

static void axs_dialmate_detachFromTab(PhoneTabBarController *tabBar, UIViewController *tabVC) {
    (void)tabBar;
    if (!tabVC) return;

    objc_setAssociatedObject(tabVC, &axs_dialmate_replacedNavFlagKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UITabBarItem *origItem = objc_getAssociatedObject(tabVC, &axs_dialmate_origTabBarItemKey);
    if (origItem) {
        tabVC.tabBarItem = origItem;
        objc_setAssociatedObject(tabVC, &axs_dialmate_origTabBarItemKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ([tabVC isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nav = (UINavigationController *)tabVC;
        NSArray<UIViewController *> *origVCs = objc_getAssociatedObject(nav, &axs_dialmate_origNavVCsKey);
        if ([origVCs isKindOfClass:[NSArray class]] && origVCs.count > 0) {
            [nav setViewControllers:origVCs animated:NO];
        }
        objc_setAssociatedObject(nav, &axs_dialmate_origNavVCsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(nav, &axs_dialmate_origRootVCKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void axs_dialmate_attachToTabContent(PhoneTabBarController *tabBar, UIViewController *tabVC) {
    if (!tabVC) return;

    // Keep the native PhoneNavigationController / PHVoicemailNavigationController inside
    // PhoneTabBarController.viewControllers so PhoneTabBarController's tabViewType checks remain intact.
    // Replace ONLY its tabBarItem (fresh custom item, never mutating a UITabBarSystemItem) and its inner viewControllers.
    if (!objc_getAssociatedObject(tabVC, &axs_dialmate_origTabBarItemKey) && tabVC.tabBarItem) {
        objc_setAssociatedObject(tabVC, &axs_dialmate_origTabBarItemKey, tabVC.tabBarItem, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UITabBarItem *customItem = axs_dialmate_customRecordTabBarItem(tabVC);
    if (tabVC.tabBarItem != customItem) {
        tabVC.tabBarItem = customItem;
    }

    if (![tabVC isKindOfClass:[UINavigationController class]]) return;
    UINavigationController *nav = (UINavigationController *)tabVC;

    if (!objc_getAssociatedObject(nav, &axs_dialmate_origNavVCsKey) && nav.viewControllers.count > 0) {
        objc_setAssociatedObject(nav, &axs_dialmate_origNavVCsKey, [nav.viewControllers copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(nav, &axs_dialmate_origRootVCKey)) {
        UIViewController *origRoot = nil;
        if ([nav respondsToSelector:@selector(rootViewController)]) {
            origRoot = [(PhoneNavigationController *)nav rootViewController];
        }
        if (!origRoot) origRoot = nav.viewControllers.firstObject;
        if (origRoot) {
            objc_setAssociatedObject(nav, &axs_dialmate_origRootVCKey, origRoot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    objc_setAssociatedObject(nav, &axs_dialmate_replacedNavFlagKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    AxsDialMateRecordingsViewController *recVC = axs_dialmate_recordingsVCForTabBar(tabBar);
    recVC.axs_dialmate_hostNavigationItem = nil;
    recVC.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAutomatic;
    nav.navigationBar.prefersLargeTitles = YES;

    if (nav.viewControllers.count != 1 || nav.viewControllers.firstObject != recVC) {
        [nav setViewControllers:@[recVC] animated:NO];
    }
    [recVC axs_dialmate_syncNavigationItems];
    [recVC axs_dialmate_reloadRecordings];
}

static void axs_dialmate_syncPhoneRecordTab(PhoneTabBarController *tabBar) {
    if (!tabBar || ![tabBar isKindOfClass:[UITabBarController class]]) return;
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    BOOL enabled = axs_dialmate_phoneTabIntegrationEnabled(&target);

    UIViewController *prevHost = objc_getAssociatedObject(tabBar, &axs_dialmate_activeHostTabKey);
    UIViewController *nextHost = enabled ? axs_dialmate_targetTabController(tabBar, target) : nil;

    if (prevHost && prevHost != nextHost) {
        axs_dialmate_detachFromTab(tabBar, prevHost);
        objc_setAssociatedObject(tabBar, &axs_dialmate_activeHostTabKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }

    if (enabled && nextHost) {
        objc_setAssociatedObject(tabBar, &axs_dialmate_activeHostTabKey, nextHost, OBJC_ASSOCIATION_ASSIGN);
        axs_dialmate_attachToTabContent(tabBar, nextHost);
    }
}

%group AxsDialMatePhoneRecordTab

%hook PhoneTabBarController

- (void)viewDidLoad {
    %orig;
    axs_dialmate_syncPhoneRecordTab((PhoneTabBarController *)self);
    __weak PhoneTabBarController *weakSelf = (PhoneTabBarController *)self;
    id obs = [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
                                                             object:nil
                                                              queue:NSOperationQueue.mainQueue
                                                         usingBlock:^(NSNotification *note) {
        (void)note;
        axs_dialmate_syncPhoneRecordTab(weakSelf);
    }];
    objc_setAssociatedObject(self, &axs_dialmate_tabPrefObsKey, obs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    axs_dialmate_syncPhoneRecordTab((PhoneTabBarController *)self);
}

- (BOOL)tabBarController:(UITabBarController *)tabBarController shouldSelectViewController:(UIViewController *)viewController {
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target)) {
        UIViewController *hostTab = axs_dialmate_targetTabController((PhoneTabBarController *)self, target);
        if (hostTab && viewController == hostTab) {
            return YES;
        }
    }
    return %orig;
}

- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController {
    %orig;
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target)) {
        UIViewController *hostTab = axs_dialmate_targetTabController((PhoneTabBarController *)self, target);
        if (hostTab && viewController == hostTab) {
            axs_dialmate_attachToTabContent((PhoneTabBarController *)self, hostTab);
        }
    }
}

- (void)setSelectedViewController:(__kindof UIViewController *)selectedViewController {
    %orig;
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target)) {
        UIViewController *hostTab = axs_dialmate_targetTabController((PhoneTabBarController *)self, target);
        if (hostTab && selectedViewController == hostTab) {
            axs_dialmate_attachToTabContent((PhoneTabBarController *)self, hostTab);
        }
    }
}

- (void)showFavoritesTab:(BOOL)fav recentsTab:(BOOL)rec contactsTab:(BOOL)con keypadTab:(BOOL)key voicemailTab:(BOOL)vm {
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target)) {
        if (target == AxsDialMateRecordPhoneTabVoicemail) vm = YES;
        if (target == AxsDialMateRecordPhoneTabFavorites) fav = YES;
    }
    %orig(fav, rec, con, key, vm);
    dispatch_async(dispatch_get_main_queue(), ^{
        axs_dialmate_syncPhoneRecordTab((PhoneTabBarController *)self);
    });
}

- (void)dealloc {
    id obs = objc_getAssociatedObject(self, &axs_dialmate_tabPrefObsKey);
    if (obs) [NSNotificationCenter.defaultCenter removeObserver:obs];
    %orig;
}

%end

%end

%group AxsDialMatePhoneNavFallback

%hook PhoneNavigationController

- (UIViewController *)rootViewController {
    UIViewController *root = %orig;
    if (!root && objc_getAssociatedObject(self, &axs_dialmate_replacedNavFlagKey)) {
        UIViewController *saved = objc_getAssociatedObject(self, &axs_dialmate_origRootVCKey);
        if (saved) return saved;
    }
    return root;
}

%end

%end

%group AxsDialMateVoicemailNavGuard

%hook PHVoicemailNavigationController

- (void)_updateUIStateForce:(BOOL)force {
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target) &&
        target == AxsDialMateRecordPhoneTabVoicemail &&
        objc_getAssociatedObject(self, &axs_dialmate_replacedNavFlagKey)) {
        return;
    }
    %orig;
}

- (void)_updateUIState {
    AxsDialMateRecordPhoneTabTarget target = AxsDialMateRecordPhoneTabVoicemail;
    if (axs_dialmate_phoneTabIntegrationEnabled(&target) &&
        target == AxsDialMateRecordPhoneTabVoicemail &&
        objc_getAssociatedObject(self, &axs_dialmate_replacedNavFlagKey)) {
        return;
    }
    %orig;
}

%end

%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.mobilephone"]) return;
        [AxsDialMateConfig axs_dialmate_shared];
        Class tabCls = NSClassFromString(@"PhoneTabBarController");
        if (tabCls) {
            %init(AxsDialMatePhoneRecordTab, PhoneTabBarController = tabCls);
        }
        Class navCls = NSClassFromString(@"PhoneNavigationController");
        if (navCls && class_getInstanceMethod(navCls, @selector(rootViewController))) {
            %init(AxsDialMatePhoneNavFallback, PhoneNavigationController = navCls);
        }
        Class vmNavCls = NSClassFromString(@"PHVoicemailNavigationController");
        if (vmNavCls && class_getInstanceMethod(vmNavCls, @selector(_updateUIStateForce:))) {
            %init(AxsDialMateVoicemailNavGuard, PHVoicemailNavigationController = vmNavCls);
        }
    }
}
