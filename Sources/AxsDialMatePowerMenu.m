#import "AxsDialMatePowerMenu.h"
#import "AxsDialMatePaths.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecordStore.h"
#import <errno.h>
#import <notify.h>
#import <objc/message.h>
#import <signal.h>
#import <spawn.h>
#import <sys/wait.h>

extern char **environ;

static NSString *axs_dialmate_pmResolveTool(NSString *rootfsPath) {
    if (!rootfsPath.length) return nil;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *resolved = axs_dialmate_resourcePath(rootfsPath);
    if (resolved.length) [candidates addObject:resolved];
    NSString *jbFallback = [@"/var/jb" stringByAppendingPathComponent:rootfsPath];
    if (jbFallback.length && ![candidates containsObject:jbFallback]) [candidates addObject:jbFallback];
    if (![candidates containsObject:rootfsPath]) [candidates addObject:rootfsPath];
    for (NSString *path in candidates) {
        if (access(path.fileSystemRepresentation, X_OK) == 0) return path;
    }
    return nil;
}

static BOOL axs_dialmate_pmRunToolInternal(NSString *rootfsPath, NSArray<NSString *> *args, BOOL waitForExit) {
    NSString *fullPath = axs_dialmate_pmResolveTool(rootfsPath);
    if (!fullPath.length) return NO;
    size_t count = args.count;
    char **argv = calloc(count + 2, sizeof(char *));
    if (!argv) return NO;
    argv[0] = strdup(fullPath.fileSystemRepresentation);
    for (size_t i = 0; i < count; i++) {
        argv[i + 1] = strdup(args[i].fileSystemRepresentation);
    }
    pid_t pid = 0;
    int status = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
    for (size_t i = 0; i < count + 1; i++) free(argv[i]);
    free(argv);
    if (status != 0) return NO;
    if (!waitForExit) return YES;
    int wstatus = 0;
    while (waitpid(pid, &wstatus, 0) < 0 && errno == EINTR) {}
    return WIFEXITED(wstatus) && WEXITSTATUS(wstatus) == 0;
}

static BOOL axs_dialmate_pmRunTool(NSString *rootfsPath, NSArray<NSString *> *args) {
    return axs_dialmate_pmRunToolInternal(rootfsPath, args, NO);
}

static BOOL axs_dialmate_pmRunToolSync(NSString *rootfsPath, NSArray<NSString *> *args) {
    return axs_dialmate_pmRunToolInternal(rootfsPath, args, YES);
}

static id axs_dialmate_pmSystemService(void) {
    Class cls = NSClassFromString(@"FBSystemService");
    if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) return nil;
    return ((id(*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
}

static void axs_dialmate_pmRespring(void) {
    id service = axs_dialmate_pmSystemService();
    SEL relaunchSel = @selector(exitAndRelaunch:);
    if (service && [service respondsToSelector:relaunchSel]) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(service, relaunchSel, YES);
        return;
    }
    if (!axs_dialmate_pmRunTool(@"/usr/bin/sbreload", @[])) {
        exit(0);
    }
}

static void axs_dialmate_pmSafeMode(void) {
    if (!axs_dialmate_pmRunTool(@"/usr/bin/killall", @[@"-SEGV", @"SpringBoard"])) {
        kill(getpid(), SIGSEGV);
    }
}

static void axs_dialmate_pmShutdownOrReboot(BOOL reboot) {
    id service = axs_dialmate_pmSystemService();
    SEL sel = @selector(shutdownAndReboot:);
    if (service && [service respondsToSelector:sel]) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(service, sel, reboot);
    }
}

static UIWindowScene *axs_dialmate_pmPrimaryScene(void) {
    Class icCls = NSClassFromString(@"SBIconController");
    if (icCls && [icCls respondsToSelector:@selector(sharedInstance)]) {
        id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
        if (ic && [ic respondsToSelector:@selector(viewIfLoaded)]) {
            UIView *v = ((id(*)(id, SEL))objc_msgSend)(ic, @selector(viewIfLoaded));
            if ([v isKindOfClass:[UIView class]] && v.window.windowScene) {
                return v.window.windowScene;
            }
        }
    }
    UIWindowScene *mainFallback = nil;
    UIWindowScene *anyFallback = nil;
    UIScreen *mainScreen = UIScreen.mainScreen;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive && ws.screen == mainScreen) {
            return ws;
        }
        if (ws.screen == mainScreen && !mainFallback) mainFallback = ws;
        if (!anyFallback) anyFallback = ws;
    }
    return mainFallback ?: anyFallback;
}

