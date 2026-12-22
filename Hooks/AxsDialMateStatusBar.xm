#import "AxsDialMateBatteryDetailView.h"
#import "AxsDialMateBatteryInfo.h"
#import "AxsDialMateCPUFrequency.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMateNetSpeed.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMatePrivate.h"
#import "AxsDialMateRecentsStyle.h"
#import "AxsDialMateTimeFormat.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char axs_dialmate_savedTimeKey;
static char axs_dialmate_savedTimeFontKey;
static char axs_dialmate_savedTimeLinesKey;
static char axs_dialmate_savedTimeAdjustsFontKey;
static char axs_dialmate_savedTimeMinScaleKey;
static char axs_dialmate_managedTimeViewKey;
static char axs_dialmate_isPillTimeViewKey;
static char axs_dialmate_usingRichAttrKey;
static char axs_dialmate_applyingRichTimeKey;
static char axs_dialmate_hiddenByStandaloneKey;
static char axs_dialmate_realAlphaKey;
static char axs_dialmate_savedCarrierKey;
static char axs_dialmate_didMoveTimeKey;
static char axs_dialmate_barAttachmentsKey;
static NSString * const AxsDialMateBatteryBreathAnimKey = @"axs_dialmate_battery_breath";
static NSString * const AxsDialMateBatteryBreathGlowKey = @"axs_dialmate_battery_breath_glow";
static char axs_dialmate_batteryShadowBoundsKey;

static BOOL axs_dialmate_sbBoolDefault(NSDictionary *settings, NSString *key, BOOL defaultValue) {
    id val = settings[key];
    return [val isKindOfClass:[NSNumber class]] ? [(NSNumber *)val boolValue] : defaultValue;
}

static BOOL axs_dialmate_sbBool(NSDictionary *settings, NSString *key) {
    id val = settings[key];
    return [val isKindOfClass:[NSNumber class]] && [(NSNumber *)val boolValue];
}

static BOOL axs_dialmate_isColorLight(UIColor *color) {
    if (!color) return YES;
    CGFloat w = 0, a = 1;
    if ([color getWhite:&w alpha:&a]) {
        return w > 0.55;
    }
    CGFloat r = 0, g = 0, b = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.55;
    }
    return YES;
}

static BOOL axs_dialmate_isRealStatusBarFont(UIFont *font) {
    return font && font.pointSize > 5.0 && font.pointSize < 16.5;
}

static UIFont *axs_dialmate_defaultStatusBarTimeFont(void) {
    return [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightSemibold];
}

static _UIStatusBarStringView *axs_dialmate_existingTimeView(_UIStatusBarTimeItem *item, NSString *ivarName) {
    if (!item || !ivarName.length) return nil;
    @try {
        id v = [item valueForKey:ivarName];
        if ([v isKindOfClass:[UILabel class]]) return (_UIStatusBarStringView *)v;
    } @catch (NSException *e) {
        (void)e;
    }
    return nil;
}

static UIColor *axs_dialmate_batteryBreathCustomColor(NSDictionary *settings) {
    if (!settings) return nil;
    id raw = settings[@"batteryBreathColor"];
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSString *hex = (NSString *)raw;
    static NSString *cachedHex;
    static UIColor *cachedColor;
    if (cachedHex && [cachedHex isEqualToString:hex]) {
        return cachedColor;
    }
    double r = 0, g = 0, b = 0;
    UIColor *parsed = axs_dialmate_parseHexColor(hex, &r, &g, &b)
        ? [UIColor colorWithRed:r green:g blue:b alpha:1.0] : nil;
    cachedHex = [hex copy];
    cachedColor = parsed;
    return parsed;
}

static _PMLowPowerMode *axs_dialmate_lowPowerController(void) {
    static _PMLowPowerMode *controller;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/LowPowerMode.framework/LowPowerMode", RTLD_NOW);
        Class cls = NSClassFromString(@"_PMLowPowerMode");
        if (!cls) return;
        if ([cls respondsToSelector:@selector(sharedInstance)]) {
            controller = [cls sharedInstance];
        } else {
            controller = [[cls alloc] init];
        }
    });
    return controller;
}

static Class axs_dialmate_statusBarClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = NSClassFromString(@"_UIStatusBar");
    });
    return cls;
}

static _UIStatusBar *axs_dialmate_statusBarForView(UIView *view) {
    Class barCls = axs_dialmate_statusBarClass();
    if (!barCls || !view) return nil;
    for (UIView *cur = view; cur; cur = cur.superview) {
        if ([cur isKindOfClass:barCls]) {
            return (_UIStatusBar *)cur;
        }
    }
    return nil;
}

static _UIStatusBar *axs_dialmate_statusBarForTimeItem(_UIStatusBarTimeItem *item) {
    if (!item) return nil;
    if ([item respondsToSelector:@selector(statusBar)]) {
        _UIStatusBar *bar = item.statusBar;
        if (bar) return bar;
    }
    _UIStatusBarStringView *v = axs_dialmate_existingTimeView(item, @"_shortTimeView")
        ?: axs_dialmate_existingTimeView(item, @"_timeView")
        ?: axs_dialmate_existingTimeView(item, @"_pillTimeView");
    return axs_dialmate_statusBarForView(v);
}

static BOOL axs_dialmate_isPortraitFullWidthForeground(UIView *fg) {
    if (!fg) return NO;
    CGRect screenBounds = UIScreen.mainScreen.bounds;
    CGFloat portraitW = MIN(CGRectGetWidth(screenBounds), CGRectGetHeight(screenBounds));
    CGFloat fgW = CGRectGetWidth(fg.bounds);
    if (portraitW < 100.0 || fgW < 1.0) return NO;
    return fabs(fgW - portraitW) <= 4.0;
}

static BOOL axs_dialmate_isNativeTimeViewActiveInForeground(UIView *view, UIView *fg) {
    if (!view || !fg || view.hidden || ![view isDescendantOfView:fg]) return NO;
    BOOL hiddenByUs = [objc_getAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey) boolValue];
    CGFloat effectiveAlpha = view.alpha;
    if (hiddenByUs) {
        NSNumber *savedAlpha = objc_getAssociatedObject(view, &axs_dialmate_realAlphaKey);
        effectiveAlpha = savedAlpha ? savedAlpha.doubleValue : 1.0;
    }
    if (effectiveAlpha <= 0.05) return NO;
    if (CGRectGetWidth(view.bounds) < 1.0 || CGRectGetHeight(view.bounds) < 1.0) return NO;
    for (UIView *p = view.superview; p && p != fg; p = p.superview) {
        if (p.hidden || p.alpha <= 0.05) return NO;
    }
    return YES;
}

typedef struct {
    BOOL hasBreadcrumb;
    BOOL hasSideIndicator;
    CGFloat safeMinX;
    CGFloat safeMaxX;
} AxsDialMateLeadingLayout;

static NSString *axs_dialmate_displayItemIdentifier(id displayItem) {
    if (!displayItem) return nil;
    @try {
        id ident = [displayItem respondsToSelector:@selector(identifier)]
            ? [displayItem valueForKey:@"identifier"] : nil;
        if ([ident isKindOfClass:[NSString class]]) return (NSString *)ident;
        if (ident && [ident respondsToSelector:@selector(string)]) {
            id str = [ident valueForKey:@"string"];
            if ([str isKindOfClass:[NSString class]]) return (NSString *)str;
        }
        return [ident description];
    } @catch (NSException *e) {
        (void)e;
        return nil;
    }
}

static BOOL axs_dialmate_isBreadcrumbIdentifier(NSString *ident, id displayItem) {
    if (ident.length) {
        NSString *lower = ident.lowercaseString;
        if ([lower containsString:@"navigation"] ||
            [lower containsString:@"breadcrumb"] ||
            [lower containsString:@"backto"] ||
            [lower containsString:@"return"]) {
            return YES;
        }
    }
    NSString *clsName = NSStringFromClass([displayItem class]);
    if (clsName.length) {
        NSString *lower = clsName.lowercaseString;
        if ([lower containsString:@"navigation"] || [lower containsString:@"breadcrumb"]) {
            return YES;
        }
    }
    return NO;
}

static BOOL axs_dialmate_isTimeOrPillIdentifier(NSString *ident, id displayItem) {
    if (displayItem) {
        NSString *clsName = NSStringFromClass([displayItem class]);
        if (clsName.length && [clsName.lowercaseString containsString:@"time"]) {
            return YES;
        }
    }
    if (!ident.length) return NO;
    NSString *lower = ident.lowercaseString;
    if ([lower containsString:@"timer"]) return NO;
    return [lower containsString:@"shorttime"] ||
           [lower containsString:@"timeentry"] ||
           [lower containsString:@"pilltime"] ||
           [lower containsString:@"bartime"] ||
           [lower containsString:@"pillbackground"] ||
           [lower hasSuffix:@".time"] ||
           [lower isEqualToString:@"time"];
}

static void axs_dialmate_appendDisplayItems(NSMutableOrderedSet *dest, id collection) {
    if (!dest || !collection) return;
    if ([collection isKindOfClass:[NSDictionary class]]) {
        for (id obj in ((NSDictionary *)collection).allValues) {
            if (obj) [dest addObject:obj];
        }
    } else if ([collection respondsToSelector:@selector(countByEnumeratingWithState:objects:count:)]) {
        // 兼容 NSOrderedSet（iOS 16 _UIStatusBarRegion.displayItems）、NSArray、NSSet。
        for (id obj in collection) {
            if (obj) [dest addObject:obj];
        }
    }
}

static void axs_dialmate_restoreStandaloneAlphaIfNeeded(UIView *view) {
    if (!view || !objc_getAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey)) return;
    NSNumber *savedAlpha = objc_getAssociatedObject(view, &axs_dialmate_realAlphaKey);
    objc_setAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &axs_dialmate_realAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.alpha = savedAlpha ? savedAlpha.doubleValue : 1.0;
}

static AxsDialMateLeadingLayout axs_dialmate_inspectLeadingConflicts(_UIStatusBar *bar,
                                                                     UIView *fg,
                                                                     UIView *nativeTimeView,
                                                                     UIView *overlayTimeView) {
    CGFloat fgW = CGRectGetWidth(fg.bounds);
    AxsDialMateLeadingLayout layout;
    layout.hasBreadcrumb = NO;
    layout.hasSideIndicator = NO;
    // 避开刘海屏左上圆角裁切区域（iPhone 12 Pro 等 390pt 机型圆角约 12-14pt）。
    layout.safeMinX = 12.0;
    layout.safeMaxX = fmax(layout.safeMinX, fgW * 0.26);
    if (!bar || !fg || fgW < 10.0) return layout;

    CGRect timeRect = CGRectZero;
    BOOL hasTimeRect = NO;
    if (nativeTimeView && [nativeTimeView isDescendantOfView:fg]) {
        timeRect = [nativeTimeView convertRect:nativeTimeView.bounds toView:fg];
        hasTimeRect = (CGRectGetWidth(timeRect) > 1.0 && CGRectGetHeight(timeRect) > 1.0);
    }
    CGFloat timeMidX = hasTimeRect ? CGRectGetMidX(timeRect) : 48.0;

    NSMutableOrderedSet *displayItems = [NSMutableOrderedSet orderedSet];
    @try {
        id regions = [bar respondsToSelector:@selector(regions)] ? [bar valueForKey:@"regions"] : [bar valueForKey:@"_regions"];
        if ([regions isKindOfClass:[NSDictionary class]]) {
            [(NSDictionary *)regions enumerateKeysAndObjectsUsingBlock:^(id key, id region, BOOL *stop) {
                (void)stop;
                NSString *keyStr = [key isKindOfClass:[NSString class]] ? (NSString *)key : [key description];
                if (!keyStr.length) return;
                NSString *lowerKey = keyStr.lowercaseString;
                if (![lowerKey containsString:@"leading"] && ![lowerKey containsString:@"breadcrumb"]) return;
                id items = [region respondsToSelector:@selector(displayItems)] ? [region valueForKey:@"displayItems"] : nil;
                axs_dialmate_appendDisplayItems(displayItems, items);
                id enabledItems = [region respondsToSelector:@selector(enabledDisplayItems)] ? [region valueForKey:@"enabledDisplayItems"] : nil;
                axs_dialmate_appendDisplayItems(displayItems, enabledItems);
            }];
        }
    } @catch (NSException *e) {
        (void)e;
    }

    // 兜底：遍历 _UIStatusBar.items 下全部 displayItems（兼容定位/专注/VPN/闹钟/返回应用面包屑）。
    @try {
        NSDictionary *barItems = [bar respondsToSelector:@selector(items)] ? bar.items : [bar valueForKey:@"_items"];
        if ([barItems isKindOfClass:[NSDictionary class]]) {
            for (id item in barItems.allValues) {
                NSString *clsName = NSStringFromClass([item class]);
                if (clsName.length && [clsName.lowercaseString containsString:@"timeitem"]) continue;
                id dItems = [item respondsToSelector:@selector(displayItems)] ? [item valueForKey:@"displayItems"] : nil;
                axs_dialmate_appendDisplayItems(displayItems, dItems);
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }

    for (id displayItem in displayItems) {
        if (!displayItem) continue;
        @try {
            if ([displayItem respondsToSelector:@selector(isEnabled)] && ![displayItem isEnabled]) continue;
            UIView *v = [displayItem respondsToSelector:@selector(view)] ? [displayItem valueForKey:@"view"] : nil;
            if (![v isKindOfClass:[UIView class]]) continue;
            if (v == overlayTimeView || v == nativeTimeView) continue;
            if (nativeTimeView && ([nativeTimeView isDescendantOfView:v] || [v isDescendantOfView:nativeTimeView])) continue;
            if (v.hidden || v.alpha <= 0.05 || ![v isDescendantOfView:fg]) continue;

            BOOL ancestorHidden = NO;
            for (UIView *p = v.superview; p && p != fg; p = p.superview) {
                if (p.hidden || p.alpha <= 0.05) { ancestorHidden = YES; break; }
            }
            if (ancestorHidden) continue;

            CGRect r = [v convertRect:v.bounds toView:fg];
            if (CGRectGetWidth(r) < 1.0 || CGRectGetHeight(r) < 1.0) continue;
            if (CGRectGetMinX(r) > fgW * 0.38 || CGRectGetMaxX(r) < 0.0 || CGRectGetMidY(r) > 64.0) continue;

            NSString *ident = axs_dialmate_displayItemIdentifier(displayItem);
            if (axs_dialmate_isBreadcrumbIdentifier(ident, displayItem)) {
                layout.hasBreadcrumb = YES;
                return layout;
            }
            if (axs_dialmate_isTimeOrPillIdentifier(ident, displayItem)) continue;

            layout.hasSideIndicator = YES;
            if (CGRectGetMidX(r) >= timeMidX) {
                // 定位箭头等图标在时间右侧，安全右边界留出 3pt 呼吸间距。
                layout.safeMaxX = fmin(layout.safeMaxX, CGRectGetMinX(r) - 3.0);
            } else {
                layout.safeMinX = fmax(layout.safeMinX, CGRectGetMaxX(r) + 3.0);
            }
        } @catch (NSException *e) {
            (void)e;
        }
    }
    return layout;
}

static UIColor *axs_dialmate_resolveConcreteColor(UIColor *color, UITraitCollection *traits) {
    if (!color) return nil;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    if (!resolved) return nil;
    CGFloat alpha = 0.0;
    if ([resolved getWhite:NULL alpha:&alpha] || [resolved getRed:NULL green:NULL blue:NULL alpha:&alpha]) {
        if (alpha < 0.5) return nil;
    }
    return resolved;
}

static UIColor *axs_dialmate_concreteColorForView(UILabel *label) {
    if (!label || !label.textColor) return nil;
    return axs_dialmate_resolveConcreteColor(label.textColor, label.traitCollection);
}

static UILabel *axs_dialmate_makeForegroundLabel(void) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightBold];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = UIColor.clearColor;
    label.textAlignment = NSTextAlignmentRight;
    label.lineBreakMode = NSLineBreakByClipping;
    label.numberOfLines = 0;
    label.userInteractionEnabled = NO;
    label.hidden = YES;
    return label;
}

