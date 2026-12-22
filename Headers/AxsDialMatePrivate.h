#pragma once

#import <UIKit/UIKit.h>
#import <Contacts/Contacts.h>

@interface PHHandsetDialerLCDView : UIView
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) UITextField *numberTextField;
@property (nonatomic, readonly) UILabel *contactLabel;
- (void)setText:(NSString *)text needsFormat:(BOOL)needsFormat;
- (void)setText:(NSString *)text needsFormat:(BOOL)needsFormat name:(NSString *)name label:(NSString *)label;
- (void)setName:(NSString *)name numberLabel:(NSString *)label suggestion:(BOOL)suggestion;
@end

@interface TUHandle : NSObject
@property (nonatomic, copy, readonly) NSString *value;
@end

@interface TUCallDisplayContext : NSObject
@property (nonatomic, copy, readonly) NSString *callDirectoryLabel;
@property (nonatomic, copy, readonly) NSString *name;
@end

@interface TUCallProvider : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *localizedName;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@end

@interface TUCall : NSObject
@property (nonatomic, readonly) TUHandle *handle;
@property (nonatomic, readonly) int status;
@property (nonatomic, readonly, getter=isIncoming) BOOL incoming;
@property (nonatomic, readonly, getter=isOutgoing) BOOL outgoing;
@property (nonatomic, readonly, getter=isEmergency) BOOL emergency;
@property (nonatomic, readonly, getter=isEmergencyCall) BOOL emergencyCall;
@property (nonatomic, copy, readonly) NSString *callUUID;
@property (nonatomic, copy, readonly) NSString *contactIdentifier;
@property (nonatomic, copy, readonly) NSArray<NSString *> *contactIdentifiers;
@property (nonatomic, copy, readonly) NSString *callerNameFromNetwork;
@property (nonatomic, copy, readonly) NSString *localizedLabel;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, readonly) TUCallDisplayContext *displayContext;
@property (nonatomic, readonly) TUCallProvider *provider;
@end

@interface TUCallCenter : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, readonly) dispatch_queue_t queue;
@property (nonatomic, copy, readonly) NSArray<TUCall *> *currentCalls;
@property (nonatomic, copy, readonly) NSArray<TUCall *> *currentAudioAndVideoCalls;
- (void)disconnectCall:(TUCall *)call;
- (void)disconnectCall:(TUCall *)call withReason:(int)reason;
@end

@interface PHAudioControlsButton : UIButton
@property (nonatomic) NSUInteger controlType;
@property (nonatomic, strong) UIImage *controlImage;
- (void)updateViews;
- (void)updateRoundViewColor;
- (void)updateImageColor;
@end

@interface PHAudioCallControlsView : UIView
@property (nonatomic, copy) NSArray<PHAudioControlsButton *> *buttonsArray;
- (void)reloadButtonViews;
- (void)reloadButtonViewStates;
- (void)assignControlType:(NSUInteger)controlType toButton:(PHAudioControlsButton *)button;
- (void)setSelectedState:(BOOL)selected forControlType:(NSUInteger)controlType;
- (void)buttonTapped:(PHAudioControlsButton *)button;
- (PHAudioControlsButton *)buttonForControlType:(NSUInteger)controlType;
@end

@interface PHAudioCallControlsViewController : UIViewController
@property (nonatomic, strong) PHAudioCallControlsView *controlsView;
- (BOOL)controlTypeIsEnabled:(NSUInteger)controlType;
- (BOOL)controlTypeIsSelected:(NSUInteger)controlType;
- (NSString *)titleForControlType:(NSUInteger)controlType;
- (UIImage *)imageForControlType:(NSUInteger)controlType;
- (void)controlTypeTapped:(NSUInteger)controlType forView:(UIView *)view;
- (void)reloadButtonViews;
@end

@interface PhoneNavigationController : UINavigationController
@property (nonatomic, readonly) UIViewController *rootViewController;
@end

@interface PHVoicemailNavigationController : PhoneNavigationController
- (void)_updateUIState;
- (void)_updateUIStateForce:(BOOL)force;
@end

@interface PhoneTabBarController : UITabBarController
@property (nonatomic, strong) UINavigationController *favoritesNavigationController;
@property (nonatomic, strong) UIViewController *voicemailViewController;
- (void)showFavoritesTab:(BOOL)fav recentsTab:(BOOL)rec contactsTab:(BOOL)con keypadTab:(BOOL)key voicemailTab:(BOOL)vm;
@end

@interface CNKCallParticipantLabelDescriptor : NSObject
@property (nonatomic, copy) NSArray<NSString *> *strings;
@property (nonatomic, copy) NSString *secondaryString;
@property (nonatomic) NSInteger layoutState;
@property (nonatomic) BOOL isDynamic;
@property (nonatomic, copy) NSString *localizedSenderIdentity;
- (instancetype)initWithString:(NSString *)string;
@end