typedef NS_ENUM(NSInteger, AxsDialMatePowerAction) {
    AxsDialMatePowerActionEditHome = 1,
    AxsDialMatePowerActionLock = 2,
    AxsDialMatePowerActionRespring = 3,
    AxsDialMatePowerActionUicache = 4,
    AxsDialMatePowerActionSafeMode = 5,
    AxsDialMatePowerActionReboot = 6,
    AxsDialMatePowerActionShutdown = 7,
    AxsDialMatePowerActionCancel = 8,
};

@interface AxsDialMatePowerMenuOverlayVC : UIViewController
@end

@implementation AxsDialMatePowerMenuOverlayVC
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
@end

@interface AxsDialMatePowerMenuPresenter () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, strong) UIView *backdropView;
@property (nonatomic, strong) UIVisualEffectView *cardView;
@property (nonatomic, strong) UIView *menuContainer;
@property (nonatomic, strong) UIView *confirmContainer;
@property (nonatomic, strong) UILabel *confirmTitleLabel;
@property (nonatomic, strong) UILabel *confirmMessageLabel;
@property (nonatomic, strong) UIView *confirmVerticalSep;
@property (nonatomic, strong) UIButton *confirmCancelButton;
@property (nonatomic, strong) UIButton *confirmOkButton;
@property (nonatomic, strong) UIActivityIndicatorView *confirmSpinner;
@property (nonatomic, copy) void (^pendingConfirmBlock)(void);
@property (nonatomic) BOOL pendingConfirmKeepsCard;
@property (nonatomic) BOOL isBusy;
@property (nonatomic, readwrite) BOOL isVisible;
@property (nonatomic) NSUInteger animGeneration;
@end

@implementation AxsDialMatePowerMenuPresenter

+ (instancetype)axs_dialmate_shared {
    static AxsDialMatePowerMenuPresenter *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (UIButton *)axs_dialmate_makeRowButtonWithTitle:(NSString *)title
                                            color:(UIColor *)color
                                              tag:(AxsDialMatePowerAction)tag
                                             bold:(BOOL)bold {
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.baseForegroundColor = color;
    config.contentInsets = NSDirectionalEdgeInsetsMake(0, 16, 0, 16);
    UIFont *font = [UIFont systemFontOfSize:16.0 weight:(bold ? UIFontWeightSemibold : UIFontWeightRegular)];
    config.attributedTitle = [[NSAttributedString alloc] initWithString:title
                                                             attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    UIButton *btn = [UIButton buttonWithConfiguration:config primaryAction:nil];
    btn.tag = tag;
    btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    [btn addTarget:self action:@selector(axs_dialmate_rowTapped:) forControlEvents:UIControlEventTouchUpInside];
    [btn addTarget:self action:@selector(axs_dialmate_rowDown:) forControlEvents:UIControlEventTouchDown];
    [btn addTarget:self action:@selector(axs_dialmate_rowUp:) forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit)];
    return btn;
}

- (void)axs_dialmate_rowDown:(UIButton *)btn {
    btn.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.08];
}

- (void)axs_dialmate_rowUp:(UIButton *)btn {
    btn.backgroundColor = UIColor.clearColor;
}