@interface AxsDialMateStatusBarTimeView : UIView
@property (nonatomic, strong) UILabel *richLabel;
@property (nonatomic, strong) UIView *capsuleOuterView;
@property (nonatomic, strong) UILabel *capsuleWeekdayLabel;
@property (nonatomic, strong) UIView *capsuleInnerView;
@property (nonatomic, strong) UILabel *capsuleTimeLabel;
@property (nonatomic, weak) NSDictionary *lastSettingsRef;
@property (nonatomic) long long lastTickBucket;
@property (nonatomic, strong) UIColor *lastTextColor;
@property (nonatomic) BOOL hasCachedRender;
@property (nonatomic) NSInteger lastBatMA;
@property (nonatomic) NSInteger lastBatTemp10;
@property (nonatomic) BOOL lastCompactMode;
@property (nonatomic) CGSize lastRenderedSize;
- (CGSize)axs_dialmate_updateWithSettings:(NSDictionary *)settings
                                  battery:(AxsDialMateBatterySnapshot *)battery
                                textColor:(UIColor *)textColor
                              compactMode:(BOOL)compactMode;
- (void)axs_dialmate_invalidateRenderCache;
@end

@implementation AxsDialMateStatusBarTimeView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.clipsToBounds = NO;
        _lastTickBucket = -1;

        _richLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _richLabel.backgroundColor = UIColor.clearColor;
        _richLabel.numberOfLines = 0;
        _richLabel.lineBreakMode = NSLineBreakByClipping;
        _richLabel.adjustsFontSizeToFitWidth = NO;
        _richLabel.textAlignment = NSTextAlignmentCenter;
        _richLabel.userInteractionEnabled = NO;
        [self addSubview:_richLabel];

        _capsuleOuterView = [[UIView alloc] initWithFrame:CGRectZero];
        _capsuleOuterView.layer.cornerRadius = 10.0;
        _capsuleOuterView.layer.masksToBounds = YES;
        _capsuleOuterView.userInteractionEnabled = NO;
        _capsuleOuterView.hidden = YES;

        _capsuleWeekdayLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _capsuleWeekdayLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
        _capsuleWeekdayLabel.textAlignment = NSTextAlignmentCenter;
        [_capsuleOuterView addSubview:_capsuleWeekdayLabel];

        _capsuleInnerView = [[UIView alloc] initWithFrame:CGRectZero];
        _capsuleInnerView.layer.cornerRadius = 7.5;
        _capsuleInnerView.layer.masksToBounds = YES;
        [_capsuleOuterView addSubview:_capsuleInnerView];

        _capsuleTimeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _capsuleTimeLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
        _capsuleTimeLabel.textAlignment = NSTextAlignmentCenter;
        _capsuleTimeLabel.textColor = UIColor.whiteColor;
        [_capsuleInnerView addSubview:_capsuleTimeLabel];

        [self addSubview:_capsuleOuterView];
    }
    return self;
}

- (void)axs_dialmate_invalidateRenderCache {
    self.hasCachedRender = NO;
    self.lastSettingsRef = nil;
    self.lastTickBucket = -1;
    self.lastTextColor = nil;
}

- (CGSize)axs_dialmate_updateWithSettings:(NSDictionary *)settings
                                  battery:(AxsDialMateBatterySnapshot *)battery
                                textColor:(UIColor *)textColor
                              compactMode:(BOOL)compactMode {
    UIColor *effectiveColor = textColor ?: UIColor.whiteColor;
    BOOL isLightContent = axs_dialmate_isColorLight(effectiveColor);
    BOOL isCapsule = !compactMode && axs_dialmate_isCapsuleTimePreset(settings);
    BOOL needsSeconds = !compactMode && !isCapsule && axs_dialmate_formatNeedsSeconds(axs_dialmate_resolveTimeFormat(settings));
    NSTimeInterval nowSec = [NSDate date].timeIntervalSince1970;
    long long tickBucket = needsSeconds ? (long long)floor(nowSec) : (long long)floor(nowSec / 60.0);
    NSInteger batMA = battery ? battery.amperageMA : 0;
    NSInteger batTemp10 = battery ? (NSInteger)llround(battery.temperatureC * 10.0) : 0;

    if (self.hasCachedRender &&
        self.lastSettingsRef == settings &&
        self.lastTickBucket == tickBucket &&
        self.lastTextColor && [self.lastTextColor isEqual:effectiveColor] &&
        self.lastBatMA == batMA &&
        self.lastBatTemp10 == batTemp10 &&
        self.lastCompactMode == compactMode) {
        return self.lastRenderedSize;
    }

    self.lastSettingsRef = settings;
    self.lastTickBucket = tickBucket;
    self.lastTextColor = effectiveColor;
    self.lastBatMA = batMA;
    self.lastBatTemp10 = batTemp10;
    self.lastCompactMode = compactMode;

    if (compactMode) {
        self.capsuleOuterView.hidden = YES;
        self.richLabel.hidden = NO;
        NSString *hhmm = nil;
        axs_dialmate_capsuleWeekdayAndTime([NSDate date], NULL, &hhmm);
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:14.0 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: effectiveColor,
        };
        NSAttributedString *attr = [[NSAttributedString alloc] initWithString:(hhmm ?: @"") attributes:attrs];
        if (![self.richLabel.attributedText isEqualToAttributedString:attr]) {
            self.richLabel.attributedText = attr;
        }
        CGSize fit = [self.richLabel sizeThatFits:CGSizeMake(80.0, 24.0)];
        CGFloat w = ceil(fit.width) + 2.0;
        CGFloat h = MAX(14.0, ceil(fit.height));
        self.richLabel.frame = CGRectMake(0, 0, w, h);
        self.lastRenderedSize = CGSizeMake(w, h);
        self.hasCachedRender = YES;
        return self.lastRenderedSize;
    }

    if (isCapsule) {
        self.richLabel.hidden = YES;
        self.capsuleOuterView.hidden = NO;

        NSString *wd = @"";
        NSString *tm = @"";
        axs_dialmate_capsuleWeekdayAndTime([NSDate date], &wd, &tm);
        self.capsuleWeekdayLabel.text = wd;
        self.capsuleTimeLabel.text = tm;

        // 仿照电话助手胶囊配色：浅色内容（深底）使用深蓝外框+纯白字，深色内容（浅底）使用柔雾蓝外框+炭灰内胶囊。
        if (isLightContent) {
            self.capsuleOuterView.backgroundColor = [UIColor colorWithRed:0.24 green:0.36 blue:0.44 alpha:0.90];
            self.capsuleWeekdayLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
            self.capsuleInnerView.backgroundColor = [UIColor colorWithRed:0.10 green:0.15 blue:0.19 alpha:0.95];
            self.capsuleTimeLabel.textColor = UIColor.whiteColor;
        } else {
            self.capsuleOuterView.backgroundColor = [UIColor colorWithRed:0.53 green:0.66 blue:0.73 alpha:0.94];
            self.capsuleWeekdayLabel.textColor = [UIColor colorWithRed:0.11 green:0.16 blue:0.20 alpha:1.0];
            self.capsuleInnerView.backgroundColor = [UIColor colorWithRed:0.17 green:0.23 blue:0.27 alpha:0.96];
            self.capsuleTimeLabel.textColor = UIColor.whiteColor;
        }

        [self.capsuleWeekdayLabel sizeToFit];
        [self.capsuleTimeLabel sizeToFit];
        CGFloat wdW = ceil(self.capsuleWeekdayLabel.bounds.size.width);
        CGFloat tmW = ceil(self.capsuleTimeLabel.bounds.size.width);
        CGFloat outerH = 20.0;
        CGFloat innerH = 15.0;
        CGFloat innerW = tmW + 10.0;
        CGFloat leftPad = 7.0;
        CGFloat midGap = 4.0;
        CGFloat rightPad = 2.5;
        CGFloat outerW = leftPad + wdW + midGap + innerW + rightPad;

        self.capsuleOuterView.frame = CGRectMake(0, 0, outerW, outerH);
        self.capsuleWeekdayLabel.frame = CGRectMake(leftPad, (outerH - ceil(self.capsuleWeekdayLabel.bounds.size.height)) * 0.5,
                                                    wdW, ceil(self.capsuleWeekdayLabel.bounds.size.height));
        self.capsuleInnerView.frame = CGRectMake(leftPad + wdW + midGap, (outerH - innerH) * 0.5, innerW, innerH);
        self.capsuleTimeLabel.frame = self.capsuleInnerView.bounds;
        self.lastRenderedSize = CGSizeMake(outerW, outerH);
        self.hasCachedRender = YES;
        return self.lastRenderedSize;
    }

    self.capsuleOuterView.hidden = YES;
    self.richLabel.hidden = NO;

    BOOL isMultiLine = NO;
    BOOL hasCustomStyle = NO;
    NSAttributedString *attr = axs_dialmate_formatRichTimeAttributedStringForStyle(
        settings, [NSDate date], battery, axs_dialmate_defaultStatusBarTimeFont(),
        effectiveColor, isLightContent, &isMultiLine, &hasCustomStyle);
    if (!attr.length) {
        self.richLabel.attributedText = nil;
        self.lastRenderedSize = CGSizeZero;
        self.hasCachedRender = YES;
        return CGSizeZero;
    }
    if (![self.richLabel.attributedText isEqualToAttributedString:attr]) {
        self.richLabel.attributedText = attr;
    }
    CGSize fit = [self.richLabel sizeThatFits:CGSizeMake(140.0, 44.0)];
    CGFloat w = ceil(fit.width) + 2.0;
    CGFloat h = MAX(14.0, ceil(fit.height));
    self.richLabel.frame = CGRectMake(0, 0, w, h);
    self.lastRenderedSize = CGSizeMake(w, h);
    self.hasCachedRender = YES;
    return self.lastRenderedSize;
}

@end

// 每个 _UIStatusBar 挂载一套独立子视图（放入 foregroundView），与原生状态栏共享动画/显隐/文件夹遮罩/色彩。
@interface AxsDialMateStatusBarAttachments : NSObject
@property (nonatomic, strong) AxsDialMateStatusBarTimeView *timeView;
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *batteryInfoLabel;
@property (nonatomic, strong) UILabel *cpuFrequencyLabel;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UILabel *> *batteryMetricLabels;
@property (nonatomic, weak) _UIStatusBarTimeItem *timeItem;
@property (nonatomic, strong) UIColor *lastResolvedColor;
@property (nonatomic) BOOL isSyncing;
@end

@implementation AxsDialMateStatusBarAttachments
@end

