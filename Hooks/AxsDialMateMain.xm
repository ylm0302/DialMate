#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import "AxsDialMateBlockedCallsViewController.h"
#import "AxsDialMateBlockedStore.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMateGuardDatabase.h"
#import "AxsDialMateInlineMatch.h"
#import "AxsDialMateCallMonitor.h"
#import "AxsDialMateCallBlocker.h"
#import "AxsDialMateLocationLookup.h"
#import "AxsDialMateNumberSearch.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMateRecentsStyle.h"

static char axs_dialmate_matchKey;
static char axs_dialmate_lcdMatchKey;
static char axs_dialmate_recentsObserverKey;

static BOOL axs_dialmate_isLCDEmpty(PHHandsetDialerLCDView *lcd) {
    if (!lcd) return YES;
    UITextField *field = [lcd respondsToSelector:@selector(numberTextField)] ? lcd.numberTextField : nil;
    NSString *fieldText = field.text;
    NSString *lcdText = [lcd respondsToSelector:@selector(text)] ? lcd.text : nil;
    return fieldText.length == 0 && lcdText.length == 0;
}

static void axs_dialmate_clearLCDContactLabel(PHHandsetDialerLCDView *lcd) {
    if (!lcd) return;
    if ([lcd respondsToSelector:@selector(setName:numberLabel:suggestion:)]) {
        [lcd setName:nil numberLabel:nil suggestion:NO];
    }
    if ([lcd respondsToSelector:@selector(contactLabel)]) {
        lcd.contactLabel.text = nil;
        lcd.contactLabel.attributedText = nil;
    }
}

