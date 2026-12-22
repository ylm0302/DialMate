#import "AxsDialMateCallLocation.h"
#import "AxsDialMateLocationLookup.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecordStore.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static char axs_dialmate_callLocationObserverKey;
static char axs_dialmate_bannerRecordBtnKey;
static char axs_dialmate_labelViewBannerStyleKey;
// Verified from iOS 16 InCallService titleForControlType: switch table:
// 0=MUTE, 1=KEYPAD, 2=SPEAKER, 3=ROUTE, 4=ADD_CALL, 5=FACETIME, 6=CONTACTS, 8=HOLD, 9=SWAP, 10=MERGE
static const NSUInteger kAxsDialMateFaceTimeControlType = 5;

static BOOL axs_dialmate_shouldShowBannerRecordButton(void) {
    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    return [cfg axs_dialmate_isEnabled] &&
           [cfg axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO];
}

static BOOL axs_dialmate_isLightTextColor(UIColor *color, UITraitCollection *traits) {
    if (!color) return YES;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    if (!resolved) return YES;
    CGFloat w = 0, a = 1;
    if ([resolved getWhite:&w alpha:&a]) return w > 0.55;
    CGFloat r = 0, g = 0, b = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.55;
    }
    return YES;
}

@interface AxsDialMateBannerRecordButton : UIButton
@property (nonatomic) BOOL hasAppliedState;
@property (nonatomic) BOOL lastActive;
@property (nonatomic) BOOL lastIsLightText;
- (void)axs_dialmate_applyRecordingState:(BOOL)active isLightText:(BOOL)isLightText;
@end

static NSString * const kAxsDialMateBannerPulseKey = @"axs_dialmate_banner_rec_pulse";

static UIImage *axs_dialmate_bannerRecordIcon(BOOL active) {
    static UIImage *idleImg;
    static UIImage *activeImg;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIImageSymbolConfiguration *idleCfg =
            [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightSemibold];
        UIImageSymbolConfiguration *activeCfg =
            [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightBold];
        idleImg = [[UIImage systemImageNamed:@"mic.fill" withConfiguration:idleCfg]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        activeImg = [[UIImage systemImageNamed:@"record.circle.fill" withConfiguration:activeCfg]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return active ? activeImg : idleImg;
}

@implementation AxsDialMateBannerRecordButton

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        [self.imageView.layer removeAnimationForKey:kAxsDialMateBannerPulseKey];
        self.imageView.layer.opacity = 1.0f;
    } else if (self.hasAppliedState && self.lastActive &&
               ![self.imageView.layer animationForKey:kAxsDialMateBannerPulseKey]) {
        self.hasAppliedState = NO;
        [self axs_dialmate_applyRecordingState:self.lastActive isLightText:self.lastIsLightText];
    }
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    // 扩大紧凑圆形按钮的可点击热区，避免在来电小窗口误触展开全屏。
    return CGRectContainsPoint(CGRectInset(self.bounds, -10.0, -10.0), point);
}

