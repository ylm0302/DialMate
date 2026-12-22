#import "AxsDialMateRecordOverlay.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMateRecordStore.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

@interface AxsDialMateRecordOverlayRootVC : UIViewController
@end

@implementation AxsDialMateRecordOverlayRootVC
- (BOOL)prefersStatusBarHidden { return NO; }
- (void)loadView {
    UIView *v = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    v.backgroundColor = UIColor.clearColor;
    self.view = v;
}
@end

@interface AxsDialMateRecordOverlayWindow : UIWindow
@property (nonatomic, weak) UIView *interactivePill;
@end

@implementation AxsDialMateRecordOverlayWindow
- (BOOL)_canBecomeKeyWindow { return NO; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *pill = self.interactivePill;
    if (!pill || pill.hidden || pill.alpha < 0.01) return nil;
    CGPoint pt = [self convertPoint:point toView:pill];
    if (CGRectContainsPoint(CGRectInset(pill.bounds, -6.0, -6.0), pt)) {
        return [pill hitTest:pt withEvent:event] ?: pill;
    }
    return nil;
}
@end

@interface AxsDialMateRecordOverlay ()
@property (nonatomic, strong) AxsDialMateRecordOverlayWindow *window;
@property (nonatomic, strong) UIView *pillView;
@property (nonatomic, strong) UIImageView *micIconView;
@property (nonatomic, strong) UIView *dotIconView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) BOOL hasActiveCall;
@property (nonatomic) BOOL isRecording;
@property (nonatomic) NSTimeInterval recordingStartedAt;
@property (nonatomic, copy) NSString *callerName;
@property (nonatomic, copy) NSString *phoneNumber;
@property (nonatomic, copy) NSString *direction;
@property (nonatomic, copy) NSString *callSource;
@property (nonatomic, copy) NSString *callUUID;
@property (nonatomic) CGPoint customOrigin;
@property (nonatomic) BOOL hasCustomOrigin;
@end

static void axs_dialmate_overlayRecordStateChanged(CFNotificationCenterRef center, void *observer,
                                                   CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)name; (void)object; (void)info;
    AxsDialMateRecordOverlay *ov = (__bridge AxsDialMateRecordOverlay *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [ov axs_dialmate_refreshState];
    });
}

@implementation AxsDialMateRecordOverlay

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateRecordOverlay *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_onPrefsChanged:)
                                                   name:AxsDialMatePreferencesChanged
                                                 object:nil];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        axs_dialmate_overlayRecordStateChanged,
                                        (__bridge CFStringRef)AxsDialMateRecordStateChangedNotify,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)dealloc {
    [self.timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

- (void)axs_dialmate_onPrefsChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self axs_dialmate_refreshState];
    });
}

- (UIWindowScene *)axs_dialmate_windowScene {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)s;
        }
    }
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)s;
    }
    return nil;
}

- (BOOL)axs_dialmate_ensureWindow {
    if (self.window) return YES;
    UIWindowScene *scene = [self axs_dialmate_windowScene];
    if (!scene) return NO;

    AxsDialMateRecordOverlayWindow *win = [[AxsDialMateRecordOverlayWindow alloc] initWithWindowScene:scene];
    // Stay above Lock Screen (CoverSheet ~1060) and full-screen InCallService transient overlay (~2000).
    win.windowLevel = UIWindowLevelAlert + 500.0;
    win.backgroundColor = UIColor.clearColor;
    win.rootViewController = [[AxsDialMateRecordOverlayRootVC alloc] init];

    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 88, 28)];
    pill.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    pill.layer.cornerRadius = 14.0;
    pill.layer.borderWidth = 0.8;
    pill.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.22].CGColor;
    pill.clipsToBounds = YES;

    UIImageView *mic = [[UIImageView alloc] initWithFrame:CGRectMake(9, 6, 15, 16)];
    mic.contentMode = UIViewContentModeScaleAspectFit;
    mic.image = [UIImage systemImageNamed:@"mic.fill"];
    mic.tintColor = [UIColor systemRedColor];
    [pill addSubview:mic];

    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(10, 9, 10, 10)];
    dot.backgroundColor = [UIColor systemRedColor];
    dot.layer.cornerRadius = 5.0;
    dot.hidden = YES;
    [pill addSubview:dot];

    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(28, 4, 54, 20)];
    lbl.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    lbl.textColor = [UIColor whiteColor];
    lbl.textAlignment = NSTextAlignmentLeft;
    lbl.text = @"录音";
    [pill addSubview:lbl];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(axs_dialmate_handlePillTap:)];
    [pill addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(axs_dialmate_handlePillPan:)];
    [pill addGestureRecognizer:pan];

    [win.rootViewController.view addSubview:pill];
    win.interactivePill = pill;

    self.window = win;
    self.pillView = pill;
    self.micIconView = mic;
    self.dotIconView = dot;
    self.statusLabel = lbl;
    return YES;
}