@interface ICSCallDisplayStyleManager : NSObject
@property (nonatomic, readonly) NSInteger callDisplayStyle;
@end

@interface PHSingleCallParticipantLabelView : UIView
@property (nonatomic, readonly) UILabel *participantMarqueeLabel;
@property (nonatomic, readonly) UILabel *statusLabel;
@property (nonatomic, readonly) UILabel *secondaryInfoLabel;
@property (nonatomic, readonly) UIStackView *stackView;
- (BOOL)isDisplayStyleBanner;
- (void)updateParticipantMarqueeLabelHorizontalConstraint;
@end

@interface PHCallParticipantsView : UIView
@property (nonatomic, readonly) PHSingleCallParticipantLabelView *singleCallLabelView;
@end

@interface PHCallParticipantsViewController : UIViewController
@property (nonatomic, readonly) PHCallParticipantsView *participantsView;
@property (nonatomic, readonly) ICSCallDisplayStyleManager *callDisplayStyleManager;
- (TUCall *)callForParticipantAtIndex:(NSUInteger)index inParticipantsView:(UIView *)view;
- (void)updateCallGroups;
@end

@interface PHBottomBar : UIView
- (void)setCurrentState:(NSInteger)state;
- (void)setCurrentState:(NSInteger)state animated:(BOOL)animated animationCompletionBlock:(id)block;
@end

@interface PHAbstractDialerView : UIView
@property (nonatomic, readonly) PHHandsetDialerLCDView *lcdView;
@property (nonatomic, readonly) UIView *phonePadView;
@end

@interface _UIStatusBarStyleAttributes : NSObject
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIFont *emphasizedFont;
@property (nonatomic, strong) UIFont *smallFont;
@property (nonatomic, strong) UIColor *textColor;
@end

@interface _UIStatusBar : UIView
@property (nonatomic, strong, readonly) UIView *foregroundView;
@property (nonatomic) NSInteger style;
@property (nonatomic, strong) UIColor *foregroundColor;
@property (nonatomic, strong, readonly) _UIStatusBarStyleAttributes *styleAttributes;
@property (nonatomic, readonly) NSDictionary *items;
- (instancetype)initWithStyle:(NSInteger)style;
- (void)setStyle:(NSInteger)style forPartWithIdentifier:(NSString *)partIdentifier;
- (void)_updateStyleAttributes;
- (void)updateWithData:(id)data;
- (void)_updateWithAggregatedData:(id)data;
@end

@interface _UIStatusBarStringView : UILabel
@property (nonatomic, copy) NSString *originalText;
- (void)applyStyleAttributes:(_UIStatusBarStyleAttributes *)styleAttributes;
@end

@interface _UIStatusBarTimeItem : NSObject
@property (nonatomic, weak, readonly) _UIStatusBar *statusBar;
@property (nonatomic, strong) _UIStatusBarStringView *timeView;
@property (nonatomic, strong) _UIStatusBarStringView *shortTimeView;
@property (nonatomic, strong) _UIStatusBarStringView *pillTimeView;
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem;
@end

@interface _UIBatteryView : UIView
@property (nonatomic) NSInteger chargingState;
@property (nonatomic) double chargePercent;
@property (nonatomic, readonly) CALayer *fillLayer;
@property (nonatomic, readonly) CALayer *bodyLayer;
- (UIColor *)_batteryFillColor;
- (void)_updateFillColor;
- (void)_updateBatteryFillColor;
@end

@interface _UIStatusBarBatteryItem : NSObject
@property (nonatomic, strong) _UIBatteryView *batteryView;
@property (nonatomic, strong) _UIBatteryView *staticBatteryView;
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem;
@end

@interface _PMLowPowerMode : NSObject
+ (instancetype)sharedInstance;
- (NSInteger)getPowerMode;
- (BOOL)setPowerMode:(NSInteger)mode fromSource:(NSString *)source;
@end

@interface TUDTMFSoundPlayer : NSObject
- (void)attemptToPlayKey:(unsigned char)key;
- (void)attemptToPlaySoundType:(NSInteger)soundType;
@end

@interface CHHandle : NSObject
@property (nonatomic, copy, readonly) NSString *value;
@end

@interface CHRecentCall : NSObject
@property (nonatomic, copy, readonly) NSString *uniqueId;
@property (nonatomic, copy, readonly) NSString *callerId;
@property (nonatomic, copy, readonly) NSString *callerIdForDisplay;
@property (nonatomic, strong, readonly) NSDate *date;
@property (nonatomic, readonly) unsigned int callStatus;
@property (nonatomic, readonly) BOOL mobileOriginated;
@property (nonatomic, readonly) NSInteger mediaType;
@property (nonatomic, readonly) NSInteger ttyType;
@property (nonatomic, copy, readonly) NSSet<CHHandle *> *validRemoteParticipantHandles;
@property (nonatomic, copy, readonly) NSSet<CHHandle *> *remoteParticipantHandles;
@end