- (void)axs_dialmate_applyRecordingState:(BOOL)active isLightText:(BOOL)isLightText {
    BOOL needsAnimRefresh = active && self.window && ![self.imageView.layer animationForKey:kAxsDialMateBannerPulseKey];
    if (self.hasAppliedState && self.lastActive == active && self.lastIsLightText == isLightText && !needsAnimRefresh) {
        return;
    }
    self.hasAppliedState = YES;
    self.lastActive = active;
    self.lastIsLightText = isLightText;

    UIImage *icon = axs_dialmate_bannerRecordIcon(active);
    [self setImage:icon forState:UIControlStateNormal];
    [self setImage:icon forState:UIControlStateHighlighted];
    [self setImage:icon forState:UIControlStateSelected];

    if (active) {
        self.backgroundColor = [UIColor systemRedColor];
        self.tintColor = [UIColor whiteColor];
        if (self.window && ![self.imageView.layer animationForKey:kAxsDialMateBannerPulseKey]) {
            CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
            anim.fromValue = @(1.0);
            anim.toValue = @(0.35);
            anim.duration = 0.85;
            anim.autoreverses = YES;
            anim.repeatCount = HUGE_VALF;
            anim.removedOnCompletion = NO;
            if (@available(iOS 15.0, *)) {
                anim.preferredFrameRateRange = CAFrameRateRangeMake(20.0f, 30.0f, 30.0f);
            }
            [self.imageView.layer addAnimation:anim forKey:kAxsDialMateBannerPulseKey];
        }
    } else {
        [self.imageView.layer removeAnimationForKey:kAxsDialMateBannerPulseKey];
        self.imageView.layer.opacity = 1.0f;
        self.backgroundColor = isLightText
            ? [UIColor colorWithWhite:1.0 alpha:0.22]
            : [UIColor colorWithWhite:0.0 alpha:0.12];
        self.tintColor = isLightText ? [UIColor whiteColor] : [UIColor labelColor];
    }
    self.selected = active;
    self.accessibilityLabel = active ? @"停止录音" : @"开始录音";
}

@end

static BOOL axs_dialmate_shouldReplaceFaceTimeButton(void) {
    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    return [cfg axs_dialmate_isEnabled] &&
           [cfg axs_dialmate_flagForKey:@"isCallRecord" defaultValue:NO] &&
           [cfg axs_dialmate_flagForKey:@"isReplaceFaceTimeBtn" defaultValue:YES];
}