- (void)axs_dialmate_ensureWindow {
    if (self.overlayWindow) return;
    UIWindowScene *scene = axs_dialmate_pmPrimaryScene();
    UIWindow *win = scene
        ? [[UIWindow alloc] initWithWindowScene:scene]
        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    win.windowLevel = UIWindowLevelAlert + 10.0;
    win.backgroundColor = UIColor.clearColor;
    win.hidden = YES;

    AxsDialMatePowerMenuOverlayVC *vc = [[AxsDialMatePowerMenuOverlayVC alloc] init];
    vc.view.backgroundColor = UIColor.clearColor;
    win.rootViewController = vc;

    UIView *backdrop = [[UIView alloc] initWithFrame:vc.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.28];
    backdrop.alpha = 0.0;
    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleBackdropTap:)];
    dismissTap.delegate = self;
    [backdrop addGestureRecognizer:dismissTap];
    [vc.view addSubview:backdrop];

    UIVisualEffectView *card = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    card.layer.cornerRadius = 20.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.24].CGColor;
    [vc.view addSubview:card];

    CGFloat cardW = 276.0;
    UIView *content = card.contentView;

    // 主菜单容器
    UIView *menu = [[UIView alloc] initWithFrame:CGRectZero];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cardW, 44.0)];
    title.text = @"电源操作";
    title.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    title.textColor = UIColor.secondaryLabelColor;
    title.textAlignment = NSTextAlignmentCenter;
    [menu addSubview:title];

    NSArray<NSDictionary *> *items = @[
        @{@"title": @"编辑桌面", @"color": UIColor.labelColor, @"tag": @(AxsDialMatePowerActionEditHome)},
        @{@"title": @"锁屏", @"color": UIColor.labelColor, @"tag": @(AxsDialMatePowerActionLock)},
        @{@"title": @"注销桌面 (Respring)", @"color": UIColor.systemBlueColor, @"tag": @(AxsDialMatePowerActionRespring)},
        @{@"title": @"刷新图标缓存", @"color": UIColor.labelColor, @"tag": @(AxsDialMatePowerActionUicache)},
        @{@"title": @"安全模式 (Safe Mode)", @"color": UIColor.systemOrangeColor, @"tag": @(AxsDialMatePowerActionSafeMode)},
        @{@"title": @"重启设备", @"color": UIColor.systemRedColor, @"tag": @(AxsDialMatePowerActionReboot)},
        @{@"title": @"关机", @"color": UIColor.systemRedColor, @"tag": @(AxsDialMatePowerActionShutdown)},
    ];

    CGFloat y = 44.0;
    CGFloat rowH = 46.0;
    for (NSDictionary *item in items) {
        UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, y, cardW, 0.5)];
        sep.backgroundColor = UIColor.separatorColor;
        [menu addSubview:sep];
        UIButton *btn = [self axs_dialmate_makeRowButtonWithTitle:item[@"title"]
                                                          color:item[@"color"]
                                                            tag:[item[@"tag"] integerValue]
                                                           bold:NO];
        btn.frame = CGRectMake(0, y, cardW, rowH);
        [menu addSubview:btn];
        y += rowH;
    }

    UIView *cancelSep = [[UIView alloc] initWithFrame:CGRectMake(0, y, cardW, 6.0)];
    cancelSep.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.06];
    [menu addSubview:cancelSep];
    y += 6.0;

    UIButton *cancelBtn = [self axs_dialmate_makeRowButtonWithTitle:@"取消"
                                                             color:UIColor.labelColor
                                                               tag:AxsDialMatePowerActionCancel
                                                              bold:YES];
    cancelBtn.frame = CGRectMake(0, y, cardW, 46.0);
    [menu addSubview:cancelBtn];
    y += 46.0;

    menu.frame = CGRectMake(0, 0, cardW, y);
    [content addSubview:menu];

    // 二次确认容器（复用同一弹窗，避免 SpringBoard 内嵌套 Alert 异常）
    UIView *confirm = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardW, 152.0)];
    confirm.hidden = YES;

    UILabel *cTitle = [[UILabel alloc] initWithFrame:CGRectMake(18, 22, cardW - 36, 24)];
    cTitle.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    cTitle.textAlignment = NSTextAlignmentCenter;
    cTitle.textColor = UIColor.labelColor;
    [confirm addSubview:cTitle];

    UILabel *cMsg = [[UILabel alloc] initWithFrame:CGRectMake(18, 50, cardW - 36, 38)];
    cMsg.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    cMsg.textAlignment = NSTextAlignmentCenter;
    cMsg.textColor = UIColor.secondaryLabelColor;
    cMsg.numberOfLines = 2;
    [confirm addSubview:cMsg];

    UIView *cHsep = [[UIView alloc] initWithFrame:CGRectMake(0, 103.5, cardW, 0.5)];
    cHsep.backgroundColor = UIColor.separatorColor;
    [confirm addSubview:cHsep];

    UIView *cVsep = [[UIView alloc] initWithFrame:CGRectMake(cardW * 0.5, 104.0, 0.5, 48.0)];
    cVsep.backgroundColor = UIColor.separatorColor;
    [confirm addSubview:cVsep];

    UIButton *cCancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cCancel.frame = CGRectMake(0, 104.0, cardW * 0.5, 48.0);
    [cCancel setTitle:@"取消" forState:UIControlStateNormal];
    [cCancel setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    cCancel.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    [cCancel addTarget:self action:@selector(axs_dialmate_cancelConfirm) forControlEvents:UIControlEventTouchUpInside];
    [confirm addSubview:cCancel];

    UIButton *cOk = [UIButton buttonWithType:UIButtonTypeSystem];
    cOk.frame = CGRectMake(cardW * 0.5, 104.0, cardW * 0.5, 48.0);
    [cOk setTitle:@"确定" forState:UIControlStateNormal];
    [cOk setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
    cOk.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    [cOk addTarget:self action:@selector(axs_dialmate_executeConfirm) forControlEvents:UIControlEventTouchUpInside];
    [confirm addSubview:cOk];

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.center = CGPointMake(cardW * 0.5, 128.0);
    spinner.hidesWhenStopped = YES;
    [confirm addSubview:spinner];

    [content addSubview:confirm];

    self.overlayWindow = win;
    self.backdropView = backdrop;
    self.cardView = card;
    self.menuContainer = menu;
    self.confirmContainer = confirm;
    self.confirmTitleLabel = cTitle;
    self.confirmMessageLabel = cMsg;
    self.confirmVerticalSep = cVsep;
    self.confirmCancelButton = cCancel;
    self.confirmOkButton = cOk;
    self.confirmSpinner = spinner;
}

- (void)axs_dialmate_layoutCardForConfirm:(BOOL)confirmMode {
    CGRect bounds = self.overlayWindow ? self.overlayWindow.bounds : UIScreen.mainScreen.bounds;
    CGFloat w = 276.0;
    CGFloat h = confirmMode ? 152.0 : CGRectGetHeight(self.menuContainer.bounds);
    self.cardView.frame = CGRectMake((CGRectGetWidth(bounds) - w) * 0.5,
                                     (CGRectGetHeight(bounds) - h) * 0.5, w, h);
    self.menuContainer.hidden = confirmMode;
    self.confirmContainer.hidden = !confirmMode;
}

- (void)axs_dialmate_configureConfirmButtonsTwoButton:(BOOL)twoButton
                                              okTitle:(NSString *)okTitle
                                              okColor:(UIColor *)okColor
                                                 busy:(BOOL)busy {
    CGFloat cardW = 276.0;
    self.isBusy = busy;
    if (busy) {
        self.confirmCancelButton.hidden = YES;
        self.confirmOkButton.hidden = YES;
        self.confirmVerticalSep.hidden = YES;
        [self.confirmSpinner startAnimating];
    } else {
        [self.confirmSpinner stopAnimating];
        self.confirmOkButton.hidden = NO;
        [self.confirmOkButton setTitle:(okTitle ?: @"确定") forState:UIControlStateNormal];
        [self.confirmOkButton setTitleColor:(okColor ?: UIColor.systemRedColor) forState:UIControlStateNormal];
        if (twoButton) {
            self.confirmCancelButton.hidden = NO;
            self.confirmVerticalSep.hidden = NO;
            self.confirmOkButton.frame = CGRectMake(cardW * 0.5, 104.0, cardW * 0.5, 48.0);
        } else {
            self.confirmCancelButton.hidden = YES;
            self.confirmVerticalSep.hidden = YES;
            self.confirmOkButton.frame = CGRectMake(0.0, 104.0, cardW, 48.0);
        }
    }
}

- (void)axs_dialmate_showConfirmation:(NSString *)title
                              message:(NSString *)message
                              okColor:(UIColor *)okColor
                             keepOpen:(BOOL)keepOpen
                               action:(void (^)(void))action {
    self.confirmTitleLabel.text = title;
    self.confirmMessageLabel.text = message;
    self.pendingConfirmBlock = action;
    self.pendingConfirmKeepsCard = keepOpen;
    [self axs_dialmate_configureConfirmButtonsTwoButton:YES okTitle:@"确定" okColor:okColor busy:NO];
    [UIView animateWithDuration:0.2 animations:^{
        [self axs_dialmate_layoutCardForConfirm:YES];
    }];
}

- (void)axs_dialmate_showConfirmation:(NSString *)title message:(NSString *)message action:(void (^)(void))action {
    [self axs_dialmate_showConfirmation:title message:message okColor:UIColor.systemRedColor keepOpen:NO action:action];
}

- (void)axs_dialmate_showStatusTitle:(NSString *)title message:(NSString *)message busy:(BOOL)busy {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self axs_dialmate_showStatusTitle:title message:message busy:busy];
        });
        return;
    }
    if (!self.overlayWindow) return;
    self.confirmTitleLabel.text = title;
    self.confirmMessageLabel.text = message;
    self.pendingConfirmBlock = nil;
    self.pendingConfirmKeepsCard = NO;
    [self axs_dialmate_configureConfirmButtonsTwoButton:NO okTitle:@"知道了" okColor:UIColor.systemBlueColor busy:busy];
    [self axs_dialmate_layoutCardForConfirm:YES];
}