@interface PHRecentsController : NSObject
- (UIImage *)fetchImageForRecentCall:(CHRecentCall *)recentCall;
@end

@interface MPRecentsTableViewCell : UITableViewCell
@property (nonatomic, strong) id item;
@property (nonatomic, readonly) UILabel *titleLabel;
@property (nonatomic, readonly) UILabel *subtitleLabel;
@property (nonatomic, readonly) UILabel *callerCountLabel;
@property (nonatomic, readonly) UIImageView *callTypeIconView;
@property (nonatomic) BOOL hasCallTypeIcon;
@end

@interface MPRecentsTableViewController : UITableViewController
@property (nonatomic, strong) UISegmentedControl *tableViewDisplayModeSegmentedControl;
@property (nonatomic) NSInteger tableViewDisplayMode;
- (CHRecentCall *)recentCallAtTableViewIndex:(NSInteger)index;
- (void)selectedSegmentDidChangeForSender:(id)sender;
@end

@interface UIApplication (AxsDialMateSpringBoard)
- (void)_simulateHomeButtonPress;
- (void)_simulateLockButtonPress;
- (id)_accessibilityFrontMostApplication;
@end

@interface SBDockView : UIView
@property (nonatomic, strong) UIView *backgroundView;
- (void)setBackgroundAlpha:(CGFloat)alpha;
@end

@interface SBIconListPageControl : UIPageControl
@end

@interface SBRootFolderView : UIView
- (void)setSearchHidden:(BOOL)hidden;
@end

@interface _UIStatusBarDisplayItem : NSObject
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end

@interface _UIStatusBarIndicatorLocationItem : NSObject
@property (nonatomic, strong) UIView *prominentImageView;
@property (nonatomic, strong) UIView *imageView;
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem;
- (BOOL)canEnableDisplayItem:(id)displayItem fromData:(id)data;
- (BOOL)shouldUpdateIndicatorForIdentifier:(id)identifier;
@end

@interface _UIStatusBarSensorActivityItem : NSObject
@property (nonatomic, strong) UIView *sensorActivityIndicator;
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem;
- (BOOL)canEnableDisplayItem:(id)displayItem fromData:(id)data;
- (BOOL)shouldUpdateIndicatorForIdentifier:(id)identifier;
@end

@interface SBFloatyFolderView : UIView
- (void)setBackgroundAlpha:(CGFloat)alpha;
@end

@interface SBFolderBackgroundView : UIView
@end

@interface SBIconView : UIView
@property (nonatomic, readonly) NSInteger currentLabelAccessoryType;
@property (nonatomic, readonly) UIView *labelAccessoryView;
- (void)setLabelAccessoryHidden:(BOOL)hidden;
- (void)setLabelAccessoryHidden:(BOOL)hidden animated:(BOOL)animated;
- (void)_updateLabelAccessoryView;
- (void)updateLabelAccessoryView;
@end

@interface SBIcon : NSObject
- (NSInteger)labelAccessoryType;
@end

@interface SBWiFiManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isPowered;
- (BOOL)wiFiEnabled;
- (void)setPowered:(BOOL)powered;
- (void)setWiFiEnabled:(BOOL)enabled;
@end

@interface WFClient : NSObject
+ (instancetype)sharedInstance;
- (BOOL)powered;
- (BOOL)userAutoJoinState;
- (void)setPowered:(BOOL)powered;
@end

@interface WFWiFiStateMonitor : NSObject
@property (nonatomic, strong) WFClient *client;
@property (nonatomic) NSInteger state;
@end

@interface WFControlCenterStateMonitor : WFWiFiStateMonitor
- (void)performAction;
- (void)performAction:(void (^)(void))completion;
- (void)_performAction:(NSInteger)action;
@end

@interface CCUIConnectivityWifiViewController : UIViewController
- (NSInteger)_currentState;
- (BOOL)_enabledForState:(NSInteger)state;
- (void)_toggleState;
- (void)_updateState;
@end

@interface CCUIConnectivityBluetoothViewController : UIViewController
- (int)_currentState;
- (BOOL)_enabledForState:(int)state;
- (void)_toggleState;
- (void)_updateState;
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)powered;
- (BOOL)enabled;
- (BOOL)setPowered:(BOOL)powered;
- (BOOL)setEnabled:(BOOL)enabled;
- (void)bluetoothStateAction;
- (void)bluetoothStateActionWithCompletion:(void (^)(void))completion;
@end

@interface SBAppLayout : NSObject
@property (nonatomic, readonly) NSInteger type;
@end