static BOOL axs_dialmate_isFaceTimeControlTypeOrButton(NSUInteger controlType, UIButton *button) {
    if (controlType == kAxsDialMateFaceTimeControlType) return YES;
    if (button) {
        NSString *t = [button titleForState:UIControlStateNormal];
        if (t.length && [t rangeOfString:@"FaceTime" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static UIImage *axs_dialmate_recordControlIcon(BOOL active) {
    UIImageSymbolConfiguration *symCfg =
        [UIImageSymbolConfiguration configurationWithPointSize:28.0 weight:UIImageSymbolWeightRegular];
    if (active) {
        UIImage *img = [UIImage systemImageNamed:@"record.circle.fill" withConfiguration:symCfg];
        if (!img) return nil;
        return [img imageWithTintColor:[UIColor systemRedColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    UIImage *img = [UIImage systemImageNamed:@"mic.fill" withConfiguration:symCfg];
    return img ? [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] : nil;
}

static void axs_dialmate_styleRecordButton(PHAudioControlsButton *button) {
    if (!button || ![button isKindOfClass:[UIButton class]]) return;
    BOOL active = axs_dialmate_isRecordingActive(NULL);
    NSString *title = active ? @"录音中" : @"录音";
    UIImage *icon = axs_dialmate_recordControlIcon(active);

    [button setTitle:title forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateSelected];
    [button setTitle:title forState:UIControlStateHighlighted];
    [button setTitle:title forState:UIControlStateDisabled];

    if (icon) {
        if ([button respondsToSelector:@selector(setControlImage:)]) {
            button.controlImage = icon;
        }
        [button setImage:icon forState:UIControlStateNormal];
        [button setImage:icon forState:UIControlStateSelected];
        [button setImage:icon forState:UIControlStateHighlighted];
        [button setImage:icon forState:UIControlStateDisabled];
    }
    button.enabled = YES;
    button.selected = active;
    if ([button respondsToSelector:@selector(updateViews)]) {
        [button updateViews];
    }
    if (active) {
        button.imageView.tintColor = [UIColor systemRedColor];
    }
}

static void axs_dialmate_patchControlsView(PHAudioCallControlsView *controlsView) {
    if (!controlsView || !axs_dialmate_shouldReplaceFaceTimeButton()) return;
    PHAudioControlsButton *ftBtn = nil;
    if ([controlsView respondsToSelector:@selector(buttonForControlType:)]) {
        ftBtn = [controlsView buttonForControlType:kAxsDialMateFaceTimeControlType];
    }
    if (ftBtn) {
        axs_dialmate_styleRecordButton(ftBtn);
    }
    NSArray *buttons = nil;
    @try {
        buttons = [controlsView valueForKey:@"buttonsArray"];
    } @catch (NSException *e) {
        (void)e;
    }
    if ([buttons isKindOfClass:[NSArray class]]) {
        for (id obj in buttons) {
            if (![obj isKindOfClass:[UIButton class]]) continue;
            PHAudioControlsButton *btn = (PHAudioControlsButton *)obj;
            NSUInteger ctype = [btn respondsToSelector:@selector(controlType)] ? btn.controlType : NSUIntegerMax;
            if (axs_dialmate_isFaceTimeControlTypeOrButton(ctype, btn)) {
                axs_dialmate_styleRecordButton(btn);
            }
        }
    }
}

static void axs_dialmate_reloadAudioControlsUI(PHAudioCallControlsViewController *vc) {
    if (!vc) return;
    PHAudioCallControlsView *controlsView = nil;
    @try {
        controlsView = [vc valueForKey:@"controlsView"];
    } @catch (NSException *e) {
        (void)e;
    }
    if (controlsView) {
        if ([controlsView respondsToSelector:@selector(reloadButtonViews)]) {
            [controlsView reloadButtonViews];
        }
        if ([controlsView respondsToSelector:@selector(reloadButtonViewStates)]) {
            [controlsView reloadButtonViewStates];
        }
        axs_dialmate_patchControlsView(controlsView);
    }
}

static void axs_dialmate_toggleRecordFromInCall(void) {
    // Post pure Darwin notification handled by SpringBoard (avoids InCallService sandbox file restrictions).
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)AxsDialMateRecordToggleFromInCallNotify,
                                         NULL, NULL, true);
}

@interface AxsDialMateInCallRecordBridge : NSObject
@property (nonatomic, strong) NSHashTable<PHAudioCallControlsViewController *> *controllers;
@property (nonatomic, strong) NSHashTable<PHAudioCallControlsView *> *views;
@property (nonatomic, strong) NSHashTable<PHSingleCallParticipantLabelView *> *bannerLabelViews;
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_registerController:(PHAudioCallControlsViewController *)vc;
- (void)axs_dialmate_registerControlsView:(PHAudioCallControlsView *)view;
- (void)axs_dialmate_registerBannerLabelView:(PHSingleCallParticipantLabelView *)view;
- (void)axs_dialmate_bannerRecordButtonTapped:(id)sender;
- (void)axs_dialmate_refreshAll;
@end

static BOOL axs_dialmate_isBannerLabelView(PHSingleCallParticipantLabelView *labelView) {
    if (!labelView) return NO;
    if ([labelView respondsToSelector:@selector(isDisplayStyleBanner)]) {
        return [labelView isDisplayStyleBanner];
    }
    NSNumber *flag = objc_getAssociatedObject(labelView, &axs_dialmate_labelViewBannerStyleKey);
    return flag ? flag.boolValue : NO;
}

static PHSingleCallParticipantLabelView *axs_dialmate_singleLabelViewFrom(
    PHCallParticipantsViewController *vc, UIView *participantsView) {
    UIView *container = participantsView;
    if (!container && vc && [vc respondsToSelector:@selector(participantsView)]) {
        container = vc.participantsView;
    }
    if (container && [container respondsToSelector:@selector(singleCallLabelView)]) {
        id v = ((PHCallParticipantsView *)container).singleCallLabelView;
        if ([v isKindOfClass:[UIView class]]) {
            return (PHSingleCallParticipantLabelView *)v;
        }
    }
    return nil;
}

static BOOL axs_dialmate_isBannerDisplayStyle(PHCallParticipantsViewController *vc, UIView *participantsView) {
    PHSingleCallParticipantLabelView *singleView = axs_dialmate_singleLabelViewFrom(vc, participantsView);
    if (singleView && [singleView respondsToSelector:@selector(isDisplayStyleBanner)]) {
        return [singleView isDisplayStyleBanner];
    }
    if (vc && [vc respondsToSelector:@selector(callDisplayStyleManager)]) {
        ICSCallDisplayStyleManager *mgr = vc.callDisplayStyleManager;
        if (mgr && [mgr respondsToSelector:@selector(callDisplayStyle)]) {
            // iOS 16 ICSCallDisplayStyle: 0 = Banner（来电小窗口）
            return mgr.callDisplayStyle == 0;
        }
    }
    return NO;
}

static void axs_dialmate_syncBannerLabelView(PHSingleCallParticipantLabelView *labelView, NSNumber *knownBannerFlag) {
    if (!labelView || ![labelView isKindOfClass:[UIView class]]) return;
    if (knownBannerFlag != nil) {
        objc_setAssociatedObject(labelView, &axs_dialmate_labelViewBannerStyleKey,
                                 knownBannerFlag, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL isBanner = axs_dialmate_isBannerLabelView(labelView);
    if (isBanner && [labelView respondsToSelector:@selector(statusLabel)]) {
        UILabel *statusLabel = labelView.statusLabel;
        if ([statusLabel isKindOfClass:[UILabel class]] && !statusLabel.adjustsFontSizeToFitWidth) {
            statusLabel.adjustsFontSizeToFitWidth = YES;
            statusLabel.minimumScaleFactor = 0.78;
        }
    }

    AxsDialMateBannerRecordButton *btn = objc_getAssociatedObject(labelView, &axs_dialmate_bannerRecordBtnKey);
    BOOL shouldShow = isBanner && axs_dialmate_shouldShowBannerRecordButton();
    if (!shouldShow) {
        if (btn && !btn.hidden) {
            [btn.imageView.layer removeAnimationForKey:kAxsDialMateBannerPulseKey];
            btn.hidden = YES;
        }
        return;
    }

    [AxsDialMateInCallRecordBridge.axs_dialmate_shared axs_dialmate_registerBannerLabelView:labelView];

    if (!btn) {
        btn = [AxsDialMateBannerRecordButton buttonWithType:UIButtonTypeCustom];
        btn.layer.cornerRadius = 12.0;
        btn.layer.masksToBounds = YES;
        btn.userInteractionEnabled = YES;
        // 参照电话助手挂独立 UITapGestureRecognizer，确保点击小窗录音按钮时优先消费单击，不触发 bannerTapped: 展开全屏。
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:AxsDialMateInCallRecordBridge.axs_dialmate_shared
                    action:@selector(axs_dialmate_bannerRecordButtonTapped:)];
        tap.numberOfTapsRequired = 1;
        tap.cancelsTouchesInView = YES;
        [btn addGestureRecognizer:tap];
        objc_setAssociatedObject(labelView, &axs_dialmate_bannerRecordBtnKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (btn.superview != labelView) {
        [labelView addSubview:btn];
    }
    if (!labelView.userInteractionEnabled) {
        labelView.userInteractionEnabled = YES;
    }

    CGRect bounds = labelView.bounds;
    CGFloat sz = 24.0;
    UILabel *marquee = [labelView respondsToSelector:@selector(participantMarqueeLabel)]
        ? labelView.participantMarqueeLabel : nil;
    BOOL isLightText = [marquee isKindOfClass:[UILabel class]]
        ? axs_dialmate_isLightTextColor(marquee.textColor, labelView.traitCollection)
        : (labelView.traitCollection.userInterfaceStyle != UIUserInterfaceStyleLight);

    if (CGRectGetWidth(bounds) >= sz && CGRectGetHeight(bounds) >= 14.0) {
        CGRect targetFrame = CGRectZero;
        if ([marquee isKindOfClass:[UILabel class]] && CGRectGetWidth(marquee.bounds) > 1.0) {
            CGRect mf = [marquee convertRect:marquee.bounds toView:labelView];
            CGSize fit = [marquee sizeThatFits:CGSizeMake(CGFLOAT_MAX, MAX(16.0, CGRectGetHeight(mf)))];
            CGFloat textW = MIN(ceil(fit.width), CGRectGetWidth(mf));
            CGFloat x = CGRectGetMinX(mf) + textW + 6.0;
            CGFloat maxX = MAX(0.0, CGRectGetWidth(bounds) - sz - 2.0);
            x = fmax(0.0, fmin(maxX, x));
            CGFloat y = CGRectGetMidY(mf) - sz * 0.5;
            if (CGRectGetHeight(bounds) >= sz) {
                y = fmax(0.0, fmin(CGRectGetHeight(bounds) - sz, y));
            }
            targetFrame = CGRectMake(x, y, sz, sz);
        } else {
            CGFloat x = MAX(0.0, CGRectGetWidth(bounds) - sz - 2.0);
            CGFloat y = MAX(0.0, (CGRectGetHeight(bounds) - sz) * 0.5);
            targetFrame = CGRectMake(x, y, sz, sz);
        }
        if (!CGRectEqualToRect(btn.frame, targetFrame)) {
            btn.frame = targetFrame;
        }
    }

    [btn axs_dialmate_applyRecordingState:axs_dialmate_isRecordingActive(NULL) isLightText:isLightText];
    if (btn.hidden) btn.hidden = NO;
    if (labelView.subviews.lastObject != btn) {
        [labelView bringSubviewToFront:btn];
    }
}

static void axs_dialmate_inCallRecordStateCallback(CFNotificationCenterRef center, void *observer,
                                                   CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    dispatch_async(dispatch_get_main_queue(), ^{
        [AxsDialMateInCallRecordBridge.axs_dialmate_shared axs_dialmate_refreshAll];
    });
}

@implementation AxsDialMateInCallRecordBridge

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateInCallRecordBridge *bridge;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bridge = [[self alloc] init];
    });
    return bridge;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _controllers = [NSHashTable weakObjectsHashTable];
        _views = [NSHashTable weakObjectsHashTable];
        _bannerLabelViews = [NSHashTable weakObjectsHashTable];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        axs_dialmate_inCallRecordStateCallback,
                                        (__bridge CFStringRef)AxsDialMateRecordStateChangedNotify,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_prefsChanged:)
                                                   name:AxsDialMatePreferencesChanged
                                                 object:nil];
    }
    return self;
}

- (void)axs_dialmate_prefsChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self axs_dialmate_refreshAll];
    });
}