static AxsDialMateStatusBarAttachments *axs_dialmate_attachmentsForBar(_UIStatusBar *bar, BOOL create) {
    if (!bar) return nil;
    AxsDialMateStatusBarAttachments *att = objc_getAssociatedObject(bar, &axs_dialmate_barAttachmentsKey);
    if (!att && create) {
        att = [[AxsDialMateStatusBarAttachments alloc] init];
        objc_setAssociatedObject(bar, &axs_dialmate_barAttachmentsKey, att, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return att;
}

@interface NSObject (AxsDialMateBatteryGestureRuntime)
- (UIInterfaceOrientation)activeInterfaceOrientation;
- (UIInterfaceOrientation)interfaceOrientation;
- (double)statusBarAlpha;
@end

static BOOL axs_dialmate_isLandscapeOrientation(UIInterfaceOrientation orientation) {
    return orientation == UIInterfaceOrientationLandscapeLeft ||
           orientation == UIInterfaceOrientationLandscapeRight;
}

static BOOL axs_dialmate_isHomeScreenEditing(void) {
    // iOS 16 桌面编辑态由 SBHIconManager 权威管理；进入编辑态后右上角会出现「完成」按钮，绝不可拦截触摸。
    Class icCls = NSClassFromString(@"SBIconController");
    if (!icCls || ![icCls respondsToSelector:@selector(sharedInstance)]) return NO;
    id ic = ((id(*)(id, SEL))objc_msgSend)(icCls, @selector(sharedInstance));
    if (!ic) return NO;
    if ([ic respondsToSelector:@selector(iconManager)]) {
        id mgr = ((id(*)(id, SEL))objc_msgSend)(ic, @selector(iconManager));
        if (mgr && [mgr respondsToSelector:@selector(isEditing)]) {
            return ((BOOL(*)(id, SEL))objc_msgSend)(mgr, @selector(isEditing));
        }
    }
    if ([ic respondsToSelector:@selector(isEditing)]) {
        return ((BOOL(*)(id, SEL))objc_msgSend)(ic, @selector(isEditing));
    }
    return NO;
}

static BOOL axs_dialmate_isViewEffectivelyVisible(UIView *view) {
    if (!view || !view.window || view.hidden || view.alpha <= 0.05) return NO;
    if (CGRectGetWidth(view.bounds) < 1.0 || CGRectGetHeight(view.bounds) < 1.0) return NO;
    for (UIView *cur = view.superview; cur; cur = cur.superview) {
        if (cur.hidden || cur.alpha <= 0.05) return NO;
    }
    return YES;
}

static BOOL axs_dialmate_shouldAllowBatteryDetailGesture(void) {
    UIApplication *app = UIApplication.sharedApplication;
    // SpringBoard 上 UIScreen.mainScreen.bounds 在 iPhone 始终是竖屏尺寸，必须读取真实活跃方向。
    if ([app respondsToSelector:@selector(activeInterfaceOrientation)]) {
        UIInterfaceOrientation active = [app activeInterfaceOrientation];
        if (axs_dialmate_isLandscapeOrientation(active)) {
            return NO;
        }
    }
    id frontApp = [app respondsToSelector:@selector(_accessibilityFrontMostApplication)]
        ? [app _accessibilityFrontMostApplication] : nil;
    if (!frontApp) {
        return !axs_dialmate_isHomeScreenEditing();
    }
    NSString *frontBundleID = [frontApp respondsToSelector:@selector(bundleIdentifier)]
        ? [frontApp bundleIdentifier] : nil;
    if (!frontBundleID.length) {
        return YES;
    }
    Class sceneMgrCls = NSClassFromString(@"FBSceneManager");
    if (!sceneMgrCls || ![sceneMgrCls respondsToSelector:@selector(sharedInstance)]) {
        return YES;
    }
    id sceneMgr = [sceneMgrCls sharedInstance];
    id scenes = (sceneMgr && [sceneMgr respondsToSelector:@selector(scenes)]) ? [sceneMgr scenes] : nil;
    if (![scenes respondsToSelector:@selector(countByEnumeratingWithState:objects:count:)]) {
        return YES;
    }
    for (id scene in scenes) {
        if (![scene respondsToSelector:@selector(clientHandle)] ||
            ![scene respondsToSelector:@selector(settings)] ||
            ![scene respondsToSelector:@selector(clientSettings)]) {
            continue;
        }
        id settings = [scene settings];
        if ([settings respondsToSelector:@selector(isForeground)] && ![settings isForeground]) {
            continue;
        }
        id handle = [scene clientHandle];
        NSString *bid = [handle respondsToSelector:@selector(bundleIdentifier)] ? [handle bundleIdentifier] : nil;
        if (![bid isEqualToString:frontBundleID]) {
            continue;
        }
        if ([settings respondsToSelector:@selector(interfaceOrientation)] &&
            axs_dialmate_isLandscapeOrientation([settings interfaceOrientation])) {
            return NO;
        }
        id clientSettings = [scene clientSettings];
        if ([clientSettings respondsToSelector:@selector(statusBarHidden)] && [clientSettings statusBarHidden]) {
            return NO;
        }
        if ([clientSettings respondsToSelector:@selector(statusBarAlpha)] && [clientSettings statusBarAlpha] <= 0.05) {
            return NO;
        }
    }
    return YES;
}

static UIWindowScene *axs_dialmate_primaryWindowScene(void) {
    Class icCls = NSClassFromString(@"SBIconController");
    if (icCls && [icCls respondsToSelector:@selector(sharedInstance)]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id ic = [icCls performSelector:@selector(sharedInstance)];
        if (ic && [ic respondsToSelector:@selector(viewIfLoaded)]) {
            UIView *v = [ic performSelector:@selector(viewIfLoaded)];
            if ([v isKindOfClass:[UIView class]] && v.window.windowScene) {
                return v.window.windowScene;
            }
        }
#pragma clang diagnostic pop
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

@interface AxsDialMateBatteryGestureWindow : UIWindow
@property (nonatomic, copy) BOOL (^axs_dialmate_shouldInterceptTouch)(void);
@end

@implementation AxsDialMateBatteryGestureWindow
- (BOOL)_canBecomeKeyWindow {
    return NO;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01) return nil;
    if (self.axs_dialmate_shouldInterceptTouch && !self.axs_dialmate_shouldInterceptTouch()) {
        return nil;
    }
    return [super hitTest:point withEvent:event];
}
@end

@interface AxsDialMateStatusBarClock : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSHashTable<_UIStatusBar *> *statusBars;
@property (nonatomic, strong) NSHashTable<_UIStatusBarTimeItem *> *items;
@property (nonatomic, strong) NSHashTable<_UIStatusBarCellularItem *> *cellularItems;
@property (nonatomic, strong) NSHashTable<UIView *> *batteryViews;
@property (nonatomic) int powerNotifyToken;
@property (nonatomic) BOOL batteryBreathing;
@property (nonatomic) BOOL batteryBreathSyncedOnce;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) NSTimeInterval currentInterval;
@property (nonatomic, strong) AxsDialMateBatterySnapshot *cachedBattery;
@property (nonatomic) NSTimeInterval cachedBatteryAt;
@property (nonatomic, strong) AxsDialMateNetSpeedMonitor *netSpeed;
@property (nonatomic, copy) NSString *cachedSpeedText;
@property (nonatomic, copy) NSString *cachedBatteryText;
@property (nonatomic, strong) AxsDialMateCPUFrequency *cpuFrequency;
@property (nonatomic, copy) NSString *cpuFrequencyText;
@property (nonatomic) BOOL cpuFrequencySamplePending;
@property (nonatomic) int lockNotifyToken;
@property (nonatomic) int blankNotifyToken;
@property (nonatomic) BOOL isDeviceLocked;
@property (nonatomic) BOOL isScreenBlanked;
@property (nonatomic) BOOL didEnableLowPowerForLock;
@property (nonatomic, strong) AxsDialMateBatteryGestureWindow *batteryGestureWindow;
@property (nonatomic, strong) UIGestureRecognizer *batteryGestureRecognizer;
@property (nonatomic) NSInteger currentBatteryGestureType;
@property (nonatomic) CGSize lastBatteryGestureScreenSize;
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_registerStatusBar:(_UIStatusBar *)bar;
- (void)axs_dialmate_syncStatusBar:(_UIStatusBar *)bar;
- (void)axs_dialmate_registerItem:(_UIStatusBarTimeItem *)item;
- (void)axs_dialmate_applyToItem:(_UIStatusBarTimeItem *)item;
- (void)axs_dialmate_reapplyToStringView:(_UIStatusBarStringView *)view;
- (void)axs_dialmate_registerCellularItem:(_UIStatusBarCellularItem *)item;
- (void)axs_dialmate_applyToCellularItem:(_UIStatusBarCellularItem *)item;
- (void)axs_dialmate_registerBatteryView:(UIView *)view;
- (void)axs_dialmate_handleLockStateChanged:(BOOL)locked;
- (void)axs_dialmate_refreshAll;
@end

@implementation AxsDialMateStatusBarClock

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateStatusBarClock *clock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        clock = [[self alloc] init];
    });
    return clock;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _statusBars = [NSHashTable weakObjectsHashTable];
        _items = [NSHashTable weakObjectsHashTable];
        _cellularItems = [NSHashTable weakObjectsHashTable];
        _batteryViews = [NSHashTable weakObjectsHashTable];
        _netSpeed = [[AxsDialMateNetSpeedMonitor alloc] init];
        _lockNotifyToken = NOTIFY_TOKEN_INVALID;
        _blankNotifyToken = NOTIFY_TOKEN_INVALID;
        _powerNotifyToken = NOTIFY_TOKEN_INVALID;
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(axs_dialmate_preferencesChanged:)
                                                   name:AxsDialMatePreferencesChanged
                                                 object:nil];
        __weak AxsDialMateStatusBarClock *weakSelf = self;
        notify_register_dispatch("com.apple.system.powersources.source", &_powerNotifyToken,
                                 dispatch_get_main_queue(), ^(int token) {
            (void)token;
            AxsDialMateStatusBarClock *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.isScreenBlanked) return;
            NSDictionary *snapshot = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
            [strongSelf axs_dialmate_syncBatteryBreathWithSettings:snapshot forceUpdate:NO];
            // 电池图标样式偶发晚于电源事件，补一次单次短延迟确认，不做常驻轮询。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                AxsDialMateStatusBarClock *delayed = weakSelf;
                if (!delayed || delayed.isScreenBlanked) return;
                NSDictionary *snap = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
                [delayed axs_dialmate_syncBatteryBreathWithSettings:snap forceUpdate:NO];
            });
        });
        notify_register_dispatch("com.apple.springboard.lockstate", &_lockNotifyToken,
                                 dispatch_get_main_queue(), ^(int token) {
            uint64_t state = 0;
            if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
                [weakSelf axs_dialmate_handleLockStateChanged:(state != 0)];
            }
        });
        notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &_blankNotifyToken,
                                 dispatch_get_main_queue(), ^(int token) {
            uint64_t state = 0;
            if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
                [weakSelf axs_dialmate_handleScreenBlankedChanged:(state != 0)];
            }
        });
        if (_blankNotifyToken != NOTIFY_TOKEN_INVALID) {
            uint64_t blankState = 0;
            if (notify_get_state(_blankNotifyToken, &blankState) == NOTIFY_STATUS_OK) {
                _isScreenBlanked = (blankState != 0);
            }
        }
    }
    return self;
}