- (void)axs_dialmate_cancelConfirm {
    if (self.isBusy) return;
    self.pendingConfirmBlock = nil;
    self.pendingConfirmKeepsCard = NO;
    [UIView animateWithDuration:0.2 animations:^{
        [self axs_dialmate_layoutCardForConfirm:NO];
    }];
}

- (void)axs_dialmate_executeConfirm {
    if (self.isBusy) return;
    void (^block)(void) = self.pendingConfirmBlock;
    BOOL keepOpen = self.pendingConfirmKeepsCard;
    self.pendingConfirmBlock = nil;
    self.pendingConfirmKeepsCard = NO;
    if (keepOpen) {
        if (block) block();
        return;
    }
    [self axs_dialmate_dismiss];
    if (block) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    }
}

- (void)axs_dialmate_performUicacheRefresh {
    NSUInteger gen = self.animGeneration;
    [self axs_dialmate_showStatusTitle:@"正在刷新图标缓存…"
                               message:@"正在重建应用与图标缓存，请稍候。"
                                  busy:YES];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL daemonAlive = axs_dialmate_pingAudioServiceSync(1.2);
        if (daemonAlive) {
            uint64_t prevSeq = 0;
            (void)axs_dialmate_readUicacheState(NULL, &prevSeq);

            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block AxsDialMateUicacheStatus finalStatus = AxsDialMateUicacheStatusIdle;
            int token = NOTIFY_TOKEN_INVALID;
            dispatch_queue_t cbQueue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
            uint32_t reg = notify_register_dispatch(AxsDialMateSystemUicacheDoneNotify.UTF8String, &token, cbQueue, ^(int t) {
                (void)t;
                AxsDialMateUicacheStatus st = AxsDialMateUicacheStatusIdle;
                uint64_t seq = 0;
                if (axs_dialmate_readUicacheState(&st, &seq) && seq > prevSeq &&
                    (st == AxsDialMateUicacheStatusSucceeded || st == AxsDialMateUicacheStatusFailed)) {
                    finalStatus = st;
                    dispatch_semaphore_signal(sem);
                }
            });

            axs_dialmate_sendUicacheCommand();
            long waitRes = (reg == NOTIFY_STATUS_OK)
                ? dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60.0 * NSEC_PER_SEC)))
                : 1;
            if (token != NOTIFY_TOKEN_INVALID) notify_cancel(token);

            // Re-read once in case state updated right before observer registration completed.
            if (waitRes != 0) {
                AxsDialMateUicacheStatus st = AxsDialMateUicacheStatusIdle;
                uint64_t seq = 0;
                if (axs_dialmate_readUicacheState(&st, &seq) && seq > prevSeq) {
                    finalStatus = st;
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != self.animGeneration) return;
                if (finalStatus == AxsDialMateUicacheStatusSucceeded) {
                    [self axs_dialmate_showStatusTitle:@"图标缓存已刷新"
                                               message:@"正在注销桌面以应用更改…"
                                                  busy:YES];
                    // Fallback respring if daemon's sbreload didn't already restart SpringBoard.
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        axs_dialmate_pmRespring();
                    });
                } else {
                    [self axs_dialmate_showStatusTitle:@"刷新图标缓存失败"
                                               message:@"未能完成 uicache，请检查 uikittools 或越狱环境。"
                                                  busy:NO];
                }
            });
            return;
        }

        // Fallback when LaunchDaemon isn't running (e.g. before first reboot or rootful without daemon).
        BOOL forceOK = axs_dialmate_pmRunToolSync(@"/usr/bin/uicache", @[@"-a", @"-f"]);
        BOOL allOK = axs_dialmate_pmRunToolSync(@"/usr/bin/uicache", @[@"-a"]);
        BOOL ok = forceOK || allOK;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != self.animGeneration) return;
            if (ok) {
                [self axs_dialmate_showStatusTitle:@"图标缓存已刷新"
                                           message:@"正在注销桌面以应用更改…"
                                              busy:YES];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    axs_dialmate_pmRespring();
                });
            } else {
                [self axs_dialmate_showStatusTitle:@"刷新图标缓存失败"
                                           message:@"后台服务未响应，请重启设备或检查越狱服务状态。"
                                              busy:NO];
            }
        });
    });
}