- (void)axs_dialmate_registerController:(PHAudioCallControlsViewController *)vc {
    if (!vc) return;
    if (![self.controllers containsObject:vc]) {
        [self.controllers addObject:vc];
    }
}

- (void)axs_dialmate_registerControlsView:(PHAudioCallControlsView *)view {
    if (!view) return;
    if (![self.views containsObject:view]) {
        [self.views addObject:view];
    }
}

- (void)axs_dialmate_registerBannerLabelView:(PHSingleCallParticipantLabelView *)view {
    if (!view) return;
    if (![self.bannerLabelViews containsObject:view]) {
        [self.bannerLabelViews addObject:view];
    }
}

- (void)axs_dialmate_bannerRecordButtonTapped:(id)sender {
    if ([sender isKindOfClass:[UIGestureRecognizer class]] &&
        ((UIGestureRecognizer *)sender).state != UIGestureRecognizerStateEnded) {
        return;
    }
    if (!axs_dialmate_shouldShowBannerRecordButton()) return;
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    axs_dialmate_toggleRecordFromInCall();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self axs_dialmate_refreshAll];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self axs_dialmate_refreshAll];
    });
}

- (void)axs_dialmate_refreshAll {
    for (PHAudioCallControlsViewController *vc in self.controllers.allObjects) {
        axs_dialmate_reloadAudioControlsUI(vc);
    }
    for (PHAudioCallControlsView *v in self.views.allObjects) {
        axs_dialmate_patchControlsView(v);
    }
    for (PHSingleCallParticipantLabelView *lv in self.bannerLabelViews.allObjects) {
        axs_dialmate_syncBannerLabelView(lv, nil);
    }
}

