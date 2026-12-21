#import "AxsDialMateCallLocation.h"
#import "AxsDialMateLocationLookup.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecordStore.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

static char axs_dialmate_callLocationObserverKey;
// Verified from iOS 16 InCallService titleForControlType: switch table:
// 0=MUTE, 1=KEYPAD, 2=SPEAKER, 3=ROUTE, 4=ADD_CALL, 5=FACETIME, 6=CONTACTS, 8=HOLD, 9=SWAP, 10=MERGE
static const NSUInteger kAxsDialMateFaceTimeControlType = 5;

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
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_registerController:(PHAudioCallControlsViewController *)vc;
- (void)axs_dialmate_registerControlsView:(PHAudioCallControlsView *)view;
- (void)axs_dialmate_refreshAll;
@end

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

- (void)axs_dialmate_refreshAll {
    for (PHAudioCallControlsViewController *vc in self.controllers.allObjects) {
        axs_dialmate_reloadAudioControlsUI(vc);
    }
    for (PHAudioCallControlsView *v in self.views.allObjects) {
        axs_dialmate_patchControlsView(v);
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

- (void)dealloc {
    id observer = objc_getAssociatedObject(self, &axs_dialmate_callLocationObserverKey);
    if (observer) [NSNotificationCenter.defaultCenter removeObserver:observer];
    %orig;
}

- (CNKCallParticipantLabelDescriptor *)labelForParticipantAtIndex:(NSUInteger)index
    inParticipantsView:(UIView *)view allowsDuration:(BOOL)allowsDuration {
    CNKCallParticipantLabelDescriptor *descriptor = %orig;
    TUCall *call = [self callForParticipantAtIndex:index inParticipantsView:view];
    return axs_dialmate_locationDescriptor(descriptor, call);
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
    }
}