- (void)axs_dialmate_rowTapped:(UIButton *)sender {
    switch ((AxsDialMatePowerAction)sender.tag) {
        case AxsDialMatePowerActionEditHome: {
            void (^handler)(void) = self.axs_dialmate_enterHomeEditingHandler;
            [self axs_dialmate_dismiss];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (handler) {
                    handler();
                    return;
                }
                Class icCls = NSClassFromString(@"SBIconController");
                if (icCls && [icCls respondsToSelector:@selector(sharedInstance)]) {
                    id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
                    id mgr = (ic && [ic respondsToSelector:@selector(iconManager)])
                        ? ((id(*)(id, SEL))objc_msgSend)(ic, @selector(iconManager)) : nil;
                    if (mgr && [mgr respondsToSelector:@selector(setEditing:withFeedbackBehavior:)]) {
                        ((void(*)(id, SEL, BOOL, id))objc_msgSend)(mgr, @selector(setEditing:withFeedbackBehavior:), YES, nil);
                    } else if (mgr && [mgr respondsToSelector:@selector(setEditing:)]) {
                        ((void(*)(id, SEL, BOOL))objc_msgSend)(mgr, @selector(setEditing:), YES);
                    }
                }
            });
            break;
        }
        case AxsDialMatePowerActionLock: {
            [self axs_dialmate_dismiss];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIApplication *app = [UIApplication sharedApplication];
                if ([app respondsToSelector:@selector(_simulateLockButtonPress)]) {
                    [app _simulateLockButtonPress];
                }
            });
            break;
        }
        case AxsDialMatePowerActionRespring: {
            [self axs_dialmate_dismiss];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                axs_dialmate_pmRespring();
            });
            break;
        }
        case AxsDialMatePowerActionUicache: {
            [self axs_dialmate_showConfirmation:@"确认刷新图标缓存？"
                                        message:@"将重建应用与图标缓存，完成后自动注销桌面。"
                                        okColor:UIColor.systemBlueColor
                                       keepOpen:YES
                                         action:^{ [self axs_dialmate_performUicacheRefresh]; }];
            break;
        }
        case AxsDialMatePowerActionSafeMode: {
            [self axs_dialmate_showConfirmation:@"确认进入安全模式？"
                                        message:@"将向 SpringBoard 发送 SIGSEGV 以进入安全模式。"
                                         action:^{ axs_dialmate_pmSafeMode(); }];
            break;
        }
        case AxsDialMatePowerActionReboot: {
            [self axs_dialmate_showConfirmation:@"确认重启设备？"
                                        message:@"设备将立即重启，越狱状态需按流程重新激活。"
                                         action:^{ axs_dialmate_pmShutdownOrReboot(YES); }];
            break;
        }
        case AxsDialMatePowerActionShutdown: {
            [self axs_dialmate_showConfirmation:@"确认关机？"
                                        message:@"设备将立即关闭电源。"
                                         action:^{ axs_dialmate_pmShutdownOrReboot(NO); }];
            break;
        }
        case AxsDialMatePowerActionCancel:
        default:
            [self axs_dialmate_dismiss];
            break;
    }
}