@end

%group AxsDialMateInCallLocation

%hook PHCallParticipantsViewController

- (void)viewDidLoad {
    %orig;
    __weak PHCallParticipantsViewController *controller = (PHCallParticipantsViewController *)self;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
            (void)notification;
            PHCallParticipantsViewController *current = controller;
            if (current.viewIfLoaded.window) [current updateCallGroups];
        }];
    objc_setAssociatedObject(self, &axs_dialmate_callLocationObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    PHCallParticipantsViewController *vc = (PHCallParticipantsViewController *)self;
    BOOL isBanner = axs_dialmate_isBannerDisplayStyle(vc, nil);
    PHSingleCallParticipantLabelView *singleView = axs_dialmate_singleLabelViewFrom(vc, nil);
    if (singleView) {
        axs_dialmate_syncBannerLabelView(singleView, @(isBanner));
    }
}

- (void)dealloc {
    id observer = objc_getAssociatedObject(self, &axs_dialmate_callLocationObserverKey);
    if (observer) [NSNotificationCenter.defaultCenter removeObserver:observer];
    %orig;
}

- (CNKCallParticipantLabelDescriptor *)labelForParticipantAtIndex:(NSUInteger)index
    inParticipantsView:(UIView *)view allowsDuration:(BOOL)allowsDuration {
    CNKCallParticipantLabelDescriptor *descriptor = %orig;
    PHCallParticipantsViewController *vc = (PHCallParticipantsViewController *)self;
    BOOL isBanner = axs_dialmate_isBannerDisplayStyle(vc, view);
    PHSingleCallParticipantLabelView *singleView = axs_dialmate_singleLabelViewFrom(vc, view);
    if (singleView) {
        axs_dialmate_syncBannerLabelView(singleView, @(isBanner));
    }
    TUCall *call = [self callForParticipantAtIndex:index inParticipantsView:view];
    return axs_dialmate_locationDescriptorForBanner(descriptor, call, isBanner);
}

