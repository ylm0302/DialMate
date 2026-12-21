#import "AxsDialMateRecentsStyle.h"
#if TARGET_OS_IPHONE
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#endif

AxsDialMateRecentCallKind axs_dialmate_recentCallKind(unsigned int callStatus, BOOL mobileOriginated) {
    // Verified from CallHistory.framework:
    // 1=ConnectedIncoming, 2=ConnectedOutgoing, 4=AnsweredElsewhere, 8=Missed, 16=Cancelled(Outgoing)
    // Outgoing mask = 2 | 16 = 18 (0x12); Incoming mask = 1 | 4 | 8 = 13 (0x0d)
    static unsigned int missedMask = 8U;
    static unsigned int outgoingMask = 2U | 16U;
#if TARGET_OS_IPHONE
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CallHistory.framework/CallHistory", RTLD_LAZY | RTLD_LOCAL);
        unsigned int *missedPtr = (unsigned int *)dlsym(RTLD_DEFAULT, "kCHCallStatusMissed");
        unsigned int *outPtr = (unsigned int *)dlsym(RTLD_DEFAULT, "kCHCallStatusOutgoing");
        if (missedPtr && *missedPtr) missedMask = *missedPtr;
        if (outPtr && *outPtr) outgoingMask = *outPtr;
    });
#endif
    if ((callStatus & missedMask) != 0) return AxsDialMateRecentCallKindMissed;
    if ((callStatus & outgoingMask) != 0 || mobileOriginated) return AxsDialMateRecentCallKindOutgoing;
    return AxsDialMateRecentCallKindIncoming;
}

static int axs_dialmate_hexDigit(unichar ch) {
    if (ch >= '0' && ch <= '9') return (int)(ch - '0');
    if (ch >= 'a' && ch <= 'f') return (int)(ch - 'a' + 10);
    if (ch >= 'A' && ch <= 'F') return (int)(ch - 'A' + 10);
    return -1;
}

BOOL axs_dialmate_parseHexColor(NSString *raw, double *red, double *green, double *blue) {
    if (![raw isKindOfClass:[NSString class]]) return NO;
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    else if ([s hasPrefix:@"0x"] || [s hasPrefix:@"0X"]) s = [s substringFromIndex:2];
    if (s.length == 3) {
        unichar c0 = [s characterAtIndex:0], c1 = [s characterAtIndex:1], c2 = [s characterAtIndex:2];
        s = [NSString stringWithFormat:@"%C%C%C%C%C%C", c0, c0, c1, c1, c2, c2];
    }
    if (s.length != 6) return NO;
    int d[6];
    for (int i = 0; i < 6; i++) {
        d[i] = axs_dialmate_hexDigit([s characterAtIndex:i]);
        if (d[i] < 0) return NO;
    }
    if (red) *red = (double)((d[0] << 4) | d[1]) / 255.0;
    if (green) *green = (double)((d[2] << 4) | d[3]) / 255.0;
    if (blue) *blue = (double)((d[4] << 4) | d[5]) / 255.0;
    return YES;
}

NSString *axs_dialmate_normalizedHexColor(NSString *raw) {
    double r = 0, g = 0, b = 0;
    if (!axs_dialmate_parseHexColor(raw, &r, &g, &b)) return nil;
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (unsigned int)llround(r * 255.0),
            (unsigned int)llround(g * 255.0),
            (unsigned int)llround(b * 255.0)];
}

NSString *axs_dialmate_defaultHexForRecentCallKind(AxsDialMateRecentCallKind kind) {
    switch (kind) {
        case AxsDialMateRecentCallKindIncoming: return @"#34C759";
        case AxsDialMateRecentCallKindOutgoing: return @"#007AFF";
        case AxsDialMateRecentCallKindMissed:   return @"#FF3B30";
    }
}

NSString *axs_dialmate_resolvedHexForRecentCallKind(NSDictionary *settings, AxsDialMateRecentCallKind kind) {
    NSString *key = nil;
    switch (kind) {
        case AxsDialMateRecentCallKindIncoming: key = @"recentsIncomingColor"; break;
        case AxsDialMateRecentCallKindOutgoing: key = @"recentsOutgoingColor"; break;
        case AxsDialMateRecentCallKindMissed:   key = @"recentsMissedColor"; break;
    }
    NSString *custom = key ? settings[key] : nil;
    NSString *normalized = axs_dialmate_normalizedHexColor(custom);
    return normalized ?: axs_dialmate_defaultHexForRecentCallKind(kind);
}

static NSString *axs_dialmate_stripCarrierIfNeeded(NSString *location, BOOL showCarrier) {
    if (!location.length || showCarrier) return location;
    NSRange sep = [location rangeOfString:@" · "];
    if (sep.location != NSNotFound) {
        return [location substringToIndex:sep.location];
    }
    return location;
}

static NSString *axs_dialmate_regionOnly(NSString *location) {
    if (!location.length) return @"";
    NSRange sep = [location rangeOfString:@" · "];
    return sep.location != NSNotFound ? [location substringToIndex:sep.location] : location;
}