- (void)axs_dialmate_toggle {
    if (self.isVisible) {
        [self axs_dialmate_dismiss];
    } else {
        [self axs_dialmate_show];
    }
}

- (void)axs_dialmate_show {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_show]; });
        return;
    }
    if (self.isVisible) return;
    [self axs_dialmate_ensureWindow];
    UIWindowScene *activeScene = axs_dialmate_pmPrimaryScene();
    if (activeScene && self.overlayWindow.windowScene != activeScene) {
        self.overlayWindow.windowScene = activeScene;
    }

    self.animGeneration += 1;
    self.pendingConfirmBlock = nil;
    self.pendingConfirmKeepsCard = NO;
    self.isBusy = NO;
    self.isVisible = YES;
    self.overlayWindow.frame = UIScreen.mainScreen.bounds;
    [self axs_dialmate_layoutCardForConfirm:NO];
    self.overlayWindow.hidden = NO;
    self.cardView.alpha = 0.0;
    self.cardView.transform = CGAffineTransformMakeScale(0.92, 0.92);
    self.backdropView.alpha = 0.0;

    [UIView animateWithDuration:0.26
                          delay:0
         usingSpringWithDamping:0.84
          initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.cardView.alpha = 1.0;
        self.cardView.transform = CGAffineTransformIdentity;
        self.backdropView.alpha = 1.0;
    } completion:nil];
}