%end
%end

%group AxsDialMateBannerRecordButton

%hook PHSingleCallParticipantLabelView

- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        axs_dialmate_syncBannerLabelView((PHSingleCallParticipantLabelView *)self, nil);
    }
}

- (void)layoutSubviews {
    %orig;
    axs_dialmate_syncBannerLabelView((PHSingleCallParticipantLabelView *)self, nil);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    AxsDialMateBannerRecordButton *btn = objc_getAssociatedObject(self, &axs_dialmate_bannerRecordBtnKey);
    if (btn && !btn.hidden && btn.alpha > 0.01 && btn.userInteractionEnabled) {
        CGPoint pt = [(UIView *)self convertPoint:point toView:btn];
        if ([btn pointInside:pt withEvent:event]) {
            return btn;
        }
    }
    return %orig;
}

%end
%end

%group AxsDialMateBannerRecordConstraint

%hook PHSingleCallParticipantLabelView

- (void)updateParticipantMarqueeLabelHorizontalConstraint {
    %orig;
    axs_dialmate_syncBannerLabelView((PHSingleCallParticipantLabelView *)self, nil);
}

%end
%end

%group AxsDialMateLockCallButton

%hook PHBottomBar

- (void)setCurrentState:(NSInteger)state {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (state == 3 && [config axs_dialmate_isEnabled] &&
        [config axs_dialmate_flagForKey:@"isShowLockCallBtn" defaultValue:NO]) {
        %orig(0);
        return;
    }
    %orig;
}