- (void)axs_dialmate_layoutPill {
    if (!self.window || !self.pillView) return;
    [self.statusLabel sizeToFit];
    CGFloat textW = ceil(self.statusLabel.bounds.size.width);
    CGFloat pillW = MAX(68.0, 28.0 + textW + 10.0);
    CGFloat pillH = 28.0;
    CGRect bounds = self.window.bounds;

    CGFloat x, y;
    if (self.hasCustomOrigin) {
        x = fmax(8.0, fmin(CGRectGetWidth(bounds) - pillW - 8.0, self.customOrigin.x));
        y = fmax(42.0, fmin(CGRectGetHeight(bounds) - pillH - 40.0, self.customOrigin.y));
    } else {
        x = CGRectGetWidth(bounds) - pillW - 14.0;
        y = 50.0;
    }
    self.pillView.frame = CGRectMake(x, y, pillW, pillH);
    self.statusLabel.frame = CGRectMake(27.0, 4.0, textW + 2.0, 20.0);
}

- (void)axs_dialmate_updatePulseAnimation:(UIView *)iconView active:(BOOL)active {
    static NSString * const kPulseKey = @"axs_dialmate_rec_pulse";
    if (!iconView) return;
    if (active) {
        if (![iconView.layer animationForKey:kPulseKey]) {
            CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
            anim.fromValue = @(1.0);
            anim.toValue = @(0.25);
            anim.duration = 0.85;
            anim.autoreverses = YES;
            anim.repeatCount = HUGE_VALF;
            anim.removedOnCompletion = NO;
            if (@available(iOS 15.0, *)) {
                anim.preferredFrameRateRange = CAFrameRateRangeMake(20.0f, 30.0f, 30.0f);
            }
            [iconView.layer addAnimation:anim forKey:kPulseKey];
        }
    } else {
        [iconView.layer removeAnimationForKey:kPulseKey];
        iconView.layer.opacity = 1.0f;
    }
}

- (void)axs_dialmate_handlePillTap:(UITapGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) return;
    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    NSInteger fmtRaw = [[cfg axs_dialmate_valueForKey:@"recordFormat" defaultValue:@(0)] integerValue];
    AxsDialMateRecordFormat fmt = (fmtRaw >= 0 && fmtRaw <= 2)
        ? (AxsDialMateRecordFormat)fmtRaw : AxsDialMateRecordFormatStereoMP3;
    axs_dialmate_sendToggleRecordingCommand(self.callerName, self.phoneNumber, self.direction,
                                            self.callSource, fmt, self.callUUID);
}

- (void)axs_dialmate_handlePillPan:(UIPanGestureRecognizer *)gr {
    if (!self.window || !self.pillView) return;
    CGPoint delta = [gr translationInView:self.window.rootViewController.view];
    [gr setTranslation:CGPointZero inView:self.window.rootViewController.view];
    CGRect frame = self.pillView.frame;
    CGRect bounds = self.window.bounds;
    frame.origin.x = fmax(8.0, fmin(CGRectGetWidth(bounds) - frame.size.width - 8.0, frame.origin.x + delta.x));
    frame.origin.y = fmax(42.0, fmin(CGRectGetHeight(bounds) - frame.size.height - 40.0, frame.origin.y + delta.y));
    self.pillView.frame = frame;
    self.customOrigin = frame.origin;
    self.hasCustomOrigin = YES;
}