- (void)axs_dialmate_dismiss {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_dismiss]; });
        return;
    }
    if (!self.isVisible && (!self.overlayWindow || self.overlayWindow.hidden)) return;
    self.isVisible = NO;
    self.isBusy = NO;
    self.pendingConfirmBlock = nil;
    self.pendingConfirmKeepsCard = NO;
    self.animGeneration += 1;
    NSUInteger gen = self.animGeneration;
    [UIView animateWithDuration:0.18
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.cardView.alpha = 0.0;
        self.cardView.transform = CGAffineTransformMakeScale(0.94, 0.94);
        self.backdropView.alpha = 0.0;
    } completion:^(BOOL finished) {
        (void)finished;
        if (gen != self.animGeneration) return;
        // 关闭动画结束后回收整套电源菜单 UIWindow 与毛玻璃图层，平时零常驻占用。
        self.overlayWindow.hidden = YES;
        self.overlayWindow.rootViewController = nil;
        self.overlayWindow = nil;
        self.backdropView = nil;
        self.cardView = nil;
        self.menuContainer = nil;
        self.confirmContainer = nil;
        self.confirmTitleLabel = nil;
        self.confirmMessageLabel = nil;
        self.confirmVerticalSep = nil;
        self.confirmCancelButton = nil;
        self.confirmOkButton = nil;
        self.confirmSpinner = nil;
    }];
}

- (void)axs_dialmate_handleBackdropTap:(UITapGestureRecognizer *)gesture {
    (void)gesture;
    if (self.isBusy) return;
    [self axs_dialmate_dismiss];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    CGPoint pt = [touch locationInView:self.overlayWindow.rootViewController.view];
    return !CGRectContainsPoint(self.cardView.frame, pt);
}

@end