- (void)setCurrentState:(NSInteger)state animated:(BOOL)animated animationCompletionBlock:(id)block {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (state == 3 && [config axs_dialmate_isEnabled] &&
        [config axs_dialmate_flagForKey:@"isShowLockCallBtn" defaultValue:NO]) {
        %orig(0, animated, block);
        return;
    }
    %orig;
}

%end
%end

%group AxsDialMateRecordFaceTimeController

%hook PHAudioCallControlsViewController

- (void)viewDidLoad {
    %orig;
    [AxsDialMateInCallRecordBridge.axs_dialmate_shared
        axs_dialmate_registerController:(PHAudioCallControlsViewController *)self];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    axs_dialmate_reloadAudioControlsUI((PHAudioCallControlsViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    axs_dialmate_reloadAudioControlsUI((PHAudioCallControlsViewController *)self);
    __weak PHAudioCallControlsViewController *weakSelf = (PHAudioCallControlsViewController *)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        axs_dialmate_reloadAudioControlsUI(weakSelf);
    });
}

- (BOOL)controlTypeIsEnabled:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        return YES;
    }
    return %orig;
}

- (BOOL)controlTypeIsSelected:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        return axs_dialmate_isRecordingActive(NULL);
    }
    return %orig;
}

- (NSString *)titleForControlType:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        return axs_dialmate_isRecordingActive(NULL) ? @"录音中" : @"录音";
    }
    return %orig;
}

- (UIImage *)imageForControlType:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        UIImage *img = axs_dialmate_recordControlIcon(axs_dialmate_isRecordingActive(NULL));
        if (img) return img;
    }
    return %orig;
}

- (void)controlTypeTapped:(NSUInteger)controlType forView:(UIView *)view {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        axs_dialmate_toggleRecordFromInCall();
        __weak PHAudioCallControlsViewController *weakSelf = (PHAudioCallControlsViewController *)self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            axs_dialmate_reloadAudioControlsUI(weakSelf);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            axs_dialmate_reloadAudioControlsUI(weakSelf);
        });
        return;
    }
    %orig;
}

- (void)controlTypeShortPressed:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        return;
    }
    %orig;
}

%end
%end

%group AxsDialMateRecordFaceTimeView

%hook PHAudioCallControlsView

- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        [AxsDialMateInCallRecordBridge.axs_dialmate_shared
            axs_dialmate_registerControlsView:(PHAudioCallControlsView *)self];
    }
    axs_dialmate_patchControlsView((PHAudioCallControlsView *)self);
}

- (void)reloadButtonViews {
    %orig;
    axs_dialmate_patchControlsView((PHAudioCallControlsView *)self);
}

- (void)reloadButtonViewStates {
    %orig;
    axs_dialmate_patchControlsView((PHAudioCallControlsView *)self);
}

- (void)assignControlType:(NSUInteger)controlType toButton:(PHAudioControlsButton *)button {
    %orig;
    if (axs_dialmate_shouldReplaceFaceTimeButton() &&
        axs_dialmate_isFaceTimeControlTypeOrButton(controlType, button)) {
        axs_dialmate_styleRecordButton(button);
    }
}

- (void)setSelectedState:(BOOL)selected forControlType:(NSUInteger)controlType {
    if (controlType == kAxsDialMateFaceTimeControlType && axs_dialmate_shouldReplaceFaceTimeButton()) {
        %orig(axs_dialmate_isRecordingActive(NULL), controlType);
        axs_dialmate_patchControlsView((PHAudioCallControlsView *)self);
        return;
    }
    %orig;
}

- (void)buttonTapped:(PHAudioControlsButton *)button {
    NSUInteger ctype = [button respondsToSelector:@selector(controlType)] ? button.controlType : NSUIntegerMax;
    if (axs_dialmate_shouldReplaceFaceTimeButton() &&
        axs_dialmate_isFaceTimeControlTypeOrButton(ctype, button)) {
        axs_dialmate_toggleRecordFromInCall();
        __weak PHAudioCallControlsView *weakSelf = (PHAudioCallControlsView *)self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            axs_dialmate_patchControlsView(weakSelf);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            axs_dialmate_patchControlsView(weakSelf);
        });
        return;
    }
    %orig;
}