- (void)axs_dialmate_updateActiveCall:(BOOL)hasActiveCall
                           callerName:(NSString *)callerName
                          phoneNumber:(NSString *)phoneNumber
                            direction:(NSString *)direction
                           callSource:(NSString *)callSource
                             callUUID:(NSString *)callUUID {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hasActiveCall = hasActiveCall;
        if (hasActiveCall) {
            if (callerName.length) self.callerName = callerName;
            if (phoneNumber.length) self.phoneNumber = phoneNumber;
            if (direction.length) self.direction = direction;
            if (callSource.length) self.callSource = callSource;
            if (callUUID.length) self.callUUID = callUUID;
        } else {
            self.callerName = nil;
            self.phoneNumber = nil;
            self.direction = nil;
            self.callSource = nil;
            self.callUUID = nil;
        }
        [self axs_dialmate_refreshState];
    });
}

- (void)axs_dialmate_tickTimer {
    if (!self.isRecording || !self.window || self.window.hidden) return;
    NSTimeInterval elapsed = fmax(0.0, [NSDate date].timeIntervalSince1970 - self.recordingStartedAt);
    NSInteger s = (NSInteger)llround(elapsed);
    self.statusLabel.text = [NSString stringWithFormat:@"%02ld:%02ld", (long)(s / 60), (long)(s % 60)];
    [self axs_dialmate_layoutPill];
}

- (void)axs_dialmate_refreshState {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_refreshState]; });
        return;
    }
    NSTimeInterval startedAt = 0;
    BOOL recording = axs_dialmate_isRecordingActive(&startedAt);
    self.isRecording = recording;
    self.recordingStartedAt = startedAt > 0 ? startedAt : [NSDate date].timeIntervalSince1970;

    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    BOOL enabled = [cfg axs_dialmate_isEnabled] && [cfg axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO];
    BOOL showStatus = [cfg axs_dialmate_flagForKey:@"isShowRecordStatus" defaultValue:YES];
    NSInteger iconStyle = [[cfg axs_dialmate_valueForKey:@"recordStatusIcon" defaultValue:@(0)] integerValue];

    // Strictly respect the "显示录音状态" (isShowRecordStatus) switch: when OFF, never show the floating status pill.
    BOOL shouldShow = enabled && showStatus && (recording || self.hasActiveCall);

    if (!shouldShow) {
        [self.timer invalidate];
        self.timer = nil;
        if (self.window) {
            [self axs_dialmate_updatePulseAnimation:self.micIconView active:NO];
            [self axs_dialmate_updatePulseAnimation:self.dotIconView active:NO];
            // 非通话期释放浮标窗口与图层，保留 customOrigin，平时零常驻显存/内存占用。
            self.window.hidden = YES;
            self.window.interactivePill = nil;
            self.window.rootViewController = nil;
            self.window = nil;
            self.pillView = nil;
            self.micIconView = nil;
            self.dotIconView = nil;
            self.statusLabel = nil;
        }
        return;
    }

    if (![self axs_dialmate_ensureWindow]) return;

    BOOL useDot = (iconStyle == AxsDialMateRecordStatusIconDot);
    self.micIconView.hidden = useDot;
    self.dotIconView.hidden = !useDot;

    if (recording) {
        self.micIconView.tintColor = [UIColor systemRedColor];
        self.dotIconView.backgroundColor = [UIColor systemRedColor];
        self.pillView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
        [self axs_dialmate_updatePulseAnimation:(useDot ? self.dotIconView : self.micIconView) active:YES];
        [self axs_dialmate_updatePulseAnimation:(useDot ? self.micIconView : self.dotIconView) active:NO];
        [self axs_dialmate_tickTimer];
        if (!self.timer) {
            __weak AxsDialMateRecordOverlay *weakSelf = self;
            self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
                (void)t;
                [weakSelf axs_dialmate_tickTimer];
            }];
            self.timer.tolerance = 0.15;
            [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
        }
    } else {
        [self.timer invalidate];
        self.timer = nil;
        self.micIconView.tintColor = [UIColor whiteColor];
        self.dotIconView.backgroundColor = [UIColor systemGrayColor];
        self.pillView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.65];
        [self axs_dialmate_updatePulseAnimation:self.micIconView active:NO];
        [self axs_dialmate_updatePulseAnimation:self.dotIconView active:NO];
        self.statusLabel.text = @"录音";
        [self axs_dialmate_layoutPill];
    }

    self.window.hidden = NO;
}

@end
