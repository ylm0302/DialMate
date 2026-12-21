#import "AxsDialMateInlineMatch.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMateLocationLookup.h"
#import "AxsDialMateNumberSearch.h"
#import "AxsDialMatePreferences.h"

@interface AxsDialMateInlineMatch ()
@property (nonatomic, weak) DialerController *dialer;
@property (nonatomic, strong) UILabel *suggestion;
@property (nonatomic, strong) UILabel *completion;
@property (nonatomic, weak) UITextField *coveredField;
@property (nonatomic) CGFloat fieldAlpha;
@property (nonatomic) BOOL fieldAccessibility;
@property (nonatomic, strong) UISelectionFeedbackGenerator *feedback;
@property (nonatomic, copy) NSString *lastNumber;
@property (nonatomic, copy) NSArray<AxsDialMateT9Entry *> *entries;
@property (nonatomic) NSUInteger contactRevision;
@property (nonatomic) BOOL loadingContacts;
@property (nonatomic) BOOL visible;
@property (nonatomic) BOOL inputRefreshPending;
@property (nonatomic) BOOL suppressInputRefresh;
@property (nonatomic) NSUInteger refreshToken;
@end

@implementation AxsDialMateInlineMatch

- (instancetype)initWithDialer:(DialerController *)dialer {
    self = [super init];
    if (self) {
        _dialer = dialer;
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(axs_dialmate_preferencesChanged:)
             name:AxsDialMatePreferencesChanged object:nil];
        [center addObserver:self selector:@selector(axs_dialmate_contactsChanged:)
             name:CNContactStoreDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(axs_dialmate_didEnterBackground:)
             name:UIApplicationDidEnterBackgroundNotification object:nil];
        [center addObserver:self selector:@selector(axs_dialmate_didBecomeActive:)
             name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(axs_dialmate_textFieldDidChange:)
             name:UITextFieldTextDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(axs_dialmate_didReceiveMemoryWarning:)
             name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    }
    return self;
}

- (void)axs_dialmate_didReceiveMemoryWarning:(NSNotification *)notification {
    (void)notification;
    if (!self.visible) {
        self.entries = nil;
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)axs_dialmate_cancelPendingRefresh {
    self.refreshToken++;
    self.inputRefreshPending = NO;
}

- (void)axs_dialmate_clearLCDContactLabelIfEmpty {
    PHHandsetDialerLCDView *lcd = self.dialer.dialerView.lcdView;
    if (!lcd || [self axs_dialmate_currentLCDNumber].length) return;
    if ([lcd respondsToSelector:@selector(setName:numberLabel:suggestion:)]) {
        [lcd setName:nil numberLabel:nil suggestion:NO];
    }
    if ([lcd respondsToSelector:@selector(contactLabel)]) {
        lcd.contactLabel.text = nil;
        lcd.contactLabel.attributedText = nil;
    }
}

- (void)axs_dialmate_clearDisplay {
    self.suggestion.text = nil;
    self.suggestion.hidden = YES;
    [self axs_dialmate_restoreNumberField];
    self.lastNumber = nil;
    [self axs_dialmate_clearLCDContactLabelIfEmpty];
}

- (NSString *)axs_dialmate_currentLCDNumber {
    PHHandsetDialerLCDView *lcd = self.dialer.dialerView.lcdView;
    UITextField *field = [lcd respondsToSelector:@selector(numberTextField)] ? lcd.numberTextField : nil;
    if (field && field.text.length == 0) return nil;
    NSString *raw = [lcd respondsToSelector:@selector(text)] ? lcd.text : field.text;
    return axs_dialmate_normalizedNumber(raw ?: @"");
}

- (void)axs_dialmate_show {
    self.visible = YES;
    [self axs_dialmate_refreshWithFeedback:NO];
}

- (void)axs_dialmate_hide {
    self.visible = NO;
    [self axs_dialmate_cancelPendingRefresh];
    [self axs_dialmate_clearDisplay];
}

- (void)axs_dialmate_didEnterBackground:(NSNotification *)notification {
    [self axs_dialmate_cancelPendingRefresh];
    [self axs_dialmate_clearDisplay];
}

- (void)axs_dialmate_didBecomeActive:(NSNotification *)notification {
    if (self.visible) [self axs_dialmate_refreshWithFeedback:NO];
    else [self axs_dialmate_clearDisplay];
}

- (void)axs_dialmate_textFieldDidChange:(NSNotification *)notification {
    UITextField *field = self.dialer.dialerView.lcdView.numberTextField;
    if (field && notification.object == field) [self axs_dialmate_inputChanged];
}

- (void)axs_dialmate_restoreNumberField {
    self.completion.hidden = YES;
    if (self.coveredField) {
        self.coveredField.alpha = self.fieldAlpha;
        self.coveredField.isAccessibilityElement = self.fieldAccessibility;
        self.coveredField = nil;
    }
}

- (AxsDialMateT9Entry *)axs_dialmate_bestEntryForNumber:(NSString *)number {
    if (!number.length) return nil;
    AxsDialMateT9Entry *phone = axs_dialmate_bestPhoneMatch(self.entries, number);
    if (phone) return phone;
    if (number.length >= 2 && number.length <= 6) {
        return axs_dialmate_searchContacts(self.entries, number, 1).firstObject;
    }
    return nil;
}

- (void)axs_dialmate_prepareCall {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    self.suppressInputRefresh = YES;
    [self axs_dialmate_cancelPendingRefresh];
    if (!self.visible || ![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isShowT9" defaultValue:YES]) {
        [self axs_dialmate_clearDisplay];
        return;
    }
    PHAbstractDialerView *host = self.dialer.dialerView;
    NSString *typed = [self axs_dialmate_currentLCDNumber];
    AxsDialMateT9Entry *match = [self axs_dialmate_bestEntryForNumber:typed];
    NSString *completed = match ? axs_dialmate_completedNumber(match, typed) : nil;
    NSString *target = completed.length > typed.length ? completed :
        (match && !completed.length && typed.length >= 2 && typed.length <= 6 ? match.dialNumber : nil);
    [self axs_dialmate_clearDisplay];
    if (target.length) {
        [host.lcdView setText:target needsFormat:YES];
        [self.dialer dialerViewTextDidChange:host];
    }
}

- (void)axs_dialmate_didCall {
    self.suppressInputRefresh = NO;
    [self axs_dialmate_cancelPendingRefresh];
    [self axs_dialmate_clearDisplay];
}

- (void)axs_dialmate_preferencesChanged:(NSNotification *)notification {
    [self axs_dialmate_refreshWithFeedback:NO];
}

- (void)axs_dialmate_contactsChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.contactRevision++;
        self.entries = nil;
        [self axs_dialmate_refreshWithFeedback:NO];
    });
}