%end
%end

%group AxsDialMateRecordFaceTimeButton

%hook PHAudioControlsButton

- (void)setEnabled:(BOOL)enabled {
    PHAudioControlsButton *btn = (PHAudioControlsButton *)self;
    if ([btn respondsToSelector:@selector(controlType)] &&
        btn.controlType == kAxsDialMateFaceTimeControlType &&
        axs_dialmate_shouldReplaceFaceTimeButton()) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setSelected:(BOOL)selected {
    PHAudioControlsButton *btn = (PHAudioControlsButton *)self;
    if ([btn respondsToSelector:@selector(controlType)] &&
        btn.controlType == kAxsDialMateFaceTimeControlType &&
        axs_dialmate_shouldReplaceFaceTimeButton()) {
        %orig(axs_dialmate_isRecordingActive(NULL));
        return;
    }
    %orig;
}

- (void)updateImageColor {
    %orig;
    PHAudioControlsButton *btn = (PHAudioControlsButton *)self;
    if ([btn respondsToSelector:@selector(controlType)] &&
        btn.controlType == kAxsDialMateFaceTimeControlType &&
        axs_dialmate_shouldReplaceFaceTimeButton()) {
        if (axs_dialmate_isRecordingActive(NULL)) {
            btn.imageView.tintColor = [UIColor systemRedColor];
        }
    }
}

%end
%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.InCallService"]) return;
        [AxsDialMateConfig axs_dialmate_shared];
        Class controller = NSClassFromString(@"PHCallParticipantsViewController");
        if (controller &&
            class_getInstanceMethod(controller, @selector(callForParticipantAtIndex:inParticipantsView:)) &&
            class_getInstanceMethod(controller, @selector(labelForParticipantAtIndex:inParticipantsView:allowsDuration:)) &&
            class_getInstanceMethod(controller, @selector(updateCallGroups))) {
            axs_dialmate_preloadLocations();
            %init(AxsDialMateInCallLocation, PHCallParticipantsViewController = controller);
        }
        Class bottomBar = NSClassFromString(@"PHBottomBar");
        if (bottomBar &&
            class_getInstanceMethod(bottomBar, @selector(setCurrentState:)) &&
            class_getInstanceMethod(bottomBar, @selector(setCurrentState:animated:animationCompletionBlock:))) {
            %init(AxsDialMateLockCallButton, PHBottomBar = bottomBar);
        }
        Class audioControlsCtrl = NSClassFromString(@"PHAudioCallControlsViewController");
        if (audioControlsCtrl) {
            %init(AxsDialMateRecordFaceTimeController, PHAudioCallControlsViewController = audioControlsCtrl);
        }
        Class audioControlsView = NSClassFromString(@"PHAudioCallControlsView");
        if (audioControlsView) {
            %init(AxsDialMateRecordFaceTimeView, PHAudioCallControlsView = audioControlsView);
        }
        Class audioControlsBtn = NSClassFromString(@"PHAudioControlsButton");
        if (audioControlsBtn) {
            %init(AxsDialMateRecordFaceTimeButton, PHAudioControlsButton = audioControlsBtn);
        }
        Class singleLabelView = NSClassFromString(@"PHSingleCallParticipantLabelView");
        if (singleLabelView) {
            %init(AxsDialMateBannerRecordButton, PHSingleCallParticipantLabelView = singleLabelView);
            if (class_getInstanceMethod(singleLabelView, @selector(updateParticipantMarqueeLabelHorizontalConstraint))) {
                %init(AxsDialMateBannerRecordConstraint, PHSingleCallParticipantLabelView = singleLabelView);
            }
        }
    }
}