- (void)dealloc {
    [self.timer invalidate];
    if (self.powerNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(self.powerNotifyToken);
        self.powerNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    if (self.lockNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(self.lockNotifyToken);
        self.lockNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    if (self.blankNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(self.blankNotifyToken);
        self.blankNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)axs_dialmate_preferencesChanged:(NSNotification *)notification {
    for (_UIStatusBar *bar in self.statusBars.allObjects) {
        AxsDialMateStatusBarAttachments *att = axs_dialmate_attachmentsForBar(bar, NO);
        [att.timeView axs_dialmate_invalidateRenderCache];
    }
    [self axs_dialmate_refreshAll];
}

- (void)axs_dialmate_handleScreenBlankedChanged:(BOOL)blanked {
    if (self.isScreenBlanked == blanked) return;
    self.isScreenBlanked = blanked;
    if (blanked) {
        // 息屏期间暂停状态栏轮询定时器并清零网速基线，避免后台空转耗电与亮屏瞬间网速尖峰。
        [self.timer invalidate];
        self.timer = nil;
        self.currentInterval = 0;
        [self.netSpeed axs_dialmate_reset];
        [self axs_dialmate_updateCPUFrequency:nil];
        [self axs_dialmate_syncBatteryBreathWithSettings:nil forceUpdate:NO];
        [self axs_dialmate_syncBatteryDetailGestureWithSettings:nil];
        [AxsDialMateBatteryDetailPresenter.axs_dialmate_shared axs_dialmate_dismiss];
    } else {
        [self axs_dialmate_refreshAll];
    }
}

- (void)axs_dialmate_handleLockStateChanged:(BOOL)locked {
    self.isDeviceLocked = locked;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    for (_UIStatusBar *bar in self.statusBars.allObjects) {
        [self axs_dialmate_syncStatusBar:bar settings:settings];
    }

    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL autoLowPower = enabled && axs_dialmate_sbBool(settings, @"isLockAutoLowPower");
    if (locked) {
        if (!autoLowPower) return;
        _PMLowPowerMode *lpm = axs_dialmate_lowPowerController();
        if (lpm &&
            [lpm respondsToSelector:@selector(getPowerMode)] &&
            [lpm respondsToSelector:@selector(setPowerMode:fromSource:)]) {
            if ([lpm getPowerMode] == 0) {
                self.didEnableLowPowerForLock = YES;
                [lpm setPowerMode:1 fromSource:@"SpringBoard"];
            } else {
                self.didEnableLowPowerForLock = NO;
            }
        }
    } else if (self.didEnableLowPowerForLock) {
        self.didEnableLowPowerForLock = NO;
        _PMLowPowerMode *lpm = axs_dialmate_lowPowerController();
        if (lpm && [lpm respondsToSelector:@selector(setPowerMode:fromSource:)]) {
            [lpm setPowerMode:0 fromSource:@"SpringBoard"];
        }
    }
}

- (void)axs_dialmate_registerStatusBar:(_UIStatusBar *)bar {
    if (!bar) return;
    if (![self.statusBars containsObject:bar]) [self.statusBars addObject:bar];
    [self axs_dialmate_syncTimer];
}

- (void)axs_dialmate_registerItem:(_UIStatusBarTimeItem *)item {
    if (!item) return;
    if (![self.items containsObject:item]) [self.items addObject:item];
    _UIStatusBar *bar = axs_dialmate_statusBarForTimeItem(item);
    if (bar) {
        [self axs_dialmate_registerStatusBar:bar];
        AxsDialMateStatusBarAttachments *att = axs_dialmate_attachmentsForBar(bar, YES);
        att.timeItem = item;
    }
    [self axs_dialmate_syncTimer];
}

- (void)axs_dialmate_registerCellularItem:(_UIStatusBarCellularItem *)item {
    if (!item) return;
    if (![self.cellularItems containsObject:item]) [self.cellularItems addObject:item];
}

typedef NS_ENUM(NSInteger, AxsDialMateBatteryBreathLayerKind) {
    AxsDialMateBatteryBreathLayerView = 0,
    AxsDialMateBatteryBreathLayerFill = 1,
    AxsDialMateBatteryBreathLayerBody = 2,
};

static CALayer *axs_dialmate_batteryBreathTargetLayer(UIView *view, AxsDialMateBatteryBreathLayerKind *kindOut) {
    if (!view) {
        if (kindOut) *kindOut = AxsDialMateBatteryBreathLayerView;
        return nil;
    }
    if ([view respondsToSelector:@selector(fillLayer)]) {
        CALayer *fill = [(_UIBatteryView *)view fillLayer];
        if (fill && !fill.hidden && CGRectGetWidth(fill.bounds) > 1.0 && CGRectGetHeight(fill.bounds) > 1.0) {
            if (kindOut) *kindOut = AxsDialMateBatteryBreathLayerFill;
            return fill;
        }
    }
    if ([view respondsToSelector:@selector(bodyLayer)]) {
        CALayer *body = [(_UIBatteryView *)view bodyLayer];
        if (body && !body.hidden && CGRectGetWidth(body.bounds) > 1.0 && CGRectGetHeight(body.bounds) > 1.0) {
            if (kindOut) *kindOut = AxsDialMateBatteryBreathLayerBody;
            return body;
        }
    }
    if (kindOut) *kindOut = AxsDialMateBatteryBreathLayerView;
    return view.layer;
}

static void axs_dialmate_clearBatteryBreathOnLayer(CALayer *layer) {
    if (!layer) return;
    if ([layer animationForKey:AxsDialMateBatteryBreathAnimKey]) {
        [layer removeAnimationForKey:AxsDialMateBatteryBreathAnimKey];
    }
    if ([layer animationForKey:AxsDialMateBatteryBreathGlowKey]) {
        [layer removeAnimationForKey:AxsDialMateBatteryBreathGlowKey];
    }
    if (layer.shadowOpacity > 0.0f || layer.shadowRadius > 0.0 || layer.shadowColor != NULL || layer.shadowPath != NULL) {
        layer.shadowOpacity = 0.0f;
        layer.shadowRadius = 0.0;
        layer.shadowColor = NULL;
        layer.shadowPath = NULL;
    }
}

static void axs_dialmate_syncBatteryShadowPath(UIView *view) {
    if (!view || !view.layer) return;
    CGRect bounds = view.bounds;
    if (CGRectGetWidth(bounds) < 4.0 || CGRectGetHeight(bounds) < 4.0) return;
    NSValue *prev = objc_getAssociatedObject(view, &axs_dialmate_batteryShadowBoundsKey);
    if (prev && CGRectEqualToRect(prev.CGRectValue, bounds) && view.layer.shadowPath != NULL) {
        return;
    }
    // 显式指定圆角矩形 shadowPath，避免 Core Animation 每帧离屏光栅化整棵电池子视图树。
    CGFloat radius = MIN(4.0, CGRectGetHeight(bounds) * 0.35);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius];
    view.layer.shadowPath = path.CGPath;
    objc_setAssociatedObject(view, &axs_dialmate_batteryShadowBoundsKey,
                             [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)axs_dialmate_applyBreathToView:(UIView *)view enabled:(BOOL)breath {
    if (!view || !view.layer) return;
    AxsDialMateBatteryBreathLayerKind kind = AxsDialMateBatteryBreathLayerView;
    CALayer *targetLayer = axs_dialmate_batteryBreathTargetLayer(view, &kind);
    if (!targetLayer) return;

    // 清理可能挂在旧层上的透明度动画（例如 layoutSubviews 前落在 view.layer、布局后迁移到 fillLayer/bodyLayer）。
    CALayer *fillLayer = [view respondsToSelector:@selector(fillLayer)] ? [(_UIBatteryView *)view fillLayer] : nil;
    CALayer *bodyLayer = [view respondsToSelector:@selector(bodyLayer)] ? [(_UIBatteryView *)view bodyLayer] : nil;
    if (targetLayer != view.layer && [view.layer animationForKey:AxsDialMateBatteryBreathAnimKey]) {
        [view.layer removeAnimationForKey:AxsDialMateBatteryBreathAnimKey];
    }
    if (fillLayer && targetLayer != fillLayer && [fillLayer animationForKey:AxsDialMateBatteryBreathAnimKey]) {
        [fillLayer removeAnimationForKey:AxsDialMateBatteryBreathAnimKey];
    }
    if (bodyLayer && targetLayer != bodyLayer && [bodyLayer animationForKey:AxsDialMateBatteryBreathAnimKey]) {
        [bodyLayer removeAnimationForKey:AxsDialMateBatteryBreathAnimKey];
    }

    BOOL hasAnim = ([targetLayer animationForKey:AxsDialMateBatteryBreathAnimKey] != nil);
    if (breath) {
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        UIColor *glowColor = axs_dialmate_batteryBreathCustomColor(settings) ?: [UIColor systemGreenColor];

        view.clipsToBounds = NO;
        view.layer.masksToBounds = NO;
        view.layer.shadowColor = glowColor.CGColor;
        view.layer.shadowOffset = CGSizeZero;
        view.layer.shadowRadius = 2.8;
        axs_dialmate_syncBatteryShadowPath(view);

        NSArray<NSNumber *> *keyTimes = @[@(0.0), @(0.14), @(0.32), @(0.44), @(0.50), @(0.56), @(0.68), @(0.86), @(1.0)];
        if (!hasAnim) {
            CAKeyframeAnimation *opacityAnim = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
            if (kind == AxsDialMateBatteryBreathLayerFill) {
                opacityAnim.values = @[@(1.0), @(0.90), @(0.48), @(0.16), @(0.08), @(0.16), @(0.48), @(0.90), @(1.0)];
            } else if (kind == AxsDialMateBatteryBreathLayerBody) {
                opacityAnim.values = @[@(1.0), @(0.92), @(0.58), @(0.30), @(0.22), @(0.30), @(0.58), @(0.92), @(1.0)];
            } else {
                opacityAnim.values = @[@(1.0), @(0.92), @(0.64), @(0.44), @(0.38), @(0.44), @(0.64), @(0.92), @(1.0)];
            }
            opacityAnim.keyTimes = keyTimes;
            opacityAnim.duration = 2.6;
            opacityAnim.repeatCount = HUGE_VALF;
            opacityAnim.calculationMode = kCAAnimationCubic;
            opacityAnim.removedOnCompletion = NO;
            if (@available(iOS 15.0, *)) {
                opacityAnim.preferredFrameRateRange = CAFrameRateRangeMake(20.0f, 30.0f, 30.0f);
            }
            [targetLayer addAnimation:opacityAnim forKey:AxsDialMateBatteryBreathAnimKey];
        }

        if (![view.layer animationForKey:AxsDialMateBatteryBreathGlowKey]) {
            CAKeyframeAnimation *glowAnim = [CAKeyframeAnimation animationWithKeyPath:@"shadowOpacity"];
            glowAnim.values = @[@(0.55), @(0.44), @(0.18), @(0.03), @(0.0), @(0.03), @(0.18), @(0.44), @(0.55)];
            glowAnim.keyTimes = keyTimes;
            glowAnim.duration = 2.6;
            glowAnim.repeatCount = HUGE_VALF;
            glowAnim.calculationMode = kCAAnimationCubic;
            glowAnim.removedOnCompletion = NO;
            if (@available(iOS 15.0, *)) {
                glowAnim.preferredFrameRateRange = CAFrameRateRangeMake(20.0f, 30.0f, 30.0f);
            }
            [view.layer addAnimation:glowAnim forKey:AxsDialMateBatteryBreathGlowKey];
        }
    } else {
        BOOL hadAny = hasAnim ||
                      ([view.layer animationForKey:AxsDialMateBatteryBreathAnimKey] != nil) ||
                      ([view.layer animationForKey:AxsDialMateBatteryBreathGlowKey] != nil) ||
                      (fillLayer && [fillLayer animationForKey:AxsDialMateBatteryBreathAnimKey] != nil) ||
                      (bodyLayer && [bodyLayer animationForKey:AxsDialMateBatteryBreathAnimKey] != nil);
        if (!hadAny && view.layer.shadowPath == NULL) return;
        axs_dialmate_clearBatteryBreathOnLayer(targetLayer);
        axs_dialmate_clearBatteryBreathOnLayer(view.layer);
        if (fillLayer) axs_dialmate_clearBatteryBreathOnLayer(fillLayer);
        if (bodyLayer) axs_dialmate_clearBatteryBreathOnLayer(bodyLayer);
        objc_setAssociatedObject(view, &axs_dialmate_batteryShadowBoundsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([view respondsToSelector:@selector(_updateFillColor)]) {
        [(_UIBatteryView *)view _updateFillColor];
    }
    if ([view respondsToSelector:@selector(_updateBatteryFillColor)]) {
        [(_UIBatteryView *)view _updateBatteryFillColor];
    }
}

- (void)axs_dialmate_syncBatteryBreathWithSettings:(NSDictionary *)settings forceUpdate:(BOOL)forceUpdate {
    BOOL shouldMonitor = !self.isScreenBlanked && self.batteryViews.count > 0 &&
                         axs_dialmate_sbBool(settings, @"enabled") &&
                         axs_dialmate_sbBool(settings, @"isBatteryBreath");
    BOOL breathing = shouldMonitor ? axs_dialmate_readBatteryCharging() : NO;
    self.batteryBreathSyncedOnce = shouldMonitor;

    if (!forceUpdate && self.batteryBreathing == breathing) return;
    self.batteryBreathing = breathing;
    for (UIView *view in self.batteryViews.allObjects) {
        [self axs_dialmate_applyBreathToView:view enabled:breathing];
    }
}

- (BOOL)axs_dialmate_hasVisibleSpringBoardBatteryView {
    NSArray<UIView *> *views = self.batteryViews.allObjects;
    if (!views.count) return YES;
    for (UIView *batView in views) {
        if (axs_dialmate_isViewEffectivelyVisible(batView)) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)axs_dialmate_shouldInterceptBatteryGestureTouch {
    if (self.isScreenBlanked) return NO;
    if (!axs_dialmate_shouldAllowBatteryDetailGesture()) return NO;
    UIApplication *app = UIApplication.sharedApplication;
    id frontApp = [app respondsToSelector:@selector(_accessibilityFrontMostApplication)]
        ? [app _accessibilityFrontMostApplication] : nil;
    if (!frontApp && ![self axs_dialmate_hasVisibleSpringBoardBatteryView]) {
        return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    (void)touch;
    return [self axs_dialmate_shouldInterceptBatteryGestureTouch];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return YES;
}

- (void)axs_dialmate_teardownBatteryGestureWindow {
    if (self.batteryGestureRecognizer && self.batteryGestureWindow.rootViewController.view) {
        [self.batteryGestureWindow.rootViewController.view removeGestureRecognizer:self.batteryGestureRecognizer];
    }
    self.batteryGestureRecognizer = nil;
    self.currentBatteryGestureType = 0;
    self.lastBatteryGestureScreenSize = CGSizeZero;
    if (self.batteryGestureWindow) {
        self.batteryGestureWindow.hidden = YES;
        self.batteryGestureWindow.rootViewController = nil;
        self.batteryGestureWindow = nil;
    }
}

- (void)axs_dialmate_syncBatteryDetailGestureWithSettings:(NSDictionary *)settings {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_syncBatteryDetailGestureWithSettings:settings]; });
        return;
    }
    BOOL featureOn = axs_dialmate_sbBool(settings, @"enabled") &&
                     axs_dialmate_sbBool(settings, @"isShowBtdetails");
    if (!featureOn) {
        // 开关关闭时彻底释放热区窗口与手势对象，不留常驻窗口。
        [self axs_dialmate_teardownBatteryGestureWindow];
        return;
    }
    if (self.isScreenBlanked || !axs_dialmate_shouldAllowBatteryDetailGesture()) {
        if (self.batteryGestureWindow) {
            self.batteryGestureWindow.hidden = YES;
        }
        return;
    }

    id typeObj = settings[@"btShowGestureType"];
    NSInteger gestureType = [typeObj isKindOfClass:[NSNumber class]] ? [typeObj integerValue] : 3;
    if (gestureType < 1 || gestureType > 3) gestureType = 3;

    UIWindowScene *activeScene = axs_dialmate_primaryWindowScene();

    if (!self.batteryGestureWindow) {
        AxsDialMateBatteryGestureWindow *win = activeScene
            ? [[AxsDialMateBatteryGestureWindow alloc] initWithWindowScene:activeScene]
            : [[AxsDialMateBatteryGestureWindow alloc] initWithFrame:CGRectZero];
        win.windowLevel = UIWindowLevelStatusBar + 5.0;
        win.backgroundColor = UIColor.clearColor;
        win.userInteractionEnabled = YES;
        win.clipsToBounds = NO;
        __weak AxsDialMateStatusBarClock *weakSelf = self;
        win.axs_dialmate_shouldInterceptTouch = ^BOOL {
            AxsDialMateStatusBarClock *strongSelf = weakSelf;
            return strongSelf ? [strongSelf axs_dialmate_shouldInterceptBatteryGestureTouch] : NO;
        };
        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = UIColor.clearColor;
        vc.view.userInteractionEnabled = YES;
        vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        win.rootViewController = vc;
        self.batteryGestureWindow = win;
    } else if (activeScene && self.batteryGestureWindow.windowScene != activeScene) {
        self.batteryGestureWindow.windowScene = activeScene;
    }

    CGRect screenBounds = UIScreen.mainScreen.bounds;
    CGFloat screenW = CGRectGetWidth(screenBounds);
    CGFloat screenH = CGRectGetHeight(screenBounds);
    self.lastBatteryGestureScreenSize = screenBounds.size;
    // 仅覆盖竖屏右上角电池图标热区，横屏自动隐藏避免误触游戏/视频控件。
    if (screenW > screenH) {
        self.batteryGestureWindow.hidden = YES;
        return;
    }

    CGRect targetFrame = CGRectMake(MAX(0.0, screenW - 84.0), 0.0, 84.0, 44.0);
    // 优先取 UIStatusBarWindow 内真实状态栏电池图标坐标，避免动画池窗口偏左。
    UIView *preferredBat = nil;
    for (UIView *batView in self.batteryViews.allObjects) {
        if (!batView.window || batView.hidden) continue;
        if ([NSStringFromClass(batView.window.class) isEqualToString:@"UIStatusBarWindow"]) {
            preferredBat = batView;
            break;
        }
        if (!preferredBat) preferredBat = batView;
    }
    if (preferredBat) {
        CGRect converted = [preferredBat convertRect:preferredBat.bounds toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
        if (CGRectGetWidth(converted) >= 12.0 && CGRectGetHeight(converted) >= 6.0 &&
            CGRectGetMidX(converted) > screenW * 0.7 && CGRectGetMidY(converted) < 72.0) {
            CGFloat padX = 14.0;
            CGFloat x = MAX(0.0, CGRectGetMinX(converted) - padX);
            CGFloat right = screenW;
            CGFloat bottom = MIN(48.0, MAX(36.0, CGRectGetMaxY(converted) + 8.0));
            targetFrame = CGRectMake(x, 0.0, MAX(56.0, right - x), bottom);
        }
    }

    if (!CGRectEqualToRect(self.batteryGestureWindow.frame, targetFrame)) {
        self.batteryGestureWindow.frame = targetFrame;
    }
    UIView *host = self.batteryGestureWindow.rootViewController.view;
    if (!CGRectEqualToRect(host.frame, self.batteryGestureWindow.bounds)) {
        host.frame = self.batteryGestureWindow.bounds;
    }

    if (!self.batteryGestureRecognizer || self.currentBatteryGestureType != gestureType) {
        if (self.batteryGestureRecognizer) {
            [host removeGestureRecognizer:self.batteryGestureRecognizer];
            self.batteryGestureRecognizer = nil;
        }
        self.currentBatteryGestureType = gestureType;
        UIGestureRecognizer *gr = nil;
        if (gestureType == 1) {
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleBatteryDetailGesture:)];
            tap.numberOfTapsRequired = 1;
            gr = tap;
        } else if (gestureType == 2) {
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleBatteryDetailGesture:)];
            lp.minimumPressDuration = 0.45;
            gr = lp;
        } else {
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleBatteryDetailGesture:)];
            tap.numberOfTapsRequired = 3;
            gr = tap;
        }
        gr.cancelsTouchesInView = NO;
        gr.delaysTouchesBegan = NO;
        gr.delaysTouchesEnded = NO;
        gr.delegate = self;
        [host addGestureRecognizer:gr];
        self.batteryGestureRecognizer = gr;
    }

    if (self.batteryGestureWindow.hidden) {
        self.batteryGestureWindow.hidden = NO;
    }
}