- (void)axs_dialmate_loadContacts {
    if (self.loadingContacts || self.entries) return;
    CNContactStore *store = self.dialer.contactStore;
    if (!store) return;
    self.loadingContacts = YES;
    NSUInteger revision = self.contactRevision;
    __weak AxsDialMateInlineMatch *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CNContactFetchRequest *request = [[CNContactFetchRequest alloc] initWithKeysToFetch:@[
            [CNContactFormatter descriptorForRequiredKeysForStyle:CNContactFormatterStyleFullName],
            CNContactPhoneNumbersKey
        ]];
        request.sortOrder = CNContactSortOrderUserDefault;
        NSMutableArray<AxsDialMateT9Entry *> *entries = [NSMutableArray array];
        BOOL success = [store enumerateContactsWithFetchRequest:request error:NULL
            usingBlock:^(CNContact *contact, BOOL *stop) {
                NSString *name = [CNContactFormatter stringFromContact:contact style:CNContactFormatterStyleFullName];
                NSArray<NSString *> *nameKeys = axs_dialmate_t9NameKeys(name ?: @"");
                for (CNLabeledValue<CNPhoneNumber *> *phone in contact.phoneNumbers) {
                    AxsDialMateT9Entry *entry = [[AxsDialMateT9Entry alloc] initWithName:name ?: @""
                        displayNumber:phone.value.stringValue nameKeys:nameKeys];
                    if (entry) [entries addObject:entry];
                }
            }];
        dispatch_async(dispatch_get_main_queue(), ^{
            AxsDialMateInlineMatch *state = weakSelf;
            state.loadingContacts = NO;
            if (state.contactRevision == revision) state.entries = success ? entries : @[];
            [state axs_dialmate_refreshWithFeedback:NO];
        });
    });
}

- (void)axs_dialmate_inputChanged {
    if (!self.visible || self.suppressInputRefresh || self.inputRefreshPending) return;
    self.inputRefreshPending = YES;
    NSUInteger token = self.refreshToken;
    __weak AxsDialMateInlineMatch *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        AxsDialMateInlineMatch *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.refreshToken != token || strongSelf.suppressInputRefresh) return;
        strongSelf.inputRefreshPending = NO;
        [strongSelf axs_dialmate_refreshWithFeedback:YES];
    });
}