@interface SBFluidSwitcherItemContainer : UIView
@property (nonatomic, weak) id delegate;
- (CGPoint)_contentOffsetAtRest;
- (double)killingProgress;
@end

@interface SBFluidSwitcherViewController : UIViewController
@property (nonatomic, readonly) NSArray<SBAppLayout *> *appLayouts;
@property (nonatomic, weak) id delegate;
@property (nonatomic, weak) id dataSource;
- (SBFluidSwitcherItemContainer *)_itemContainerForAppLayoutIfExists:(SBAppLayout *)layout;
- (void)killContainer:(SBFluidSwitcherItemContainer *)container forReason:(NSInteger)reason;
@end

@interface SBMainSwitcherControllerCoordinator : NSObject
+ (instancetype)sharedInstanceIfExists;
- (void)_removeAppLayout:(SBAppLayout *)layout forReason:(NSInteger)reason;
- (BOOL)isAnySwitcherVisible;
@end

@interface SBGrabberTongue : NSObject
@property (nonatomic, weak, readonly) id delegate;
@property (nonatomic, readonly) UIPanGestureRecognizer *edgePullGestureRecognizer;
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer;
@end

@interface SBFluidSwitcherGestureManager : NSObject
@property (nonatomic, readonly) SBGrabberTongue *deckGrabberTongue;
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer;
@end

@interface CSTeachableMomentsContainerView : UIView
@property (nonatomic, strong) UIView *controlCenterGrabberView;
@property (nonatomic, strong) UIView *controlCenterGrabberContainerView;
@property (nonatomic, strong) UIView *controlCenterGrabberEffectContainerView;
@property (nonatomic, strong) UIView *controlCenterTutorsContainerView;
- (void)_layoutControlCenterGrabberAndGlyph;
@end

@interface CSTeachableMomentsContainerViewController : UIViewController
- (BOOL)_shouldTeachAboutControlCenter;
@end

@interface CSQuickActionsView : UIView
@property (nonatomic, strong) UIControl *flashlightButton;
@property (nonatomic, strong) UIControl *cameraButton;
- (void)_layoutQuickActionButtons;
- (void)refreshSupportedButtons;
@end

@interface CSQuickActionsViewController : UIViewController
- (CSQuickActionsView *)quickActionsView;
- (CSQuickActionsView *)quickActionsViewIfLoaded;
- (void)fireActionForButton:(UIControl *)button;
@end

@interface NSObject (AxsDialMatePrivateRuntime)
- (NSString *)requesterIdentifier;
- (NSString *)requestIdentifier;
- (NSArray<SBAppLayout *> *)appLayoutsForSwitcherContentController:(id)controller;
- (void)_removeAppLayout:(SBAppLayout *)layout forReason:(NSInteger)reason;
- (NSString *)bundleIdentifier;
- (NSURL *)URL;
- (NSURL *)bundleURL;
- (id)iTunesMetadata;
- (uint64_t)genreIdentifier;
- (NSNumber *)genreID;
- (NSString *)genre;
- (BOOL)isGameCenterEnabled;
+ (id)applicationProxyForIdentifier:(NSString *)identifier;
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier allowPlaceholder:(BOOL)allowPlaceholder error:(NSError **)error;
- (id)scenes;
- (id)settings;
- (id)clientSettings;
- (id)clientHandle;
- (BOOL)isForeground;
- (BOOL)statusBarHidden;
- (NSInteger)statusBarModernStyle;
- (NSInteger)statusBarStyle;
- (UIUserInterfaceStyle)userInterfaceStyle;
- (id)applicationWithBundleIdentifier:(NSString *)bundleIdentifier;
- (id)badgeValue;
- (void)setBadgeValue:(id)value;
- (id)notificationDispatcher;
- (id)dispatcher;
- (void)postNotificationWithRequest:(id)request;
- (void)withdrawNotificationWithRequest:(id)request;
+ (id)notificationRequestWithSectionId:(NSString *)sectionId
                        notificationId:(NSString *)notificationId
                              threadId:(NSString *)threadId
                                 title:(NSString *)title
                               message:(NSString *)message
                             timestamp:(NSDate *)timestamp
                          destinations:(NSSet *)destinations;
@end

@interface _UIStatusBarCellularItem : NSObject
@property (nonatomic, strong) _UIStatusBarStringView *serviceNameView;
@property (nonatomic, strong) _UIStatusBarStringView *networkTypeView;
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem;
- (NSString *)_stringForCellularType:(NSInteger)type;
@end

@interface DialerController : UIViewController
@property (nonatomic, readonly) PHAbstractDialerView *dialerView;
@property (nonatomic, readonly) CNContactStore *contactStore;
- (void)dialerViewTextDidChange:(PHAbstractDialerView *)dialerView;
- (void)_clearDisplayIfNecessary;
@end