- (void)axs_dialmate_handleBatteryDetailGesture:(UIGestureRecognizer *)gesture {
    BOOL shouldFire = NO;
    if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]]) {
        shouldFire = (gesture.state == UIGestureRecognizerStateBegan);
    } else {
        shouldFire = (gesture.state == UIGestureRecognizerStateEnded);
    }
    if (!shouldFire) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    if (!axs_dialmate_sbBool(settings, @"enabled") ||
        !axs_dialmate_sbBool(settings, @"isShowBtdetails") ||
        !axs_dialmate_shouldAllowBatteryDetailGesture()) {
        return;
    }
    id styleObj = settings[@"ShowBtWinStyle"];
    NSInteger style = [styleObj isKindOfClass:[NSNumber class]] ? [styleObj integerValue] : 3;
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    [AxsDialMateBatteryDetailPresenter.axs_dialmate_shared axs_dialmate_toggleWithStyle:style];
}

- (void)axs_dialmate_registerBatteryView:(UIView *)view {
    if (!view) return;
    if (![self.batteryViews containsObject:view]) [self.batteryViews addObject:view];
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    if (!self.batteryBreathSyncedOnce && !self.isScreenBlanked) {
        [self axs_dialmate_syncBatteryBreathWithSettings:settings forceUpdate:NO];
    }
    CALayer *breathLayer = axs_dialmate_batteryBreathTargetLayer(view, NULL);
    BOOL hasAnimation = (breathLayer && [breathLayer animationForKey:AxsDialMateBatteryBreathAnimKey] != nil) &&
                        ([view.layer animationForKey:AxsDialMateBatteryBreathGlowKey] != nil);
    if (hasAnimation != self.batteryBreathing) {
        [self axs_dialmate_applyBreathToView:view enabled:self.batteryBreathing];
    }

    // 电池详情手势未开启且无热区窗口时直接短路，避免状态栏更新高频查询 FBSceneManager。
    BOOL gestureFeatureOn = axs_dialmate_sbBool(settings, @"enabled") &&
                            axs_dialmate_sbBool(settings, @"isShowBtdetails");
    if (!gestureFeatureOn) {
        if (self.batteryGestureWindow) {
            [self axs_dialmate_teardownBatteryGestureWindow];
        }
        return;
    }
    if (self.isScreenBlanked || !axs_dialmate_shouldAllowBatteryDetailGesture()) {
        if (self.batteryGestureWindow && !self.batteryGestureWindow.hidden) {
            self.batteryGestureWindow.hidden = YES;
        }
        return;
    }
    // 热区窗口已就绪且屏幕尺寸未变时直接短路，避免状态栏高频刷新重复遍历电池视图。
    CGSize screenSize = UIScreen.mainScreen.bounds.size;
    if (self.batteryGestureWindow && !self.batteryGestureWindow.hidden &&
        CGSizeEqualToSize(self.lastBatteryGestureScreenSize, screenSize)) {
        return;
    }
    [self axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
}

- (BOOL)axs_dialmate_needsBatteryInfo:(NSDictionary *)settings {
    if (axs_dialmate_sbBool(settings, @"isShowBTDL") ||
        axs_dialmate_sbBool(settings, @"isShowWats") ||
        axs_dialmate_sbBool(settings, @"isShowBTDW")) return YES;
    if (axs_dialmate_sbBool(settings, @"isShowTimeText") &&
        axs_dialmate_formatNeedsBattery(axs_dialmate_resolveTimeFormat(settings))) return YES;
    return NO;
}

- (NSTimeInterval)axs_dialmate_desiredIntervalForSettings:(NSDictionary *)settings {
    if (!axs_dialmate_sbBool(settings, @"enabled")) return 0;
    BOOL showTime = axs_dialmate_sbBool(settings, @"isShowTimeText");
    BOOL showSpeed = axs_dialmate_sbBool(settings, @"isStateSpeed");
    BOOL showBattery = [self axs_dialmate_needsBatteryInfo:settings];
    BOOL showCPU = axs_dialmate_sbBool(settings, @"isShowCPUFrequency");
    if (!showTime && !showSpeed && !showBattery && !showCPU) return 0;
    if (showTime && axs_dialmate_formatNeedsSeconds(axs_dialmate_resolveTimeFormat(settings))) return 1.0;
    if (showSpeed || showCPU) return 1.5;
    if (showBattery) return 3.0;
    return 15.0;
}

- (void)axs_dialmate_syncTimer {
    if (self.isScreenBlanked) {
        if (self.timer) {
            [self.timer invalidate];
            self.timer = nil;
            self.currentInterval = 0;
        }
        return;
    }
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    BOOL hasWork = self.statusBars.count > 0 || self.items.count > 0 ||
                   axs_dialmate_sbBool(settings, @"isStateSpeed") ||
                   [self axs_dialmate_needsBatteryInfo:settings];
    NSTimeInterval desired = hasWork ? [self axs_dialmate_desiredIntervalForSettings:settings] : 0;
    if (desired <= 0) {
        [self.timer invalidate];
        self.timer = nil;
        self.currentInterval = 0;
        [self.netSpeed axs_dialmate_reset];
        return;
    }
    if (self.timer && fabs(self.currentInterval - desired) < 0.01) return;
    [self.timer invalidate];
    self.currentInterval = desired;
    __weak AxsDialMateStatusBarClock *weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:desired repeats:YES block:^(NSTimer *timer) {
        [weakSelf axs_dialmate_tickRefresh];
    }];
    self.timer.tolerance = (desired >= 1.5) ? (desired * 0.15) : (desired * 0.1);
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
}

- (AxsDialMateBatterySnapshot *)axs_dialmate_batteryForSettings:(NSDictionary *)settings {
    if (![self axs_dialmate_needsBatteryInfo:settings]) return nil;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!self.cachedBattery || (now - self.cachedBatteryAt) >= 2.5) {
        self.cachedBattery = axs_dialmate_readBatterySnapshot();
        self.cachedBatteryAt = now;
    }
    return self.cachedBattery;
}

- (_UIStatusBarTimeItem *)axs_dialmate_timeItemForBar:(_UIStatusBar *)bar
                                         attachments:(AxsDialMateStatusBarAttachments *)att {
    if (att.timeItem) return att.timeItem;
    Class timeItemCls = NSClassFromString(@"_UIStatusBarTimeItem");
    if (!timeItemCls) return nil;
    @try {
        NSDictionary *dict = [bar respondsToSelector:@selector(items)] ? bar.items : [bar valueForKey:@"_items"];
        if ([dict isKindOfClass:[NSDictionary class]]) {
            for (id obj in dict.allValues) {
                if ([obj isKindOfClass:timeItemCls]) {
                    att.timeItem = (_UIStatusBarTimeItem *)obj;
                    return att.timeItem;
                }
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return nil;
}

- (UIColor *)axs_dialmate_resolveColorForBar:(_UIStatusBar *)bar
                              nativeTimeView:(UILabel *)nativeTimeView
                                 attachments:(AxsDialMateStatusBarAttachments *)att {
    // 1. 显式 foregroundColor（如桌面壁纸 Legibility 或 App 自定义前景色）。
    if ([bar respondsToSelector:@selector(foregroundColor)]) {
        UIColor *fgColor = axs_dialmate_resolveConcreteColor(bar.foregroundColor, bar.traitCollection);
        if (fgColor) {
            att.lastResolvedColor = fgColor;
            return fgColor;
        }
    }
    // 2. 当前 _UIStatusBar 内原生时间标签的真实渲染色（包含分区域 partStyle）。
    UIColor *nativeColor = axs_dialmate_concreteColorForView(nativeTimeView);
    if (nativeColor) {
        att.lastResolvedColor = nativeColor;
        return nativeColor;
    }
    // 3. 当前 _UIStatusBar 的 styleAttributes.textColor（覆盖控制中心/锁屏等无时间视图的状态栏）。
    if ([bar respondsToSelector:@selector(styleAttributes)]) {
        _UIStatusBarStyleAttributes *sa = bar.styleAttributes;
        if (sa && [sa respondsToSelector:@selector(textColor)]) {
            UIColor *saColor = axs_dialmate_resolveConcreteColor(sa.textColor, bar.traitCollection);
            if (saColor) {
                att.lastResolvedColor = saColor;
                return saColor;
            }
        }
    }
    // 4. 兜底按 _UIStatusBar.style（1 = 浅色内容白字，2 = 深色内容黑字，0 = 跟随系统浅/深色）。
    if ([bar respondsToSelector:@selector(style)]) {
        NSInteger style = bar.style;
        UIColor *styleColor = nil;
        if (style == 1) {
            styleColor = UIColor.whiteColor;
        } else if (style == 2) {
            styleColor = UIColor.blackColor;
        } else {
            UIUserInterfaceStyle uiStyle = bar.traitCollection.userInterfaceStyle;
            if (uiStyle == UIUserInterfaceStyleUnspecified) {
                uiStyle = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
            }
            styleColor = (uiStyle == UIUserInterfaceStyleDark) ? UIColor.whiteColor : UIColor.blackColor;
        }
        att.lastResolvedColor = styleColor;
        return styleColor;
    }
    if (att.lastResolvedColor) return att.lastResolvedColor;
    return (UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark)
        ? UIColor.whiteColor : UIColor.blackColor;
}

- (void)axs_dialmate_positionLabel:(UILabel *)label
                              text:(NSString *)text
                             color:(UIColor *)color
                                 x:(double)x
                                 y:(double)y
                       containerW:(CGFloat)containerW {
    if (!label) return;
    if (!text.length) {
        if (!label.hidden) label.hidden = YES;
        return;
    }
    if (color && ![label.textColor isEqual:color]) {
        label.textColor = color;
    }
    BOOL multiLine = ([text rangeOfString:@"\n"].location != NSNotFound);
    NSInteger desiredLines = multiLine ? 0 : 1;
    if (label.numberOfLines != desiredLines) {
        label.numberOfLines = desiredLines;
    }
    NSTextAlignment desiredAlign = (x > containerW * 0.45) ? NSTextAlignmentRight : NSTextAlignmentLeft;
    if (label.textAlignment != desiredAlign) {
        label.textAlignment = desiredAlign;
    }
    if (![label.text isEqualToString:text]) {
        label.text = text;
    }
    CGSize fit = [label sizeThatFits:CGSizeMake(MAX(60.0, containerW - 16.0), 60.0)];
    CGFloat w = ceil(fit.width) + 2.0;
    CGFloat h = MAX(12.0, ceil(fit.height));
    CGFloat rightMargin = 8.0;
    CGFloat maxX = MAX(0.0, containerW - w - rightMargin);
    CGFloat clampedX = fmax(0.0, fmin(maxX, x));
    CGFloat clampedY = fmax(0.0, fmin(80.0, y));
    CGRect targetFrame = CGRectMake(clampedX, clampedY, w, h);
    if (!CGRectEqualToRect(label.frame, targetFrame)) {
        label.frame = targetFrame;
    }
    if (label.hidden) label.hidden = NO;
}

- (void)axs_dialmate_syncStatusBar:(_UIStatusBar *)bar {
    if (!bar) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    [self axs_dialmate_syncStatusBar:bar settings:settings];
}

- (void)axs_dialmate_updateCPUFrequency:(NSDictionary *)settings {
    if (self.isScreenBlanked || !axs_dialmate_sbBool(settings, @"enabled") ||
        !axs_dialmate_sbBool(settings, @"isShowCPUFrequency")) {
        self.cpuFrequency = nil;
        self.cpuFrequencyText = nil;
        return;
    }
    if (self.cpuFrequencySamplePending || !self.statusBars.count) return;
    if (!self.cpuFrequency) self.cpuFrequency = [[AxsDialMateCPUFrequency alloc] init];
    AxsDialMateCPUFrequency *sampler = self.cpuFrequency;
    self.cpuFrequencySamplePending = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSInteger frequency = [sampler axs_dialmate_sampleMHz];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cpuFrequencySamplePending = NO;
            if (self.cpuFrequency != sampler) return;
            NSString *nextText = frequency > 0 ? [NSString stringWithFormat:@"%ld MHz", (long)frequency] : @"CPU —";
            if ([self.cpuFrequencyText isEqualToString:nextText]) return;
            self.cpuFrequencyText = nextText;
            NSDictionary *latestSettings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
            for (_UIStatusBar *bar in self.statusBars.allObjects) {
                if (bar.window) [self axs_dialmate_syncStatusBar:bar settings:latestSettings];
            }
        });
    });
}