- (void)axs_dialmate_refreshWithFeedback:(BOOL)feedback {
    if (!self.visible || self.suppressInputRefresh) return;
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    PHAbstractDialerView *dialerView = self.dialer.dialerView;
    PHHandsetDialerLCDView *lcd = dialerView.lcdView;
    if (![config axs_dialmate_isEnabled] || !dialerView.window ||
        ![lcd respondsToSelector:@selector(text)] || ![lcd respondsToSelector:@selector(numberTextField)]) {
        [self axs_dialmate_clearDisplay];
        return;
    }

    BOOL matchEnabled = [config axs_dialmate_flagForKey:@"isShowT9" defaultValue:YES];
    if (matchEnabled) [self axs_dialmate_loadContacts];
    NSString *number = [self axs_dialmate_currentLCDNumber];
    if (feedback && number.length > self.lastNumber.length &&
        [config axs_dialmate_flagForKey:@"isDialerVibration" defaultValue:NO]) {
        if (!self.feedback) self.feedback = [[UISelectionFeedbackGenerator alloc] init];
        [self.feedback selectionChanged];
    }
    self.lastNumber = number;

    NSString *text = nil;
    AxsDialMateT9Entry *entry = nil;
    NSString *completed = nil;
    if (number) {
        entry = matchEnabled ? [self axs_dialmate_bestEntryForNumber:number] : nil;
        completed = entry ? axs_dialmate_completedNumber(entry, number) : nil;
        if (entry) {
            if (completed.length) {
                text = entry.name;
            } else {
                text = entry.name.length
                    ? [NSString stringWithFormat:@"%@ · %@", entry.name, entry.displayNumber]
                    : entry.displayNumber;
            }
        } else if ([config axs_dialmate_flagForKey:@"isShowLocation" defaultValue:YES]) {
            text = axs_dialmate_locationForNumber(number);
        }
    }
    UITextField *field = lcd.numberTextField;
    if (completed.length && field.superview) {
        if (!self.completion) {
            UILabel *label = [[UILabel alloc] init];
            label.adjustsFontSizeToFitWidth = YES;
            label.minimumScaleFactor = 0.45;
            label.accessibilityIdentifier = @"AxsDialMateCompletion";
            self.completion = label;
        }
        if (self.coveredField != field) {
            [self axs_dialmate_restoreNumberField];
            self.coveredField = field;
            self.fieldAlpha = field.alpha;
            self.fieldAccessibility = field.isAccessibilityElement;
        }
        NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithString:completed
            attributes:@{NSForegroundColorAttributeName: UIColor.secondaryLabelColor}];
        [styled addAttribute:NSForegroundColorAttributeName value:UIColor.systemBlueColor
            range:NSMakeRange(0, number.length)];
        self.completion.attributedText = styled;
        self.completion.font = field.font;
        self.completion.textAlignment = field.textAlignment;
        field.alpha = 0;
        field.isAccessibilityElement = NO;
        self.completion.isAccessibilityElement = YES;
        self.completion.accessibilityLabel = completed;
        if (self.completion.superview != dialerView) [dialerView addSubview:self.completion];
        [self axs_dialmate_layout];
    } else {
        [self axs_dialmate_restoreNumberField];
    }
    if (!text.length) {
        self.suggestion.text = nil;
        self.suggestion.hidden = YES;
        return;
    }
    if (!self.suggestion) {
        UILabel *label = [[UILabel alloc] init];
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        label.adjustsFontForContentSizeCategory = YES;
        label.textColor = UIColor.secondaryLabelColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.8;
        label.accessibilityIdentifier = @"AxsDialMateInlineMatch";
        self.suggestion = label;
    }
    self.suggestion.text = text;
    if (self.suggestion.superview != dialerView) [dialerView addSubview:self.suggestion];
    [self axs_dialmate_layout];
}

- (void)axs_dialmate_layout {
    UILabel *label = self.suggestion;
    PHAbstractDialerView *host = self.dialer.dialerView;
    if (!self.visible) return;
    UITextField *field = host.lcdView.numberTextField;
    if (!field.superview) return;
    if (![self axs_dialmate_currentLCDNumber].length) {
        [self axs_dialmate_clearDisplay];
        return;
    }

    CGRect fieldRect = [host convertRect:field.bounds fromView:field];
    if (self.coveredField == field && self.completion.text.length) {
        self.completion.frame = fieldRect;
        self.completion.font = field.font;
        self.completion.hidden = NO;
        field.alpha = 0;
        [host bringSubviewToFront:self.completion];
    }
    if (!label.text.length || label.superview != host) return;
    CGFloat height = ceil(label.font.lineHeight) + 2;
    CGFloat top = CGRectGetMinY(fieldRect) - height - 4;
    if (top < host.safeAreaInsets.top) {
        UIView *keypad = host.phonePadView;
        if (!keypad.superview) {
            label.hidden = YES;
            return;
        }
        CGRect keypadRect = [host convertRect:keypad.bounds fromView:keypad];
        top = CGRectGetMaxY(fieldRect) + 4;
        if (top + height + 4 > CGRectGetMinY(keypadRect)) {
            label.hidden = YES;
            return;
        }
    }
    label.frame = CGRectMake(12, top, MAX(0, CGRectGetWidth(host.bounds) - 24), height);
    label.hidden = NO;
}

@end