static NSString *axs_dialmate_compactWhitespace(NSString *value) {
    if (!value.length) return @"";
    return [[value componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            componentsJoinedByString:@""];
}

NSString *axs_dialmate_formatRecentsSubtitle(NSString *existingSubtitle,
                                             NSString *locationWithCarrier,
                                             BOOL showCarrier) {
    NSString *loc = axs_dialmate_stripCarrierIfNeeded(locationWithCarrier, showCarrier);
    if (!loc.length) return existingSubtitle;

    NSString *cur = [existingSubtitle isKindOfClass:[NSString class]]
        ? [existingSubtitle stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    if (!cur.length) return loc;
    if ([cur isEqualToString:loc] || [cur containsString:loc]) return cur;

    // 系统对未保存号码会默认填地区（如「山东济南」「中国大陆」），避免拼接出重复地区。
    NSString *region = axs_dialmate_regionOnly(loc);
    NSString *compactCur = axs_dialmate_compactWhitespace(cur);
    NSString *compactRegion = axs_dialmate_compactWhitespace(region);
    if ([compactCur isEqualToString:@"中国大陆"] ||
        [compactCur isEqualToString:@"中国"] ||
        [compactCur isEqualToString:@"未知"] ||
        (compactRegion.length > 0 &&
         ([compactCur isEqualToString:compactRegion] ||
          [compactRegion containsString:compactCur] ||
          [compactCur containsString:compactRegion]))) {
        return loc;
    }
    return [NSString stringWithFormat:@"%@ · %@", cur, loc];
}

#if TARGET_OS_IPHONE
static char axs_dialmate_customRecentsIconKey;

UIColor *axs_dialmate_colorForRecentCallKind(NSDictionary *settings, AxsDialMateRecentCallKind kind) {
    NSString *hex = axs_dialmate_resolvedHexForRecentCallKind(settings, kind);
    double r = 0, g = 0, b = 0;
    axs_dialmate_parseHexColor(hex, &r, &g, &b);
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

static UIImageSymbolConfiguration *axs_dialmate_recentsIconSymbolConfig(void) {
    SEL refSel = NSSelectorFromString(@"recentsOutgoingAudioCallGlyphImage");
    if ([UIImage respondsToSelector:refSel]) {
        UIImage *ref = ((UIImage *(*)(id, SEL))objc_msgSend)([UIImage class], refSel);
        if ([ref isKindOfClass:[UIImage class]] && ref.symbolConfiguration) {
            return ref.symbolConfiguration;
        }
    }
    return [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote
                                                            scale:UIImageSymbolScaleMedium];
}

UIImage *axs_dialmate_iconForRecentCallKind(AxsDialMateRecentCallKind kind, NSInteger mediaType) {
    if (kind < 0 || kind > 2) return nil;
    NSUInteger videoIdx = (mediaType == 2) ? 1U : 0U;
    NSUInteger slot = ((NSUInteger)kind << 1) | videoIdx;

    static os_unfair_lock cacheLock = OS_UNFAIR_LOCK_INIT;
    static UIImage *cachedIcons[6];
    static NSString *cachedCategory;
    NSString *currentCategory = UITraitCollection.currentTraitCollection.preferredContentSizeCategory ?: @"";

    os_unfair_lock_lock(&cacheLock);
    if (!cachedCategory || ![cachedCategory isEqualToString:currentCategory]) {
        for (NSUInteger i = 0; i < 6; i++) cachedIcons[i] = nil;
        cachedCategory = [currentCategory copy];
    }
    UIImage *hit = cachedIcons[slot];
    os_unfair_lock_unlock(&cacheLock);
    if (hit) return hit;

    BOOL isVideo = (videoIdx == 1U);
    NSString *symbolName = nil;
    switch (kind) {
        case AxsDialMateRecentCallKindIncoming:
            symbolName = isVideo ? @"arrow.down.left.video.fill" : @"phone.arrow.down.left.fill";
            break;
        case AxsDialMateRecentCallKindMissed:
            // Must keep height >= ~15pt (matching Apple's 15.67x15 glyph); shorter symbols like phone.down.fill (8pt)
            // shrink NUIContainerGridView row 0 and cause titleLabel / subtitleLabel vertical overlap.
            symbolName = isVideo ? @"arrow.down.left.video.fill" : @"phone.down.circle.fill";
            break;
        case AxsDialMateRecentCallKindOutgoing:
            symbolName = isVideo ? @"arrow.up.right.video.fill" : @"phone.arrow.up.right.fill";
            break;
    }
    if (!symbolName.length) return nil;
    UIImageSymbolConfiguration *cfg = axs_dialmate_recentsIconSymbolConfig();
    UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
    if (!img) {
        img = [UIImage systemImageNamed:@"phone.arrow.down.left.fill" withConfiguration:cfg];
    }
    if (!img) return nil;
    UIImage *templated = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    objc_setAssociatedObject(templated, &axs_dialmate_customRecentsIconKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    os_unfair_lock_lock(&cacheLock);
    if ([cachedCategory isEqualToString:currentCategory]) {
        cachedIcons[slot] = templated;
    }
    os_unfair_lock_unlock(&cacheLock);
    return templated;
}

BOOL axs_dialmate_isCustomRecentCallIcon(UIImage *image) {
    return image && objc_getAssociatedObject(image, &axs_dialmate_customRecentsIconKey) != nil;
}
#endif