- (void)axs_dialmate_syncStatusBar:(_UIStatusBar *)bar settings:(NSDictionary *)settings {
    if (!bar || !NSThread.isMainThread) return;
    [self axs_dialmate_registerStatusBar:bar];

    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL showTimeOverlay = enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                           axs_dialmate_sbBoolDefault(settings, @"isTimeStandaloneModule", YES);
    BOOL showSpeed = enabled && axs_dialmate_sbBool(settings, @"isStateSpeed");
    BOOL showCPU = enabled && axs_dialmate_sbBool(settings, @"isShowCPUFrequency");
    BOOL showBatteryOverlay = enabled && (axs_dialmate_sbBool(settings, @"isShowBTDL") ||
                                          axs_dialmate_sbBool(settings, @"isShowWats") ||
                                          axs_dialmate_sbBool(settings, @"isShowBTDW"));

    BOOL showOverlay = showTimeOverlay || showSpeed || showBatteryOverlay || showCPU;
    AxsDialMateStatusBarAttachments *att = axs_dialmate_attachmentsForBar(bar, showOverlay);
    if (!att) return;
    if (att.isSyncing) return;
    att.isSyncing = YES;

    UIView *fg = showOverlay && [bar respondsToSelector:@selector(foregroundView)] ? bar.foregroundView : nil;
    if (!fg || !axs_dialmate_isPortraitFullWidthForeground(fg)) {
        att.timeView.hidden = YES;
        att.speedLabel.hidden = YES;
        att.batteryInfoLabel.hidden = YES;
        att.cpuFrequencyLabel.hidden = YES;
        for (UILabel *label in att.batteryMetricLabels.allValues) label.hidden = YES;
        att.isSyncing = NO;
        return;
    }

    if (bar.clipsToBounds) bar.clipsToBounds = NO;
    if (fg.clipsToBounds) fg.clipsToBounds = NO;

    // 找出属于当前 _UIStatusBar 的原生时间视图与胶囊视图。
    _UIStatusBarTimeItem *timeItem = [self axs_dialmate_timeItemForBar:bar attachments:att];
    _UIStatusBarStringView *pillView = axs_dialmate_existingTimeView(timeItem, @"_pillTimeView");
    BOOL pillVisible = (pillView != nil && axs_dialmate_isNativeTimeViewActiveInForeground(pillView, fg));

    _UIStatusBarStringView *nativeTimeView = nil;
    _UIStatusBarStringView *shortView = axs_dialmate_existingTimeView(timeItem, @"_shortTimeView");
    _UIStatusBarStringView *fullTimeView = axs_dialmate_existingTimeView(timeItem, @"_timeView");
    if (shortView && axs_dialmate_isNativeTimeViewActiveInForeground(shortView, fg)) {
        nativeTimeView = shortView;
    } else if (fullTimeView && axs_dialmate_isNativeTimeViewActiveInForeground(fullTimeView, fg)) {
        nativeTimeView = fullTimeView;
    }

    UIColor *statusBarColor = [self axs_dialmate_resolveColorForBar:bar nativeTimeView:nativeTimeView attachments:att];
    CGFloat fgW = CGRectGetWidth(fg.bounds);

    // 1. 独立时间模块（直接挂载到 foregroundView，随原生状态栏同帧淡入淡出、打开文件夹自动隐藏）
    //    出现胶囊或返回上一应用面包屑时让位原生；出现定位箭头等小图标时自动避让 + 等比缩排（>=0.78x），
    //    仍放不下时自动降级单行 HH:mm 或回退原生，避免重叠压字。
    AxsDialMateLeadingLayout leadingLayout = (showTimeOverlay && !pillVisible)
        ? axs_dialmate_inspectLeadingConflicts(bar, fg, nativeTimeView, att.timeView)
        : (AxsDialMateLeadingLayout){NO, NO, 6.0, fmax(6.0, fgW * 0.30)};
    BOOL lockShow = axs_dialmate_sbBool(settings, @"isLockScreenShowTime");
    BOOL shouldDisplayTime = showTimeOverlay && !pillVisible && !leadingLayout.hasBreadcrumb &&
                             !(self.isDeviceLocked && !lockShow) &&
                             (nativeTimeView != nil);
    if (shouldDisplayTime) {
        if (!objc_getAssociatedObject(nativeTimeView, &axs_dialmate_hiddenByStandaloneKey)) {
            [self axs_dialmate_applyRichTime:settings battery:nil toView:nativeTimeView isPill:NO];
        }
        if (!att.timeView) {
            att.timeView = [[AxsDialMateStatusBarTimeView alloc] initWithFrame:CGRectZero];
        }
        if (att.timeView.superview != fg) {
            [fg addSubview:att.timeView];
        }
        AxsDialMateBatterySnapshot *battery = axs_dialmate_formatNeedsBattery(axs_dialmate_resolveTimeFormat(settings))
            ? [self axs_dialmate_batteryForSettings:settings] : nil;
        CGSize sz = [att.timeView axs_dialmate_updateWithSettings:settings battery:battery
                                                       textColor:statusBarColor compactMode:NO];
        CGFloat scale = 1.0;
        BOOL yieldToNative = NO;

        double offsetX = axs_dialmate_clampedDouble(settings, @"timeOffsetX", 0.0, -60.0, 120.0);
        double offsetY = axs_dialmate_clampedDouble(settings, @"timeOffsetY", 0.0, -20.0, 40.0);
        CGRect rectInFg = [nativeTimeView convertRect:nativeTimeView.bounds toView:fg];
        BOOL validRect = (CGRectGetWidth(rectInFg) > 1.0 && CGRectGetHeight(rectInFg) > 1.0 &&
                          CGRectGetMidX(rectInFg) > 8.0 && CGRectGetMidY(rectInFg) > 4.0 &&
                          CGRectGetMidY(rectInFg) < 60.0);
        CGFloat centerX = validRect ? CGRectGetMidX(rectInFg) : 52.0;
        CGFloat centerY = validRect ? CGRectGetMidY(rectInFg) : 23.0;

        if (sz.width >= 1.0 && sz.height >= 1.0 && leadingLayout.hasSideIndicator) {
            CGFloat availW = fmax(0.0, leadingLayout.safeMaxX - leadingLayout.safeMinX);
            if (sz.width <= availW) {
                scale = 1.0;
            } else if (availW >= 18.0 && (availW / sz.width) >= 0.78) {
                scale = availW / sz.width;
            } else {
                // 第 3 级：缩排至 0.78x 仍放不下，自动降级为紧凑单行 HH:mm。
                sz = [att.timeView axs_dialmate_updateWithSettings:settings battery:nil
                                                         textColor:statusBarColor compactMode:YES];
                if (sz.width >= 1.0 && sz.width <= availW) {
                    scale = 1.0;
                } else if (availW >= 26.0 && sz.width >= 1.0 && (availW / sz.width) >= 0.75) {
                    scale = availW / sz.width;
                } else {
                    yieldToNative = YES;
                }
            }
        }

        if (!yieldToNative && sz.width >= 1.0 && sz.height >= 1.0) {
            CGFloat effW = sz.width * scale;
            CGFloat effH = sz.height * scale;
            CGFloat x;
            CGFloat y = centerY - effH * 0.5 + offsetY;
            if (leadingLayout.hasSideIndicator) {
                CGFloat minX = leadingLayout.safeMinX;
                CGFloat maxX = fmax(minX, leadingLayout.safeMaxX - effW);
                // 优先保持靠近原生时间中心，必要时贴靠安全右边界以避开定位箭头且不挤进屏幕圆角。
                x = fmax(minX, fmin(maxX, centerX - effW * 0.5 + offsetX));
            } else {
                x = centerX - effW * 0.5 + offsetX;
                x = fmax(6.0, fmin(MAX(6.0, fgW - effW - 6.0), x));
            }
            CGFloat clampedY = fmax(1.0, fmin(60.0, y));
            CGPoint targetCenter = CGPointMake(x + effW * 0.5, clampedY + effH * 0.5);
            CGRect targetBounds = CGRectMake(0, 0, sz.width, sz.height);
            CGAffineTransform targetTransform = (fabs(scale - 1.0) < 0.005)
                ? CGAffineTransformIdentity : CGAffineTransformMakeScale(scale, scale);

            if (!CGAffineTransformEqualToTransform(att.timeView.transform, targetTransform)) {
                att.timeView.transform = targetTransform;
            }
            if (!CGRectEqualToRect(att.timeView.bounds, targetBounds)) {
                att.timeView.bounds = targetBounds;
            }
            if (!CGPointEqualToPoint(att.timeView.center, targetCenter)) {
                att.timeView.center = targetCenter;
            }
            if (att.timeView.hidden) att.timeView.hidden = NO;
            if (!leadingLayout.hasSideIndicator && fg.subviews.lastObject != att.timeView) {
                [fg bringSubviewToFront:att.timeView];
            }
        } else {
            att.timeView.hidden = YES;
            att.timeView.transform = CGAffineTransformIdentity;
            if (yieldToNative) {
                axs_dialmate_restoreStandaloneAlphaIfNeeded(nativeTimeView);
            }
        }
    } else {
        if (att.timeView) {
            att.timeView.hidden = YES;
            att.timeView.transform = CGAffineTransformIdentity;
        }
        if ((pillVisible || leadingLayout.hasBreadcrumb) && nativeTimeView) {
            axs_dialmate_restoreStandaloneAlphaIfNeeded(nativeTimeView);
        }
    }

    // 2. 网速模块（直接挂载到 foregroundView，新创建的状态栏立即使用缓存文本避免闪烁）
    if (showSpeed) {
        if (!att.speedLabel) {
            att.speedLabel = axs_dialmate_makeForegroundLabel();
        }
        if (att.speedLabel.superview != fg) {
            [fg addSubview:att.speedLabel];
        }
        double speedFontSize = axs_dialmate_clampedDouble(settings, @"speedFontSize", 10.0, 7.0, 18.0);
        if (fabs(att.speedLabel.font.pointSize - speedFontSize) > 0.05) {
            att.speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:speedFontSize weight:UIFontWeightBold];
        }
        NSString *speedText = self.cachedSpeedText;
        if (!speedText) {
            speedText = axs_dialmate_formatNetSpeed(settings, self.netSpeed.downBytesPerSec, self.netSpeed.upBytesPerSec);
        }
        double speedX = axs_dialmate_clampedDouble(settings, @"speedPosX", 274.0, 0.0, 380.0);
        double speedY = axs_dialmate_clampedDouble(settings, @"speedPosY", 3.0, 0.0, 80.0);
        [self axs_dialmate_positionLabel:att.speedLabel text:speedText color:statusBarColor x:speedX y:speedY containerW:fgW];
    } else if (att.speedLabel) {
        att.speedLabel.hidden = YES;
    }

    if (showCPU) {
        if (!att.cpuFrequencyLabel) att.cpuFrequencyLabel = axs_dialmate_makeForegroundLabel();
        if (att.cpuFrequencyLabel.superview != fg) [fg addSubview:att.cpuFrequencyLabel];
        double x = axs_dialmate_clampedDouble(settings, @"cpuFrequencyPosX", 12.0, 0.0, 380.0);
        double y = axs_dialmate_clampedDouble(settings, @"cpuFrequencyPosY", 38.0, 0.0, 80.0);
        [self axs_dialmate_positionLabel:att.cpuFrequencyLabel text:self.cpuFrequencyText ?: @"CPU —"
            color:statusBarColor x:x y:y containerW:fgW];
    } else {
        att.cpuFrequencyLabel.hidden = YES;
    }

    BOOL separateBattery = showBatteryOverlay && axs_dialmate_sbBool(settings, @"isBatteryInfoSeparatePositions");
    if (showBatteryOverlay && !separateBattery) {
        if (!att.batteryInfoLabel) {
            att.batteryInfoLabel = axs_dialmate_makeForegroundLabel();
        }
        if (att.batteryInfoLabel.superview != fg) {
            [fg addSubview:att.batteryInfoLabel];
        }
        NSString *batText = self.cachedBatteryText;
        if (!batText) {
            batText = axs_dialmate_formatBatteryInfoText(settings, [self axs_dialmate_batteryForSettings:settings]);
        }
        double batX = axs_dialmate_clampedDouble(settings, @"batteryInfoPosX", 316.0, 0.0, 380.0);
        double batY = axs_dialmate_clampedDouble(settings, @"batteryInfoPosY", 38.0, 0.0, 80.0);
        [self axs_dialmate_positionLabel:att.batteryInfoLabel text:batText color:statusBarColor x:batX y:batY containerW:fgW];
    } else if (att.batteryInfoLabel) {
        att.batteryInfoLabel.hidden = YES;
    }

    AxsDialMateBatterySnapshot *battery = separateBattery ? [self axs_dialmate_batteryForSettings:settings] : nil;
    for (NSUInteger index = 0; index < sizeof(AxsDialMateBatteryMetrics) / sizeof(AxsDialMateBatteryMetrics[0]); index++) {
        AxsDialMateBatteryMetricLayout metric = AxsDialMateBatteryMetrics[index];
        UILabel *label = att.batteryMetricLabels[metric.enabledKey];
        if (!battery || !axs_dialmate_sbBool(settings, metric.enabledKey)) {
            label.hidden = YES;
            continue;
        }
        if (!label) {
            if (!att.batteryMetricLabels) att.batteryMetricLabels = [NSMutableDictionary dictionary];
            label = axs_dialmate_makeForegroundLabel();
            att.batteryMetricLabels[metric.enabledKey] = label;
        }
        if (label.superview != fg) [fg addSubview:label];
        double x = axs_dialmate_clampedDouble(settings, metric.xKey, 316.0, 0.0, 380.0);
        double y = axs_dialmate_clampedDouble(settings, metric.yKey, metric.defaultY, 0.0, 80.0);
        [self axs_dialmate_positionLabel:label text:axs_dialmate_formatBatteryMetric(metric.enabledKey, battery)
            color:statusBarColor x:x y:y containerW:fgW];
    }

    att.isSyncing = NO;
}