static AxsDialMateInlineMatch *axs_dialmate_state(DialerController *dialer, BOOL create) {
    AxsDialMateInlineMatch *state = objc_getAssociatedObject(dialer, &axs_dialmate_matchKey);
    if (state || !create) return state;

    Class handset = NSClassFromString(@"PHHandsetDialerView");
    if (handset && object_getClass(dialer.dialerView) == handset) {
        state = [[AxsDialMateInlineMatch alloc] initWithDialer:dialer];
        objc_setAssociatedObject(dialer, &axs_dialmate_matchKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PHHandsetDialerLCDView *lcd = dialer.dialerView.lcdView;
        if (lcd) objc_setAssociatedObject(lcd, &axs_dialmate_lcdMatchKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

%group AxsDialMatePhone

%hook DialerController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [axs_dialmate_state(self, YES) axs_dialmate_show];
}

- (void)viewWillDisappear:(BOOL)animated {
    [axs_dialmate_state(self, NO) axs_dialmate_hide];
    %orig;
}

- (void)viewDidLayoutSubviews {
    %orig;
    [axs_dialmate_state(self, NO) axs_dialmate_layout];
}

- (void)dialerViewTextDidChange:(PHAbstractDialerView *)dialerView {
    %orig;
    DialerController *dialer = (DialerController *)self;
    if (dialerView != dialer.dialerView || !dialerView.window) return;
    AxsDialMateInlineMatch *state = axs_dialmate_state(self, NO);
    if (state) {
        [state axs_dialmate_inputChanged];
    } else {
        [axs_dialmate_state(self, YES) axs_dialmate_show];
    }
}

- (void)_callButtonPressed:(id)sender {
    AxsDialMateInlineMatch *state = axs_dialmate_state(self, NO);
    [state axs_dialmate_prepareCall];
    %orig;
    [state axs_dialmate_didCall];
}

- (void)_callButtonPressedActionWithCallProvider:(id)provider {
    AxsDialMateInlineMatch *state = axs_dialmate_state(self, NO);
    [state axs_dialmate_prepareCall];
    %orig;
    [state axs_dialmate_didCall];
}

- (void)_clearDisplayIfNecessary {
    %orig;
    DialerController *dialer = (DialerController *)self;
    PHHandsetDialerLCDView *lcd = dialer.dialerView.lcdView;
    if (axs_dialmate_isLCDEmpty(lcd)) {
        axs_dialmate_clearLCDContactLabel(lcd);
        [axs_dialmate_state(dialer, NO) axs_dialmate_didCall];
    }
}

%end

%hook PHHandsetDialerLCDView

- (void)setText:(NSString *)text needsFormat:(BOOL)needsFormat {
    %orig;
    if (!text.length) axs_dialmate_clearLCDContactLabel((PHHandsetDialerLCDView *)self);
    [objc_getAssociatedObject(self, &axs_dialmate_lcdMatchKey) axs_dialmate_inputChanged];
}

- (void)setText:(NSString *)text needsFormat:(BOOL)needsFormat name:(NSString *)name label:(NSString *)label {
    if (!text.length && (name.length || label.length)) {
        %orig(text, needsFormat, nil, nil);
        axs_dialmate_clearLCDContactLabel((PHHandsetDialerLCDView *)self);
    } else {
        %orig;
        if (!text.length) axs_dialmate_clearLCDContactLabel((PHHandsetDialerLCDView *)self);
    }
    [objc_getAssociatedObject(self, &axs_dialmate_lcdMatchKey) axs_dialmate_inputChanged];
}

- (void)setName:(NSString *)name numberLabel:(NSString *)label suggestion:(BOOL)suggestion {
    PHHandsetDialerLCDView *lcd = (PHHandsetDialerLCDView *)self;
    if (axs_dialmate_isLCDEmpty(lcd) && (name.length || label.length)) {
        %orig(nil, nil, NO);
        if ([lcd respondsToSelector:@selector(contactLabel)]) {
            lcd.contactLabel.text = nil;
            lcd.contactLabel.attributedText = nil;
        }
        return;
    }
    %orig;
}

- (void)insertStringAtCurrentPosition:(NSString *)text deletingPreviousCharacter:(BOOL)deletingPreviousCharacter {
    %orig;
    [objc_getAssociatedObject(self, &axs_dialmate_lcdMatchKey) axs_dialmate_inputChanged];
}

- (void)deleteCharacter {
    %orig;
    PHHandsetDialerLCDView *lcd = (PHHandsetDialerLCDView *)self;
    if (axs_dialmate_isLCDEmpty(lcd)) axs_dialmate_clearLCDContactLabel(lcd);
    [objc_getAssociatedObject(self, &axs_dialmate_lcdMatchKey) axs_dialmate_inputChanged];
}

- (void)textField:(UITextField *)field didUpdateString:(NSString *)text {
    %orig;
    [objc_getAssociatedObject(self, &axs_dialmate_lcdMatchKey) axs_dialmate_inputChanged];
}

%end
%end

%group AxsDialMateDTMFMute

%hook TUDTMFSoundPlayer

- (void)attemptToPlayKey:(unsigned char)key {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if ([config axs_dialmate_isEnabled] &&
        [config axs_dialmate_flagForKey:@"isDialerMute" defaultValue:NO]) return;
    %orig;
}

- (void)attemptToPlaySoundType:(NSInteger)soundType {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if ([config axs_dialmate_isEnabled] &&
        [config axs_dialmate_flagForKey:@"isDialerMute" defaultValue:NO]) return;
    %orig;
}

%end
%end

static char axs_dialmate_recentsColoredKey;
static char axs_dialmate_recentsCallKey;
static char axs_dialmate_recentsNumberKey;
static char axs_dialmate_recentsLastDecoratedKey;
static char axs_dialmate_recentsOwnerBoxKey;
static char axs_dialmate_recentsBlockedVCKey;
static char axs_dialmate_recentsBlockedVisibleKey;
static char axs_dialmate_recentsHasBlockedSegKey;
static NSUInteger axs_dialmate_blockedListRevision = 0;

@interface AxsDialMateWeakRecentsCellBox : NSObject
@property (nonatomic, weak) MPRecentsTableViewCell *cell;
@end

@implementation AxsDialMateWeakRecentsCellBox
@end

static void axs_dialmate_bindRecentsIconContainer(MPRecentsTableViewCell *cell) {
    if (!cell || ![cell respondsToSelector:@selector(callTypeIconView)]) return;
    UIView *container = cell.callTypeIconView.superview;
    if (!container || container == cell.contentView) return;
    AxsDialMateWeakRecentsCellBox *box = objc_getAssociatedObject(container, &axs_dialmate_recentsOwnerBoxKey);
    if (!box) {
        box = [[AxsDialMateWeakRecentsCellBox alloc] init];
        objc_setAssociatedObject(container, &axs_dialmate_recentsOwnerBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.cell = cell;
}

static void axs_dialmate_centerRecentsCallTypeIcon(MPRecentsTableViewCell *cell) {
    if (!cell || ![cell respondsToSelector:@selector(callTypeIconView)]) return;
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isRecentsCallIcon" defaultValue:YES]) {
        return;
    }
    UIImageView *iconView = cell.callTypeIconView;
    if (!iconView || iconView.hidden || !iconView.image || !iconView.superview) return;
    axs_dialmate_bindRecentsIconContainer(cell);

    CGRect contentBounds = cell.contentView.bounds;
    CGRect f = iconView.frame;
    if (CGRectGetHeight(contentBounds) < 1.0 || CGRectGetHeight(f) < 0.5) return;

    CGPoint midInSuper = [cell.contentView convertPoint:CGPointMake(0.0, CGRectGetMidY(contentBounds))
                                                 toView:iconView.superview];
    CGFloat scale = cell.window.screen.scale;
    if (scale < 1.0) scale = UIScreen.mainScreen.scale;
    CGFloat targetY = round((midInSuper.y - f.size.height * 0.5) * scale) / scale;
    if (fabs(f.origin.y - targetY) > 0.25) {
        f.origin.y = targetY;
        iconView.frame = f;
    }
}

@interface AxsDialMateRecentsDecorState : NSObject
@property (nonatomic) const void *settingsPtr;
@property (nonatomic) BOOL enabled;
@property (nonatomic) NSUInteger blockedRevision;
@property (nonatomic, copy) NSString *callUUID;
@property (nonatomic, copy) NSString *number;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic) BOOL iconHidden;
@end

@implementation AxsDialMateRecentsDecorState
@end

static inline BOOL axs_dialmate_optStrEqual(NSString *a, NSString *b) {
    if (a == b) return YES;
    if (!a.length && !b.length) return YES;
    return a && b && [a isEqualToString:b];
}

static NSHashTable<MPRecentsTableViewController *> *axs_dialmate_recentsControllers(void) {
    static NSHashTable<MPRecentsTableViewController *> *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

static NSString *axs_dialmate_recentCallNumber(CHRecentCall *recent, UITableViewCell *cell) {
    if (recent) {
        if ([recent respondsToSelector:@selector(callerId)] && recent.callerId.length) {
            return recent.callerId;
        }
        if ([recent respondsToSelector:@selector(validRemoteParticipantHandles)]) {
            for (CHHandle *handle in recent.validRemoteParticipantHandles) {
                if ([handle respondsToSelector:@selector(value)] && handle.value.length) {
                    return handle.value;
                }
            }
        }
        if ([recent respondsToSelector:@selector(remoteParticipantHandles)]) {
            for (CHHandle *handle in recent.remoteParticipantHandles) {
                if ([handle respondsToSelector:@selector(value)] && handle.value.length) {
                    return handle.value;
                }
            }
        }
        if ([recent respondsToSelector:@selector(callerIdForDisplay)] && recent.callerIdForDisplay.length) {
            return recent.callerIdForDisplay;
        }
    }
    if ([cell respondsToSelector:@selector(titleLabel)]) {
        NSString *title = ((MPRecentsTableViewCell *)cell).titleLabel.text;
        if (title.length && axs_dialmate_normalizedNumber(title).length >= 3) {
            return title;
        }
    }
    return nil;
}

static void axs_dialmate_decorateRecentsCell(UITableViewCell *cell, CHRecentCall *recent) {
    if (!cell) return;
    if (recent) {
        objc_setAssociatedObject(cell, &axs_dialmate_recentsCallKey, recent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        recent = objc_getAssociatedObject(cell, &axs_dialmate_recentsCallKey);
    }

    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    BOOL enabled = [config axs_dialmate_isEnabled];
    NSDictionary *settings = [config axs_dialmate_snapshot];
    MPRecentsTableViewCell *recentsCell = (MPRecentsTableViewCell *)cell;

    NSString *number = axs_dialmate_recentCallNumber(recent, cell);
    objc_setAssociatedObject(cell, &axs_dialmate_recentsNumberKey, number, OBJC_ASSOCIATION_COPY_NONATOMIC);

    // 同一 cell 在 cellForRowAtIndexPath / setItem: / willDisplayCell: 会连续触发 3 次，字段未变直接跳过（零字符串拼接）。
    NSString *curSub = ([recentsCell respondsToSelector:@selector(subtitleLabel)] && recentsCell.subtitleLabel)
        ? (recentsCell.subtitleLabel.text ?: @"") : @"";
    BOOL iconHiddenNow = ([recentsCell respondsToSelector:@selector(callTypeIconView)] && recentsCell.callTypeIconView)
        ? (recentsCell.callTypeIconView.hidden || recentsCell.callTypeIconView.image == nil) : YES;
    NSString *callUUID = (recent && [recent respondsToSelector:@selector(uniqueId)]) ? recent.uniqueId : nil;
    const void *settingsPtr = (__bridge const void *)settings;
    AxsDialMateRecentsDecorState *decorState = objc_getAssociatedObject(cell, &axs_dialmate_recentsLastDecoratedKey);
    if (decorState &&
        decorState.settingsPtr == settingsPtr &&
        decorState.enabled == enabled &&
        decorState.blockedRevision == axs_dialmate_blockedListRevision &&
        decorState.iconHidden == iconHiddenNow &&
        axs_dialmate_optStrEqual(decorState.callUUID, callUUID) &&
        axs_dialmate_optStrEqual(decorState.number, number) &&
        axs_dialmate_optStrEqual(decorState.subtitle, curSub)) {
        return;
    }

    NSDate *callDate = (recent && [recent respondsToSelector:@selector(date)]) ? recent.date : nil;
    AxsDialMateBlockedCallRecord *blockedRec = enabled
        ? axs_dialmate_findBlockedCallRecord(callUUID, number, callDate) : nil;

    // 1. 通话记录归属地 + 运营商类型 + 管家号码标记 + 已拦截标记
    if (enabled && [recentsCell respondsToSelector:@selector(subtitleLabel)] && recentsCell.subtitleLabel) {
        UILabel *subtitle = recentsCell.subtitleLabel;
        NSString *updated = subtitle.text ?: @"";

        if ([config axs_dialmate_flagForKey:@"isRecents" defaultValue:YES] && number.length) {
            NSString *location = axs_dialmate_locationForNumber(number);
            if (location.length) {
                BOOL showCarrier = [config axs_dialmate_flagForKey:@"isRecentsCarrier" defaultValue:YES];
                updated = axs_dialmate_formatRecentsSubtitle(updated, location, showCarrier);
            }

            // 异步+缓存查询管家号码标记（参考电话助手 numberMarkCache），不阻塞列表滚动。
            BOOL guardHit = NO;
            AxsDialMateGuardMatch *guardMatch = axs_dialmate_cachedGuardLookup(number, &guardHit);
            if (guardHit) {
                if (guardMatch.label.length && ![updated containsString:guardMatch.label]) {
                    updated = updated.length
                        ? [NSString stringWithFormat:@"%@ · %@", updated, guardMatch.label]
                        : guardMatch.label;
                }
            } else {
                __weak UITableViewCell *weakCell = cell;
                NSString *expectedNum = [number copy];
                axs_dialmate_lookupGuardNumberAsync(number, ^(AxsDialMateGuardMatch *match) {
                    if (!match.label.length) return;
                    UITableViewCell *strongCell = weakCell;
                    if (!strongCell) return;
                    NSString *curNum = objc_getAssociatedObject(strongCell, &axs_dialmate_recentsNumberKey);
                    if (curNum && [curNum isEqualToString:expectedNum]) {
                        objc_setAssociatedObject(strongCell, &axs_dialmate_recentsLastDecoratedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        CHRecentCall *boundCall = objc_getAssociatedObject(strongCell, &axs_dialmate_recentsCallKey);
                        axs_dialmate_decorateRecentsCell(strongCell, boundCall);
                    }
                });
            }
        }

        if (blockedRec) {
            NSString *badge = [NSString stringWithFormat:@"[%@]", [blockedRec axs_dialmate_badgeSummary]];
            if (![updated containsString:badge]) {
                updated = updated.length
                    ? [NSString stringWithFormat:@"%@ %@", badge, updated]
                    : badge;
            }
        }

        if (updated.length && ![subtitle.text isEqualToString:updated]) {
            subtitle.text = updated;
        }
    }

    // 2. 来去电/未接图标补全 + 彩色区分（支持自定义颜色值）
    if (recent) {
        BOOL showIcons = enabled && [config axs_dialmate_flagForKey:@"isRecentsCallIcon" defaultValue:YES];
        BOOL colorize = enabled && [config axs_dialmate_flagForKey:@"isRecentsColor" defaultValue:NO];
        unsigned int status = [recent respondsToSelector:@selector(callStatus)] ? recent.callStatus : 0;
        BOOL originated = [recent respondsToSelector:@selector(mobileOriginated)] ? recent.mobileOriginated : NO;
        NSInteger mediaType = [recent respondsToSelector:@selector(mediaType)] ? recent.mediaType : 1;
        AxsDialMateRecentCallKind kind = axs_dialmate_recentCallKind(status, originated);

        UIImageView *iconView = [recentsCell respondsToSelector:@selector(callTypeIconView)]
            ? recentsCell.callTypeIconView : nil;
        if (iconView) {
            if (showIcons) {
                if (!iconView.image || iconView.hidden) {
                    UIImage *icon = axs_dialmate_iconForRecentCallKind(kind, mediaType);
                    if (icon) {
                        iconView.image = icon;
                        iconView.hidden = NO;
                    }
                }
            } else if (axs_dialmate_isCustomRecentCallIcon(iconView.image)) {
                iconView.image = nil;
                iconView.hidden = YES;
            }
        }

        if (colorize) {
            UIColor *color = axs_dialmate_colorForRecentCallKind(settings, kind);
            objc_setAssociatedObject(cell, &axs_dialmate_recentsColoredKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([recentsCell respondsToSelector:@selector(titleLabel)] && recentsCell.titleLabel) {
                recentsCell.titleLabel.textColor = color;
            }
            if ([recentsCell respondsToSelector:@selector(callerCountLabel)] && recentsCell.callerCountLabel) {
                recentsCell.callerCountLabel.textColor = color;
            }
            if (iconView) {
                iconView.tintColor = color;
            }
        } else if (blockedRec) {
            objc_setAssociatedObject(cell, &axs_dialmate_recentsColoredKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([recentsCell respondsToSelector:@selector(titleLabel)] && recentsCell.titleLabel) {
                recentsCell.titleLabel.textColor = UIColor.systemRedColor;
            }
            if ([recentsCell respondsToSelector:@selector(callerCountLabel)] && recentsCell.callerCountLabel) {
                recentsCell.callerCountLabel.textColor = UIColor.systemRedColor;
            }
            if (iconView) {
                iconView.tintColor = UIColor.systemRedColor;
            }
        } else {
            if (objc_getAssociatedObject(cell, &axs_dialmate_recentsColoredKey)) {
                objc_setAssociatedObject(cell, &axs_dialmate_recentsColoredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                UIColor *nativeTitle = (kind == AxsDialMateRecentCallKindMissed) ? UIColor.systemRedColor : UIColor.labelColor;
                if ([recentsCell respondsToSelector:@selector(titleLabel)] && recentsCell.titleLabel) {
                    recentsCell.titleLabel.textColor = nativeTitle;
                }
                if ([recentsCell respondsToSelector:@selector(callerCountLabel)] && recentsCell.callerCountLabel) {
                    recentsCell.callerCountLabel.textColor = nativeTitle;
                }
            }
            if (iconView) {
                iconView.tintColor = (kind == AxsDialMateRecentCallKindMissed)
                    ? UIColor.systemRedColor : UIColor.tertiaryLabelColor;
            }
        }
    }

    NSString *finalSub = ([recentsCell respondsToSelector:@selector(subtitleLabel)] && recentsCell.subtitleLabel)
        ? (recentsCell.subtitleLabel.text ?: @"") : @"";
    BOOL finalIconHidden = ([recentsCell respondsToSelector:@selector(callTypeIconView)] && recentsCell.callTypeIconView)
        ? (recentsCell.callTypeIconView.hidden || recentsCell.callTypeIconView.image == nil) : YES;
    if (!decorState) {
        decorState = [[AxsDialMateRecentsDecorState alloc] init];
        objc_setAssociatedObject(cell, &axs_dialmate_recentsLastDecoratedKey, decorState, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    decorState.settingsPtr = settingsPtr;
    decorState.enabled = enabled;
    decorState.blockedRevision = axs_dialmate_blockedListRevision;
    decorState.callUUID = callUUID;
    decorState.number = number;
    decorState.subtitle = finalSub;
    decorState.iconHidden = finalIconHidden;
    axs_dialmate_centerRecentsCallTypeIcon(recentsCell);
}

static BOOL axs_dialmate_shouldShowBlockedSegment(void) {
    AxsDialMateConfig *cfg = AxsDialMateConfig.axs_dialmate_shared;
    return [cfg axs_dialmate_isEnabled] &&
           [cfg axs_dialmate_flagForKey:@"isLanJieHook" defaultValue:NO] &&
           [cfg axs_dialmate_flagForKey:@"isSeparateBlockedHistory" defaultValue:YES];
}

static void axs_dialmate_setBlockedHistoryVisible(MPRecentsTableViewController *vc, BOOL visible) {
    if (!vc) return;
    objc_setAssociatedObject(vc, &axs_dialmate_recentsBlockedVisibleKey, @(visible), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    AxsDialMateBlockedCallsViewController *blockedVC = objc_getAssociatedObject(vc, &axs_dialmate_recentsBlockedVCKey);

    if (visible) {
        if (!blockedVC) {
            blockedVC = [[AxsDialMateBlockedCallsViewController alloc] initWithEmbeddedStyle:YES];
            objc_setAssociatedObject(vc, &axs_dialmate_recentsBlockedVCKey, blockedVC, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [vc addChildViewController:blockedVC];
            blockedVC.view.translatesAutoresizingMaskIntoConstraints = NO;
            [vc.view addSubview:blockedVC.view];
            UILayoutGuide *frameGuide = [vc.view isKindOfClass:[UIScrollView class]]
                ? ((UIScrollView *)vc.view).frameLayoutGuide : nil;
            if (frameGuide) {
                [NSLayoutConstraint activateConstraints:@[
                    [blockedVC.view.topAnchor constraintEqualToAnchor:frameGuide.topAnchor],
                    [blockedVC.view.leadingAnchor constraintEqualToAnchor:frameGuide.leadingAnchor],
                    [blockedVC.view.trailingAnchor constraintEqualToAnchor:frameGuide.trailingAnchor],
                    [blockedVC.view.bottomAnchor constraintEqualToAnchor:frameGuide.bottomAnchor],
                ]];
            } else {
                [NSLayoutConstraint activateConstraints:@[
                    [blockedVC.view.topAnchor constraintEqualToAnchor:vc.view.topAnchor],
                    [blockedVC.view.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
                    [blockedVC.view.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
                    [blockedVC.view.bottomAnchor constraintEqualToAnchor:vc.view.bottomAnchor],
                ]];
            }
            [blockedVC didMoveToParentViewController:vc];
        }
        if ([vc.view isKindOfClass:[UIScrollView class]]) {
            ((UIScrollView *)vc.view).scrollEnabled = NO;
        }
        blockedVC.view.hidden = NO;
        [vc.view bringSubviewToFront:blockedVC.view];
        [blockedVC axs_dialmate_reloadRecords];
    } else {
        if ([vc.view isKindOfClass:[UIScrollView class]]) {
            ((UIScrollView *)vc.view).scrollEnabled = YES;
        }
        if (blockedVC) {
            blockedVC.view.hidden = YES;
        }
    }
}

static void axs_dialmate_syncBlockedHistorySegment(MPRecentsTableViewController *vc) {
    if (!vc || ![vc respondsToSelector:@selector(tableViewDisplayModeSegmentedControl)]) return;
    UISegmentedControl *seg = vc.tableViewDisplayModeSegmentedControl;
    if (!seg || ![seg isKindOfClass:[UISegmentedControl class]]) return;

    BOOL wantSeg = axs_dialmate_shouldShowBlockedSegment();
    BOOL hasSeg = [objc_getAssociatedObject(vc, &axs_dialmate_recentsHasBlockedSegKey) boolValue];

    if (wantSeg) {
        if (!hasSeg && seg.numberOfSegments == 2) {
            [seg insertSegmentWithTitle:@"拦截记录" atIndex:2 animated:NO];
            [seg sizeToFit];
            objc_setAssociatedObject(vc, &axs_dialmate_recentsHasBlockedSegKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (hasSeg) {
        BOOL wasSelected = (seg.selectedSegmentIndex == 2);
        axs_dialmate_setBlockedHistoryVisible(vc, NO);
        if (seg.numberOfSegments > 2) {
            [seg removeSegmentAtIndex:2 animated:NO];
            [seg sizeToFit];
        }
        objc_setAssociatedObject(vc, &axs_dialmate_recentsHasBlockedSegKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (wasSelected) {
            seg.selectedSegmentIndex = 0;
            if ([vc respondsToSelector:@selector(selectedSegmentDidChangeForSender:)]) {
                [vc selectedSegmentDidChangeForSender:seg];
            }
        }
    }
}

static void axs_dialmate_recentsBlockedNotify(CFNotificationCenterRef center, void *observer,
                                              CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    dispatch_async(dispatch_get_main_queue(), ^{
        axs_dialmate_blockedListRevision++;
        axs_dialmate_invalidateBlockedCallCache();
        for (MPRecentsTableViewController *vc in axs_dialmate_recentsControllers().allObjects) {
            if (vc.viewIfLoaded.window && [vc respondsToSelector:@selector(tableView)]) {
                [vc.tableView reloadData];
            }
            AxsDialMateBlockedCallsViewController *blockedVC = objc_getAssociatedObject(vc, &axs_dialmate_recentsBlockedVCKey);
            if (blockedVC) {
                [blockedVC axs_dialmate_reloadRecords];
            }
        }
    });
}

static void axs_dialmate_ensureRecentsBlockedObserverRegistered(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        axs_dialmate_recentsBlockedNotify,
                                        (__bridge CFStringRef)AxsDialMateBlockedListChangedNotify,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}

%group AxsDialMateRecents

%hook MPRecentsTableViewController

- (void)viewDidLoad {
    %orig;
    axs_dialmate_syncBlockedHistorySegment((MPRecentsTableViewController *)self);
    __weak MPRecentsTableViewController *controller = (MPRecentsTableViewController *)self;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:AxsDialMatePreferencesChanged
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
            (void)notification;
            MPRecentsTableViewController *current = controller;
            axs_dialmate_syncBlockedHistorySegment(current);
            if (current.viewIfLoaded.window && [current respondsToSelector:@selector(tableView)]) {
                [current.tableView reloadData];
            }
        }];
    objc_setAssociatedObject(self, &axs_dialmate_recentsObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [axs_dialmate_recentsControllers() addObject:(MPRecentsTableViewController *)self];
    axs_dialmate_ensureRecentsBlockedObserverRegistered();
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    axs_dialmate_syncBlockedHistorySegment((MPRecentsTableViewController *)self);
}

- (void)dealloc {
    id observer = objc_getAssociatedObject(self, &axs_dialmate_recentsObserverKey);
    if (observer) [NSNotificationCenter.defaultCenter removeObserver:observer];
    %orig;
}

- (void)selectedSegmentDidChangeForSender:(id)sender {
    MPRecentsTableViewController *vc = (MPRecentsTableViewController *)self;
    UISegmentedControl *seg = [sender isKindOfClass:[UISegmentedControl class]]
        ? (UISegmentedControl *)sender
        : ([vc respondsToSelector:@selector(tableViewDisplayModeSegmentedControl)]
            ? vc.tableViewDisplayModeSegmentedControl : nil);
    BOOL hasSeg = [objc_getAssociatedObject(vc, &axs_dialmate_recentsHasBlockedSegKey) boolValue];
    if (hasSeg && seg && seg.selectedSegmentIndex == 2) {
        axs_dialmate_setBlockedHistoryVisible(vc, YES);
        return;
    }
    axs_dialmate_setBlockedHistoryVisible(vc, NO);
    %orig;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = %orig;
    CHRecentCall *recent = [self recentCallAtTableViewIndex:indexPath.row];
    axs_dialmate_decorateRecentsCell(cell, recent);
    return cell;
}

%end
%end

%group AxsDialMateRecentsCell

%hook MPRecentsTableViewCell

- (void)prepareForReuse {
    objc_setAssociatedObject(self, &axs_dialmate_recentsCallKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &axs_dialmate_recentsNumberKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(self, &axs_dialmate_recentsLastDecoratedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}

- (void)setItem:(id)item {
    %orig;
    CHRecentCall *recent = objc_getAssociatedObject(self, &axs_dialmate_recentsCallKey);
    if (recent || item) {
        axs_dialmate_decorateRecentsCell((UITableViewCell *)self, recent);
    }
}

- (void)layoutSubviews {
    %orig;
    axs_dialmate_centerRecentsCallTypeIcon((MPRecentsTableViewCell *)self);
}

%end
%end

%group AxsDialMateRecentsIconLayout

%hook NUIContainerView

- (void)layoutSubviews {
    %orig;
    AxsDialMateWeakRecentsCellBox *box = objc_getAssociatedObject(self, &axs_dialmate_recentsOwnerBoxKey);
    if (box && box.cell) {
        axs_dialmate_centerRecentsCallTypeIcon(box.cell);
    }
}

%end
%end

%group AxsDialMateRecentsCellIconCol

%hook MPRecentsTableViewCell

- (void)setHasCallTypeIcon:(BOOL)hasCallTypeIcon {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (!hasCallTypeIcon && [config axs_dialmate_isEnabled] &&
        [config axs_dialmate_flagForKey:@"isRecentsCallIcon" defaultValue:YES]) {
        %orig(YES);
        return;
    }
    %orig;
}

%end
%end

%group AxsDialMateRecentsIcon

%hook PHRecentsController

- (UIImage *)fetchImageForRecentCall:(CHRecentCall *)recentCall {
    UIImage *orig = %orig;
    if (orig) return orig;
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (!recentCall || ![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isRecentsCallIcon" defaultValue:YES]) {
        return orig;
    }
    unsigned int status = [recentCall respondsToSelector:@selector(callStatus)] ? recentCall.callStatus : 0;
    BOOL originated = [recentCall respondsToSelector:@selector(mobileOriginated)] ? recentCall.mobileOriginated : NO;
    NSInteger mediaType = [recentCall respondsToSelector:@selector(mediaType)] ? recentCall.mediaType : 1;
    AxsDialMateRecentCallKind kind = axs_dialmate_recentCallKind(status, originated);
    return axs_dialmate_iconForRecentCallKind(kind, mediaType);
}

%end
%end

%group AxsDialMateRecentsWillDisplay

%hook MPRecentsTableViewController

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    CHRecentCall *recent = [self recentCallAtTableViewIndex:indexPath.row];
    axs_dialmate_decorateRecentsCell(cell, recent);
}

%end
%end

%ctor {
    @autoreleasepool {
        NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
        if ([bundle isEqualToString:@"com.apple.springboard"]) {
            [AxsDialMateCallMonitor axs_dialmate_start];
            [AxsDialMateCallBlocker axs_dialmate_start];
            return;
        }
        if (![bundle isEqualToString:@"com.apple.mobilephone"]) return;
        Class dialer = NSClassFromString(@"DialerController");
        Class lcd = NSClassFromString(@"PHHandsetDialerLCDView");
        if (!class_getInstanceMethod(dialer, @selector(dialerViewTextDidChange:)) ||
            !class_getInstanceMethod(dialer, @selector(_callButtonPressed:)) ||
            !class_getInstanceMethod(dialer, @selector(_callButtonPressedActionWithCallProvider:)) ||
            !class_getInstanceMethod(dialer, @selector(_clearDisplayIfNecessary)) ||
            !class_getInstanceMethod(lcd, @selector(setText:needsFormat:)) ||
            !class_getInstanceMethod(lcd, @selector(setText:needsFormat:name:label:)) ||
            !class_getInstanceMethod(lcd, @selector(setName:numberLabel:suggestion:)) ||
            !class_getInstanceMethod(lcd, @selector(insertStringAtCurrentPosition:deletingPreviousCharacter:)) ||
            !class_getInstanceMethod(lcd, @selector(deleteCharacter)) ||
            !class_getInstanceMethod(lcd, @selector(textField:didUpdateString:))) return;
        %init(AxsDialMatePhone, DialerController = dialer, PHHandsetDialerLCDView = lcd);
        Class dtmf = NSClassFromString(@"TUDTMFSoundPlayer");
        if (dtmf && class_getInstanceMethod(dtmf, @selector(attemptToPlayKey:)) &&
            class_getInstanceMethod(dtmf, @selector(attemptToPlaySoundType:))) {
            %init(AxsDialMateDTMFMute, TUDTMFSoundPlayer = dtmf);
        }
        Class recents = NSClassFromString(@"MPRecentsTableViewController");
        if (recents && class_getInstanceMethod(recents, @selector(recentCallAtTableViewIndex:)) &&
            class_getInstanceMethod(recents, @selector(tableView:cellForRowAtIndexPath:))) {
            %init(AxsDialMateRecents, MPRecentsTableViewController = recents);
            if (class_getInstanceMethod(recents, @selector(tableView:willDisplayCell:forRowAtIndexPath:))) {
                %init(AxsDialMateRecentsWillDisplay, MPRecentsTableViewController = recents);
            }
        }
        Class recentsCell = NSClassFromString(@"MPRecentsTableViewCell");
        if (recentsCell && class_getInstanceMethod(recentsCell, @selector(setItem:))) {
            %init(AxsDialMateRecentsCell, MPRecentsTableViewCell = recentsCell);
            if (class_getInstanceMethod(recentsCell, @selector(setHasCallTypeIcon:))) {
                %init(AxsDialMateRecentsCellIconCol, MPRecentsTableViewCell = recentsCell);
            }
        }
        Class nuiContainer = NSClassFromString(@"NUIContainerView");
        if (nuiContainer && class_getInstanceMethod(nuiContainer, @selector(layoutSubviews))) {
            %init(AxsDialMateRecentsIconLayout, NUIContainerView = nuiContainer);
        }
        Class recentsCtrl = NSClassFromString(@"PHRecentsController");
        if (recentsCtrl && class_getInstanceMethod(recentsCtrl, @selector(fetchImageForRecentCall:))) {
            %init(AxsDialMateRecentsIcon, PHRecentsController = recentsCtrl);
        }
        axs_dialmate_preloadLocations();
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_requestReload];
                }];
        });
    }
}