- (void)axs_dialmate_applyText:(NSString *)customText toView:(_UIStatusBarStringView *)view key:(const void *)key {
    if (!view || ![view isKindOfClass:[UILabel class]]) return;
    NSString *saved = objc_getAssociatedObject(view, key);
    if (!customText.length) {
        if (saved) {
            view.text = saved;
            objc_setAssociatedObject(view, key, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        return;
    }
    if (!saved) {
        NSString *origin = ([view respondsToSelector:@selector(originalText)] && view.originalText.length)
            ? view.originalText : view.text;
        if (origin.length) {
            objc_setAssociatedObject(view, key, origin, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
    }
    view.adjustsFontSizeToFitWidth = YES;
    view.minimumScaleFactor = 0.65;
    view.lineBreakMode = NSLineBreakByClipping;
    if (![view.text isEqualToString:customText]) {
        view.text = customText;
    }
}

- (void)axs_dialmate_applyTimeOffset:(CGPoint)offset enabled:(BOOL)enabled toView:(UIView *)view {
    if (!view) return;
    BOOL hasOffset = enabled && (fabs(offset.x) > 0.01 || fabs(offset.y) > 0.01);
    if (hasOffset) {
        objc_setAssociatedObject(view, &axs_dialmate_didMoveTimeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGAffineTransform t = view.transform;
        t.tx = offset.x;
        t.ty = offset.y;
        view.transform = t;
        if (view.superview) {
            view.superview.clipsToBounds = NO;
            if (view.superview.superview) view.superview.superview.clipsToBounds = NO;
        }
    } else if (objc_getAssociatedObject(view, &axs_dialmate_didMoveTimeKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_didMoveTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGAffineTransform t = view.transform;
        t.tx = 0.0;
        t.ty = 0.0;
        view.transform = t;
    }
}

- (void)axs_dialmate_applyRichTime:(NSDictionary *)settings
                           battery:(AxsDialMateBatterySnapshot *)battery
                            toView:(_UIStatusBarStringView *)view
                            isPill:(BOOL)isPill {
    if (!view || ![view isKindOfClass:[UILabel class]]) return;
    if (objc_getAssociatedObject(view, &axs_dialmate_applyingRichTimeKey)) return;

    objc_setAssociatedObject(view, &axs_dialmate_managedTimeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &axs_dialmate_isPillTimeViewKey, @(isPill), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL showTime = enabled && axs_dialmate_sbBool(settings, @"isShowTimeText");
    BOOL standalone = axs_dialmate_sbBoolDefault(settings, @"isTimeStandaloneModule", YES);
    BOOL lockShow = axs_dialmate_sbBool(settings, @"isLockScreenShowTime");
    NSString *savedText = objc_getAssociatedObject(view, &axs_dialmate_savedTimeKey);

    // 若所属 _UIStatusBar 已布局且为非竖屏全宽（如横屏状态栏），不隐藏原生时间，避免横屏时间空白。
    _UIStatusBar *ownerBar = axs_dialmate_statusBarForView(view);
    UIView *ownerFg = (ownerBar && [ownerBar respondsToSelector:@selector(foregroundView)]) ? ownerBar.foregroundView : nil;
    BOOL ownerIsNonPortrait = (ownerFg && CGRectGetWidth(ownerFg.bounds) > 1.0 &&
                               !axs_dialmate_isPortraitFullWidthForeground(ownerFg));

    // 开启「时间独立模块」时将原生非胶囊时间透明化以保留位置与真实颜色，避免重排引发字体缩放跳变；
    // 通话/录屏/导航胶囊时间保持原生。
    BOOL hideForStandalone = (showTime && standalone && !isPill && !ownerIsNonPortrait &&
                              !(self.isDeviceLocked && !lockShow));
    if (hideForStandalone) {
        if (!objc_getAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey)) {
            objc_setAssociatedObject(view, &axs_dialmate_realAlphaKey, @(view.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.alpha = 0.0;
        if (savedText) {
            UIFont *savedFont = objc_getAssociatedObject(view, &axs_dialmate_savedTimeFontKey);
            NSNumber *savedLines = objc_getAssociatedObject(view, &axs_dialmate_savedTimeLinesKey);
            NSNumber *savedAdjusts = objc_getAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey);
            NSNumber *savedMinScale = objc_getAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey);
            objc_setAssociatedObject(view, &axs_dialmate_usingRichAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (savedFont) { view.font = savedFont; objc_setAssociatedObject(view, &axs_dialmate_savedTimeFontKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (savedLines) { view.numberOfLines = savedLines.integerValue; objc_setAssociatedObject(view, &axs_dialmate_savedTimeLinesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (savedAdjusts) { view.adjustsFontSizeToFitWidth = savedAdjusts.boolValue; objc_setAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (savedMinScale) { view.minimumScaleFactor = savedMinScale.doubleValue; objc_setAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            view.attributedText = nil;
            view.text = savedText;
            view.clipsToBounds = YES;
            [view invalidateIntrinsicContentSize];
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (objc_getAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey)) {
        NSNumber *savedAlpha = objc_getAssociatedObject(view, &axs_dialmate_realAlphaKey);
        objc_setAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &axs_dialmate_realAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.alpha = savedAlpha ? savedAlpha.doubleValue : 1.0;
    }

    // 若非独立模块（原生模式）且左侧出现定位图标或返回应用面包屑，临时让位原生单行时间，防止撑坏布局。
    BOOL nativeModeConflict = NO;
    if (showTime && !standalone && !isPill && !ownerIsNonPortrait && ownerBar && ownerFg) {
        AxsDialMateLeadingLayout ll = axs_dialmate_inspectLeadingConflicts(ownerBar, ownerFg, view, nil);
        nativeModeConflict = (ll.hasBreadcrumb || ll.hasSideIndicator);
    }

    if (!showTime || standalone || ownerIsNonPortrait || nativeModeConflict) {
        UIFont *savedFont = objc_getAssociatedObject(view, &axs_dialmate_savedTimeFontKey);
        NSNumber *savedLines = objc_getAssociatedObject(view, &axs_dialmate_savedTimeLinesKey);
        NSNumber *savedAdjusts = objc_getAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey);
        NSNumber *savedMinScale = objc_getAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey);
        objc_setAssociatedObject(view, &axs_dialmate_usingRichAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (savedFont) {
            view.font = savedFont;
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeFontKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (savedLines) {
            view.numberOfLines = savedLines.integerValue;
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeLinesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (savedAdjusts) {
            view.adjustsFontSizeToFitWidth = savedAdjusts.boolValue;
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (savedMinScale) {
            view.minimumScaleFactor = savedMinScale.doubleValue;
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (savedText) {
            view.attributedText = nil;
            view.text = savedText;
            view.clipsToBounds = YES;
            [view invalidateIntrinsicContentSize];
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!savedText) {
        NSString *origin = ([view respondsToSelector:@selector(originalText)] && view.originalText.length)
            ? view.originalText : view.text;
        if (origin.length) {
            objc_setAssociatedObject(view, &axs_dialmate_savedTimeKey, origin, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
    }
    if (!objc_getAssociatedObject(view, &axs_dialmate_savedTimeFontKey) && axs_dialmate_isRealStatusBarFont(view.font)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeFontKey, view.font, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(view, &axs_dialmate_savedTimeLinesKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeLinesKey, @(view.numberOfLines), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeAdjustsFontKey, @(view.adjustsFontSizeToFitWidth), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeMinScaleKey, @(view.minimumScaleFactor), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIFont *savedFont = objc_getAssociatedObject(view, &axs_dialmate_savedTimeFontKey);
    UIFont *baseFont = axs_dialmate_isRealStatusBarFont(savedFont)
        ? savedFont
        : (axs_dialmate_isRealStatusBarFont(view.font) ? view.font : axs_dialmate_defaultStatusBarTimeFont());

    BOOL isMultiLine = NO;
    BOOL hasCustomStyle = NO;
    NSAttributedString *attr = axs_dialmate_formatRichTimeAttributedString(
        settings, [NSDate date], battery, baseFont, nil, &isMultiLine, &hasCustomStyle);
    if (!attr.length) {
        objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (isPill && isMultiLine) {
        NSString *firstLine = [[attr.string componentsSeparatedByString:@"\n"] firstObject];
        if (firstLine.length) {
            objc_setAssociatedObject(view, &axs_dialmate_usingRichAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.numberOfLines = 1;
            view.adjustsFontSizeToFitWidth = NO;
            view.minimumScaleFactor = 1.0;
            view.font = baseFont;
            if (![view.text isEqualToString:firstLine]) {
                view.text = firstLine;
                [view invalidateIntrinsicContentSize];
            }
        }
        objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    view.lineBreakMode = NSLineBreakByClipping;
    if (isMultiLine || hasCustomStyle) {
        view.adjustsFontSizeToFitWidth = NO;
        view.minimumScaleFactor = 1.0;
        view.numberOfLines = isMultiLine ? 0 : 1;
        view.textAlignment = NSTextAlignmentCenter;
        view.clipsToBounds = NO;
        [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
        if (view.superview) {
            view.superview.clipsToBounds = NO;
            if (view.superview.superview) view.superview.superview.clipsToBounds = NO;
        }
        objc_setAssociatedObject(view, &axs_dialmate_usingRichAttrKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (![view.attributedText isEqualToAttributedString:attr]) {
            view.attributedText = attr;
            [view invalidateIntrinsicContentSize];
            [view setNeedsLayout];
        }
    } else {
        objc_setAssociatedObject(view, &axs_dialmate_usingRichAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.numberOfLines = 1;
        BOOL needsGentleShrink = (attr.string.length > 9);
        view.adjustsFontSizeToFitWidth = needsGentleShrink;
        view.minimumScaleFactor = needsGentleShrink ? 0.85 : 1.0;
        view.font = baseFont;
        if (![view.text isEqualToString:attr.string]) {
            view.text = attr.string;
            [view invalidateIntrinsicContentSize];
            [view setNeedsLayout];
        }
    }

    objc_setAssociatedObject(view, &axs_dialmate_applyingRichTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)axs_dialmate_reapplyToStringView:(_UIStatusBarStringView *)view {
    if (!view || !objc_getAssociatedObject(view, &axs_dialmate_managedTimeViewKey)) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL useStandalone = enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                         axs_dialmate_sbBoolDefault(settings, @"isTimeStandaloneModule", YES);
    AxsDialMateBatterySnapshot *battery = (enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                                           axs_dialmate_formatNeedsBattery(axs_dialmate_resolveTimeFormat(settings)))
        ? [self axs_dialmate_batteryForSettings:settings] : nil;
    BOOL isPill = [objc_getAssociatedObject(view, &axs_dialmate_isPillTimeViewKey) boolValue];
    [self axs_dialmate_applyRichTime:settings battery:battery toView:view isPill:isPill];
    CGPoint offset = CGPointMake(
        axs_dialmate_clampedDouble(settings, @"timeOffsetX", 0.0, -60.0, 120.0),
        axs_dialmate_clampedDouble(settings, @"timeOffsetY", 0.0, -20.0, 40.0)
    );
    [self axs_dialmate_applyTimeOffset:offset enabled:(enabled && !useStandalone) toView:view];
}

- (void)axs_dialmate_applyToItem:(_UIStatusBarTimeItem *)item {
    [self axs_dialmate_applyToItem:item syncBar:YES];
}

- (void)axs_dialmate_applyToItem:(_UIStatusBarTimeItem *)item syncBar:(BOOL)syncBar {
    if (!item) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    AxsDialMateBatterySnapshot *battery = (enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                                           axs_dialmate_formatNeedsBattery(axs_dialmate_resolveTimeFormat(settings)))
        ? [self axs_dialmate_batteryForSettings:settings] : nil;
    CGPoint offset = CGPointMake(
        axs_dialmate_clampedDouble(settings, @"timeOffsetX", 0.0, -60.0, 120.0),
        axs_dialmate_clampedDouble(settings, @"timeOffsetY", 0.0, -20.0, 40.0)
    );

    BOOL useStandalone = enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                         axs_dialmate_sbBoolDefault(settings, @"isTimeStandaloneModule", YES);
    _UIStatusBarStringView *shortView = axs_dialmate_existingTimeView(item, @"_shortTimeView");
    if (!shortView && [item respondsToSelector:@selector(shortTimeView)]) {
        shortView = item.shortTimeView;
    }
    if (shortView) {
        [self axs_dialmate_applyRichTime:settings battery:battery toView:shortView isPill:NO];
        [self axs_dialmate_applyTimeOffset:offset enabled:(enabled && !useStandalone) toView:shortView];
    }
    _UIStatusBarStringView *timeView = axs_dialmate_existingTimeView(item, @"_timeView");
    if (timeView) {
        [self axs_dialmate_applyRichTime:settings battery:battery toView:timeView isPill:NO];
        [self axs_dialmate_applyTimeOffset:offset enabled:(enabled && !useStandalone) toView:timeView];
    }
    _UIStatusBarStringView *pillView = axs_dialmate_existingTimeView(item, @"_pillTimeView");
    if (pillView) {
        [self axs_dialmate_applyRichTime:settings battery:battery toView:pillView isPill:YES];
        [self axs_dialmate_applyTimeOffset:offset enabled:(enabled && !useStandalone) toView:pillView];
    }

    if (syncBar) {
        _UIStatusBar *bar = axs_dialmate_statusBarForTimeItem(item);
        if (bar) {
            AxsDialMateStatusBarAttachments *att = axs_dialmate_attachmentsForBar(bar, YES);
            att.timeItem = item;
            [self axs_dialmate_syncStatusBar:bar settings:settings];
        }
    }
}

- (void)axs_dialmate_applyToCellularItem:(_UIStatusBarCellularItem *)item {
    if (!item || ![item respondsToSelector:@selector(serviceNameView)]) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    NSString *carrier = nil;
    if (enabled && [settings[@"CarrierName"] isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)settings[@"CarrierName"]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length) carrier = trimmed;
    }
    [self axs_dialmate_applyText:carrier toView:item.serviceNameView key:&axs_dialmate_savedCarrierKey];
}

// 定时轮询专用轻量路径：仅更新网速/电池快照与在窗口中的状态栏，避免重复同步与无谓重绘电池/运营商。
- (void)axs_dialmate_tickRefresh {
    if (self.isScreenBlanked) return;
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    [self axs_dialmate_updateCPUFrequency:settings];
    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL showSpeed = enabled && axs_dialmate_sbBool(settings, @"isStateSpeed");
    BOOL showBatteryOverlay = enabled && (axs_dialmate_sbBool(settings, @"isShowBTDL") ||
                                          axs_dialmate_sbBool(settings, @"isShowWats") ||
                                          axs_dialmate_sbBool(settings, @"isShowBTDW"));
    BOOL useStandalone = enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") &&
                         axs_dialmate_sbBoolDefault(settings, @"isTimeStandaloneModule", YES);
    if (showSpeed) {
        [self.netSpeed axs_dialmate_sample];
        self.cachedSpeedText = axs_dialmate_formatNetSpeed(settings, self.netSpeed.downBytesPerSec, self.netSpeed.upBytesPerSec);
    } else {
        self.cachedSpeedText = nil;
    }
    if (showBatteryOverlay) {
        self.cachedBatteryText = axs_dialmate_formatBatteryInfoText(settings, [self axs_dialmate_batteryForSettings:settings]);
    } else {
        self.cachedBatteryText = nil;
    }
    if (enabled && axs_dialmate_sbBool(settings, @"isShowTimeText") && !useStandalone) {
        for (_UIStatusBarTimeItem *item in self.items.allObjects) {
            [self axs_dialmate_applyToItem:item syncBar:NO];
        }
    }
    for (_UIStatusBar *bar in self.statusBars.allObjects) {
        if (!bar.window) continue;
        [self axs_dialmate_syncStatusBar:bar settings:settings];
    }
}

- (void)axs_dialmate_refreshAll {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_refreshAll]; });
        return;
    }
    NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    [self axs_dialmate_syncTimer];
    [self axs_dialmate_updateCPUFrequency:settings];

    BOOL enabled = axs_dialmate_sbBool(settings, @"enabled");
    BOOL showSpeed = enabled && axs_dialmate_sbBool(settings, @"isStateSpeed");
    BOOL showBatteryOverlay = enabled && (axs_dialmate_sbBool(settings, @"isShowBTDL") ||
                                          axs_dialmate_sbBool(settings, @"isShowWats") ||
                                          axs_dialmate_sbBool(settings, @"isShowBTDW"));
    if (showSpeed) {
        [self.netSpeed axs_dialmate_sample];
        self.cachedSpeedText = axs_dialmate_formatNetSpeed(settings, self.netSpeed.downBytesPerSec, self.netSpeed.upBytesPerSec);
    } else {
        self.cachedSpeedText = nil;
    }
    if (showBatteryOverlay) {
        self.cachedBatteryText = axs_dialmate_formatBatteryInfoText(settings, [self axs_dialmate_batteryForSettings:settings]);
    } else {
        self.cachedBatteryText = nil;
    }

    for (_UIStatusBarTimeItem *item in self.items.allObjects) {
        [self axs_dialmate_applyToItem:item syncBar:NO];
    }
    for (_UIStatusBar *bar in self.statusBars.allObjects) {
        [self axs_dialmate_syncStatusBar:bar settings:settings];
    }
    for (_UIStatusBarCellularItem *cellItem in self.cellularItems.allObjects) {
        [self axs_dialmate_applyToCellularItem:cellItem];
    }
    [self axs_dialmate_syncBatteryBreathWithSettings:settings forceUpdate:YES];
    [self axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
}

@end

%group AxsDialMateStatusBarHost

%hook _UIStatusBar

- (instancetype)initWithStyle:(NSInteger)style {
    _UIStatusBar *bar = %orig;
    if (bar) {
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_registerStatusBar:bar];
    }
    return bar;
}

- (void)layoutSubviews {
    %orig;
    [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
}

- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
    }
}

- (void)setStyle:(NSInteger)style {
    %orig;
    [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
}

- (void)setStyle:(NSInteger)style forPartWithIdentifier:(NSString *)partIdentifier {
    %orig;
    [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
}

- (void)setForegroundColor:(UIColor *)color {
    %orig;
    [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
}

- (void)_updateStyleAttributes {
    %orig;
    [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:(_UIStatusBar *)self];
}

%end

%end

%group AxsDialMateStatusBar

%hook _UIStatusBarTimeItem

- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    AxsDialMateStatusBarClock *clock = AxsDialMateStatusBarClock.axs_dialmate_shared;
    [clock axs_dialmate_registerItem:(_UIStatusBarTimeItem *)self];
    [clock axs_dialmate_applyToItem:(_UIStatusBarTimeItem *)self];
    return result;
}

%end

%hook _UIStatusBarCellularItem

- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    AxsDialMateStatusBarClock *clock = AxsDialMateStatusBarClock.axs_dialmate_shared;
    [clock axs_dialmate_registerCellularItem:(_UIStatusBarCellularItem *)self];
    [clock axs_dialmate_applyToCellularItem:(_UIStatusBarCellularItem *)self];
    return result;
}

- (NSString *)_stringForCellularType:(NSInteger)type {
    NSString *original = %orig;
    if (!original.length) return original;
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isRep4GText" defaultValue:NO]) return original;
    id custom = [config axs_dialmate_valueForKey:@"SignalText" defaultValue:@""];
    if ([custom isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)custom stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length) return trimmed;
    }
    return original;
}

%end

%end

%group AxsDialMateStatusBarStringView

%hook _UIStatusBarStringView

- (void)applyStyleAttributes:(_UIStatusBarStyleAttributes *)styleAttributes {
    %orig;
    _UIStatusBarStringView *view = (_UIStatusBarStringView *)self;
    if (!objc_getAssociatedObject(view, &axs_dialmate_managedTimeViewKey) ||
        objc_getAssociatedObject(view, &axs_dialmate_applyingRichTimeKey)) {
        return;
    }
    if (axs_dialmate_isRealStatusBarFont(view.font)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeFontKey, view.font, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    AxsDialMateStatusBarClock *clock = AxsDialMateStatusBarClock.axs_dialmate_shared;
    [clock axs_dialmate_reapplyToStringView:view];
    _UIStatusBar *bar = axs_dialmate_statusBarForView(view);
    if (bar) [clock axs_dialmate_syncStatusBar:bar];
}

- (void)setTextColor:(UIColor *)textColor {
    %orig;
    _UIStatusBarStringView *view = (_UIStatusBarStringView *)self;
    if (!objc_getAssociatedObject(view, &axs_dialmate_managedTimeViewKey) ||
        objc_getAssociatedObject(view, &axs_dialmate_applyingRichTimeKey)) {
        return;
    }
    _UIStatusBar *bar = axs_dialmate_statusBarForView(view);
    if (bar) [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:bar];
}

- (void)setAlpha:(CGFloat)alpha {
    _UIStatusBarStringView *view = (_UIStatusBarStringView *)self;
    if (objc_getAssociatedObject(view, &axs_dialmate_hiddenByStandaloneKey) &&
        !objc_getAssociatedObject(view, &axs_dialmate_applyingRichTimeKey)) {
        objc_setAssociatedObject(view, &axs_dialmate_realAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(0.0);
        _UIStatusBar *bar = axs_dialmate_statusBarForView(view);
        if (bar) [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:bar];
        return;
    }
    %orig;
}

- (void)didMoveToWindow {
    %orig;
    _UIStatusBarStringView *view = (_UIStatusBarStringView *)self;
    if (objc_getAssociatedObject(view, &axs_dialmate_managedTimeViewKey)) {
        _UIStatusBar *bar = axs_dialmate_statusBarForView(view);
        if (bar) [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncStatusBar:bar];
    }
}

- (void)setFont:(UIFont *)font {
    %orig;
    _UIStatusBarStringView *view = (_UIStatusBarStringView *)self;
    if (!objc_getAssociatedObject(view, &axs_dialmate_managedTimeViewKey) ||
        objc_getAssociatedObject(view, &axs_dialmate_applyingRichTimeKey)) {
        return;
    }
    if (axs_dialmate_isRealStatusBarFont(font)) {
        objc_setAssociatedObject(view, &axs_dialmate_savedTimeFontKey, font, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (objc_getAssociatedObject(view, &axs_dialmate_usingRichAttrKey)) {
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_reapplyToStringView:view];
    }
}

%end

%end

%group AxsDialMateBatteryItem

%hook _UIStatusBarBatteryItem

- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    _UIStatusBarBatteryItem *item = (_UIStatusBarBatteryItem *)self;
    AxsDialMateStatusBarClock *clock = AxsDialMateStatusBarClock.axs_dialmate_shared;
    if ([item respondsToSelector:@selector(batteryView)]) {
        [clock axs_dialmate_registerBatteryView:item.batteryView];
    }
    if ([item respondsToSelector:@selector(staticBatteryView)]) {
        [clock axs_dialmate_registerBatteryView:item.staticBatteryView];
    }
    return result;
}

%end

%end

%group AxsDialMateBatteryView

%hook _UIBatteryView

- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_registerBatteryView:(UIView *)self];
    }
}

- (void)layoutSubviews {
    %orig;
    AxsDialMateStatusBarClock *clock = AxsDialMateStatusBarClock.axs_dialmate_shared;
    if (clock.batteryBreathing) {
        UIView *view = (UIView *)self;
        axs_dialmate_syncBatteryShadowPath(view);
        CALayer *breathLayer = axs_dialmate_batteryBreathTargetLayer(view, NULL);
        if ((breathLayer && ![breathLayer animationForKey:AxsDialMateBatteryBreathAnimKey]) ||
            ![view.layer animationForKey:AxsDialMateBatteryBreathGlowKey]) {
            [clock axs_dialmate_applyBreathToView:view enabled:YES];
        }
    }
}

- (UIColor *)_batteryFillColor {
    if (AxsDialMateStatusBarClock.axs_dialmate_shared.batteryBreathing) {
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        if (axs_dialmate_sbBool(settings, @"enabled") && axs_dialmate_sbBool(settings, @"isBatteryBreath")) {
            UIColor *custom = axs_dialmate_batteryBreathCustomColor(settings);
            if (custom) return custom;
        }
    }
    return %orig;
}

%end

%end

%group AxsDialMateSpringBoardGestureGuard

%hook SpringBoard

- (void)frontDisplayDidChange:(id)display {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
    });
}

- (void)activeInterfaceOrientationDidChangeToOrientation:(UIInterfaceOrientation)orientation
                                 willAnimateWithDuration:(NSTimeInterval)duration
                                         fromOrientation:(UIInterfaceOrientation)fromOrientation {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
    });
}

%end

%end

%group AxsDialMateHomeEditingGestureGuard

%hook SBHIconManager

- (void)setEditing:(BOOL)editing {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
    });
}

- (void)setEditing:(BOOL)editing withFeedbackBehavior:(id)behavior {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *settings = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
        [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_syncBatteryDetailGestureWithSettings:settings];
    });
}

%end

%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        [AxsDialMateConfig axs_dialmate_shared];
        [AxsDialMateStatusBarClock axs_dialmate_shared];

        Class sbCls = NSClassFromString(@"SpringBoard");
        if (sbCls &&
            class_getInstanceMethod(sbCls, @selector(frontDisplayDidChange:)) &&
            class_getInstanceMethod(sbCls, @selector(activeInterfaceOrientationDidChangeToOrientation:willAnimateWithDuration:fromOrientation:))) {
            %init(AxsDialMateSpringBoardGestureGuard, SpringBoard = sbCls);
        }

        Class iconMgrCls = NSClassFromString(@"SBHIconManager");
        if (iconMgrCls &&
            class_getInstanceMethod(iconMgrCls, @selector(setEditing:)) &&
            class_getInstanceMethod(iconMgrCls, @selector(setEditing:withFeedbackBehavior:))) {
            %init(AxsDialMateHomeEditingGestureGuard, SBHIconManager = iconMgrCls);
        }

        Class statusBarCls = NSClassFromString(@"_UIStatusBar");
        if (statusBarCls && class_getInstanceMethod(statusBarCls, @selector(layoutSubviews))) {
            %init(AxsDialMateStatusBarHost, _UIStatusBar = statusBarCls);
        }

        Class timeItem = NSClassFromString(@"_UIStatusBarTimeItem");
        Class cellularItem = NSClassFromString(@"_UIStatusBarCellularItem");
        if (timeItem && cellularItem &&
            class_getInstanceMethod(timeItem, @selector(applyUpdate:toDisplayItem:)) &&
            class_getInstanceMethod(cellularItem, @selector(applyUpdate:toDisplayItem:)) &&
            class_getInstanceMethod(cellularItem, @selector(_stringForCellularType:))) {
            %init(AxsDialMateStatusBar,
                  _UIStatusBarTimeItem = timeItem,
                  _UIStatusBarCellularItem = cellularItem);
        }

        Class stringView = NSClassFromString(@"_UIStatusBarStringView");
        if (stringView && class_getInstanceMethod(stringView, @selector(applyStyleAttributes:))) {
            %init(AxsDialMateStatusBarStringView, _UIStatusBarStringView = stringView);
        }

        Class batItem = NSClassFromString(@"_UIStatusBarBatteryItem");
        if (batItem && class_getInstanceMethod(batItem, @selector(applyUpdate:toDisplayItem:))) {
            %init(AxsDialMateBatteryItem, _UIStatusBarBatteryItem = batItem);
        }

        Class batView = NSClassFromString(@"_UIBatteryView");
        if (batView) {
            %init(AxsDialMateBatteryView, _UIBatteryView = batView);
        }

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [AxsDialMateStatusBarClock.axs_dialmate_shared axs_dialmate_refreshAll];
        });
    }
}
