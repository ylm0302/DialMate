#import "AxsDialMateTimeFormat.h"
#import "AxsDialMateRecentsStyle.h"

@interface AxsDialMateTimeSegment ()
@property (nonatomic, copy) NSString *text;
@property (nonatomic) double fontSize;
@property (nonatomic) double fontWeight;
@property (nonatomic) BOOL hasFontWeight;
@property (nonatomic, copy, nullable) NSString *hexColor;
@property (nonatomic, copy, nullable) NSString *hexColor2;
@property (nonatomic, copy, nullable) NSString *bgHexColor;
@property (nonatomic, copy, nullable) NSString *bgHexColor2;
@property (nonatomic) double kern;
@property (nonatomic) BOOL hasKern;
@property (nonatomic) double baselineOffset;
@property (nonatomic) BOOL hasBaselineOffset;
@end

@implementation AxsDialMateTimeSegment
@end

BOOL axs_dialmate_isCapsuleTimePreset(NSDictionary *settings) {
    id presetObj = settings[@"timeFormatPreset"];
    return [presetObj isKindOfClass:[NSNumber class]] && [presetObj integerValue] == 5;
}

void axs_dialmate_capsuleWeekdayAndTime(NSDate *date, NSString **weekdayOut, NSString **timeOut) {
    static NSDateFormatter *wdFmt;
    static NSDateFormatter *tmFmt;
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSLocale *zh = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        wdFmt = [[NSDateFormatter alloc] init];
        wdFmt.locale = zh;
        wdFmt.dateFormat = @"EEEE";
        tmFmt = [[NSDateFormatter alloc] init];
        tmFmt.locale = zh;
        tmFmt.dateFormat = @"HH:mm";
        lock = [[NSLock alloc] init];
    });
    NSDate *now = date ?: [NSDate date];
    [lock lock];
    NSString *wd = [wdFmt stringFromDate:now] ?: @"";
    NSString *tm = [tmFmt stringFromDate:now] ?: @"";
    [lock unlock];
    if (weekdayOut) *weekdayOut = wd;
    if (timeOut) *timeOut = tm;
}

NSString *axs_dialmate_normalizeTimeFormatNewlines(NSString *format) {
    if (!format.length) return @"";
    NSString *s = [format stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
    s = [s stringByReplacingOccurrencesOfString:@"/n" withString:@"\n"];
    return s;
}

BOOL axs_dialmate_formatNeedsBattery(NSString *format) {
    if (!format.length) return NO;
    return [format rangeOfString:@"DL"].location != NSNotFound ||
           [format rangeOfString:@"DW"].location != NSNotFound;
}

static NSString *axs_dialmate_chinesePeriodForHour(NSInteger hour) {
    if (hour < 4) return @"凌晨";
    if (hour < 6) return @"拂晓";
    if (hour < 8) return @"清晨";
    if (hour < 11) return @"上午";
    if (hour < 13) return @"正午";
    if (hour < 17) return @"下午";
    if (hour < 19) return @"傍晚";
    if (hour < 22) return @"夜晚";
    return @"深夜";
}

static NSString *axs_dialmate_shichenCharForHour(NSInteger hour) {
    static NSArray<NSString *> *branches;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        branches = @[@"子", @"丑", @"寅", @"卯", @"辰", @"巳",
                     @"午", @"未", @"申", @"酉", @"戌", @"亥"];
    });
    NSInteger idx = ((hour + 1) % 24) / 2;
    return branches[idx];
}

static void axs_dialmate_lunarParts(NSDate *date, NSString **monthOut, NSString **dayOut, NSString **zodiacOut) {
    static NSCalendar *chineseCal;
    static NSLock *calLock;
    static NSArray<NSString *> *months;
    static NSArray<NSString *> *days;
    static NSArray<NSString *> *zodiacs;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        chineseCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
        calLock = [[NSLock alloc] init];
        months = @[@"正月", @"二月", @"三月", @"四月", @"五月", @"六月",
                   @"七月", @"八月", @"九月", @"十月", @"冬月", @"腊月"];
        days = @[@"初一", @"初二", @"初三", @"初四", @"初五", @"初六", @"初七", @"初八", @"初九", @"初十",
                 @"十一", @"十二", @"十三", @"十四", @"十五", @"十六", @"十七", @"十八", @"十九", @"二十",
                 @"廿一", @"廿二", @"廿三", @"廿四", @"廿五", @"廿六", @"廿七", @"廿八", @"廿九", @"三十"];
        zodiacs = @[@"鼠", @"牛", @"虎", @"兔", @"龙", @"蛇", @"马", @"羊", @"猴", @"鸡", @"狗", @"猪"];
    });
    [calLock lock];
    NSDateComponents *c = [chineseCal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                        fromDate:date];
    [calLock unlock];
    NSString *m = (c.month >= 1 && c.month <= 12) ? months[c.month - 1] : @"";
    if (c.isLeapMonth && m.length) m = [@"闰" stringByAppendingString:m];
    NSString *d = (c.day >= 1 && c.day <= 30) ? days[c.day - 1] : @"";
    NSString *z = (c.year >= 1) ? zodiacs[(c.year - 1) % 12] : @"";
    if (monthOut) *monthOut = m;
    if (dayOut) *dayOut = d;
    if (zodiacOut) *zodiacOut = z;
}

static NSString *axs_dialmate_weekdayShortChar(NSDate *date) {
    static NSCalendar *greg;
    static NSLock *calLock;
    static NSArray<NSString *> *chars;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        greg = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        calLock = [[NSLock alloc] init];
        chars = @[@"日", @"一", @"二", @"三", @"四", @"五", @"六"];
    });
    [calLock lock];
    NSInteger wd = [greg component:NSCalendarUnitWeekday fromDate:date];
    [calLock unlock];
    return (wd >= 1 && wd <= 7) ? chars[wd - 1] : @"";
}

static NSString *axs_dialmate_quoteLiteral(NSString *literal) {
    if (!literal.length) return @"";
    NSString *escaped = [literal stringByReplacingOccurrencesOfString:@"'" withString:@"''"];
    return [NSString stringWithFormat:@"'%@'", escaped];
}

static BOOL axs_dialmate_isAsciiLetter(unichar ch) {
    return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');
}

static NSString *axs_dialmate_expandCustomTokens(NSString *pattern,
                                                 NSDate *date,
                                                 AxsDialMateBatterySnapshot *battery) {
    if (!pattern.length) return @"";
    NSCalendar *greg = [NSCalendar currentCalendar];
    NSInteger hour = [greg component:NSCalendarUnitHour fromDate:date];
    NSString *lunarMonth = nil, *lunarDay = nil, *lunarZodiac = nil;
    BOOL loadedLunar = NO;

    NSMutableString *out = [NSMutableString stringWithCapacity:pattern.length + 16];
    NSUInteger len = pattern.length;
    BOOL inQuotes = NO;
    for (NSUInteger i = 0; i < len; ) {
        unichar ch = [pattern characterAtIndex:i];
        if (ch == '\'') {
            inQuotes = !inQuotes;
            [out appendFormat:@"%C", ch];
            i++;
            continue;
        }
        if (inQuotes) {
            [out appendFormat:@"%C", ch];
            i++;
            continue;
        }

        // 优先匹配较长关键字，避免前缀冲突。
        if (i + 3 <= len && [[pattern substringWithRange:NSMakeRange(i, 3)] isEqualToString:@"SC1"]) {
            [out appendString:axs_dialmate_quoteLiteral(axs_dialmate_shichenCharForHour(hour))];
            i += 3;
            continue;
        }
        if (i + 2 <= len) {
            NSString *two = [pattern substringWithRange:NSMakeRange(i, 2)];
            if ([two isEqualToString:@"SC"]) {
                [out appendString:axs_dialmate_quoteLiteral([axs_dialmate_shichenCharForHour(hour) stringByAppendingString:@"时"])];
                i += 2;
                continue;
            }
            if ([two isEqualToString:@"E1"]) {
                [out appendString:axs_dialmate_quoteLiteral(axs_dialmate_weekdayShortChar(date))];
                i += 2;
                continue;
            }
            if ([two isEqualToString:@"N1"] || [two isEqualToString:@"N2"] || [two isEqualToString:@"N4"]) {
                if (!loadedLunar) {
                    axs_dialmate_lunarParts(date, &lunarMonth, &lunarDay, &lunarZodiac);
                    loadedLunar = YES;
                }
                NSString *val = [two isEqualToString:@"N1"] ? lunarMonth
                              : ([two isEqualToString:@"N2"] ? lunarDay : lunarZodiac);
                [out appendString:axs_dialmate_quoteLiteral(val)];
                i += 2;
                continue;
            }
            if ([two isEqualToString:@"DL"]) {
                NSString *val = battery
                    ? [NSString stringWithFormat:@"%@%ldmA", battery.amperageMA > 0 ? @"+" : @"", (long)battery.amperageMA]
                    : @"";
                [out appendString:axs_dialmate_quoteLiteral(val)];
                i += 2;
                continue;
            }
            if ([two isEqualToString:@"DW"]) {
                NSString *val = (battery && battery.temperatureC > 0.1)
                    ? [NSString stringWithFormat:@"%.1f℃", battery.temperatureC]
                    : @"";
                [out appendString:axs_dialmate_quoteLiteral(val)];
                i += 2;
                continue;
            }
        }
        if (ch == 'N') {
            if (!loadedLunar) {
                axs_dialmate_lunarParts(date, &lunarMonth, &lunarDay, &lunarZodiac);
                loadedLunar = YES;
            }
            NSString *full = [NSString stringWithFormat:@"%@%@", lunarMonth ?: @"", lunarDay ?: @""];
            [out appendString:axs_dialmate_quoteLiteral(full)];
            i++;
            continue;
        }
        if (ch == 'a') {
            BOOL prevLetter = (i > 0) && axs_dialmate_isAsciiLetter([pattern characterAtIndex:i - 1]);
            BOOL nextLetter = (i + 1 < len) && axs_dialmate_isAsciiLetter([pattern characterAtIndex:i + 1]);
            if (!prevLetter && !nextLetter) {
                [out appendString:axs_dialmate_quoteLiteral(axs_dialmate_chinesePeriodForHour(hour))];
                i++;
                continue;
            }
        }
        [out appendFormat:@"%C", ch];
        i++;
    }
    return out;
}

static NSString *axs_dialmate_formatSingleLine(NSString *linePattern,
                                               NSDate *date,
                                               AxsDialMateBatterySnapshot *battery) {
    if (!linePattern.length) return @"";
    NSString *expanded = axs_dialmate_expandCustomTokens(linePattern, date, battery);
    static NSDateFormatter *formatter;
    static NSString *cachedFormat;
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        lock = [[NSLock alloc] init];
    });
    [lock lock];
    if (![cachedFormat isEqualToString:expanded]) {
        formatter.dateFormat = expanded;
        cachedFormat = [expanded copy];
    }
    NSString *result = [formatter stringFromDate:date];
    [lock unlock];
    return result ?: @"";
}

static NSString *axs_dialmate_formatMultiLine(NSString *pattern,
                                              NSDate *date,
                                              AxsDialMateBatterySnapshot *battery) {
    NSString *norm = axs_dialmate_normalizeTimeFormatNewlines(pattern);
    if ([norm rangeOfString:@"\n"].location == NSNotFound) {
        return axs_dialmate_formatSingleLine(norm, date, battery);
    }
    NSArray<NSString *> *lines = [norm componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *rendered = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSString *line in lines) {
        [rendered addObject:axs_dialmate_formatSingleLine(line, date, battery)];
    }
    return [rendered componentsJoinedByString:@"\n"];
}

static AxsDialMateTimeSegment *axs_dialmate_parseBraceSegment(NSString *body,
                                                              NSDate *date,
                                                              AxsDialMateBatterySnapshot *battery) {
    NSString *normalizedBody = [body stringByReplacingOccurrencesOfString:@"，" withString:@","];
    NSArray<NSString *> *parts = [normalizedBody componentsSeparatedByString:@","];
    NSString *fmt = nil;
    double fontSize = 0.0;
    double fontWeight = 0.0;
    BOOL hasWeight = NO;
    NSString *hexColor = nil;
    NSString *hexColor2 = nil;
    NSString *bgHexColor = nil;
    NSString *bgHexColor2 = nil;
    double kern = 0.0;
    BOOL hasKern = NO;
    double baselineOffset = 0.0;
    BOOL hasBaselineOffset = NO;
    NSInteger newlineCount = 0;

    for (NSString *rawPart in parts) {
        NSString *part = [rawPart stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!part.length) continue;
        NSRange eq = [part rangeOfString:@"="];
        if (eq.location == NSNotFound) {
            if (!fmt) fmt = part;
            continue;
        }
        NSString *k = [[part substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *v = [[part substringFromIndex:eq.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([k isEqualToString:@"格式"] || [k caseInsensitiveCompare:@"format"] == NSOrderedSame) {
            fmt = v;
        } else if ([k isEqualToString:@"大小"] || [k caseInsensitiveCompare:@"size"] == NSOrderedSame) {
            double sz = [v doubleValue];
            if (isfinite(sz) && sz >= 6.0 && sz <= 28.0) fontSize = sz;
        } else if ([k isEqualToString:@"加粗"] || [k caseInsensitiveCompare:@"weight"] == NSOrderedSame) {
            double w = [v doubleValue];
            if (isfinite(w)) {
                fontWeight = fmax(-1.0, fmin(1.0, w));
                hasWeight = YES;
            }
        } else if ([k isEqualToString:@"文字颜色"] || [k isEqualToString:@"颜色"] ||
                   [k caseInsensitiveCompare:@"color"] == NSOrderedSame) {
            hexColor = axs_dialmate_normalizedHexColor(v);
        } else if ([k isEqualToString:@"文字颜色二"] || [k caseInsensitiveCompare:@"color2"] == NSOrderedSame) {
            hexColor2 = axs_dialmate_normalizedHexColor(v);
        } else if ([k isEqualToString:@"背景颜色"] || [k caseInsensitiveCompare:@"bg"] == NSOrderedSame) {
            bgHexColor = axs_dialmate_normalizedHexColor(v);
        } else if ([k isEqualToString:@"背景颜色二"] || [k caseInsensitiveCompare:@"bg2"] == NSOrderedSame) {
            bgHexColor2 = axs_dialmate_normalizedHexColor(v);
        } else if ([k isEqualToString:@"字距"] || [k caseInsensitiveCompare:@"kern"] == NSOrderedSame) {
            double kv = [v doubleValue];
            if (isfinite(kv)) {
                kern = fmax(-5.0, fmin(10.0, kv));
                hasKern = YES;
            }
        } else if ([k isEqualToString:@"偏移"] || [k caseInsensitiveCompare:@"offset"] == NSOrderedSame) {
            double ov = [v doubleValue];
            if (isfinite(ov)) {
                baselineOffset = fmax(-20.0, fmin(20.0, ov));
                hasBaselineOffset = YES;
            }
        } else if ([k isEqualToString:@"换行"] || [k caseInsensitiveCompare:@"newline"] == NSOrderedSame) {
            NSInteger nl = [v integerValue];
            if (nl > 0) newlineCount += MIN(nl, 3);
        }
    }

    NSMutableString *text = [NSMutableString string];
    if (fmt.length) {
        [text appendString:axs_dialmate_formatMultiLine(fmt, date, battery)];
    }
    for (NSInteger i = 0; i < newlineCount; i++) {
        [text appendString:@"\n"];
    }
    if (!text.length) return nil;
    AxsDialMateTimeSegment *seg = [[AxsDialMateTimeSegment alloc] init];
    seg.text = text;
    seg.fontSize = fontSize;
    seg.fontWeight = fontWeight;
    seg.hasFontWeight = hasWeight;
    seg.hexColor = hexColor;
    seg.hexColor2 = hexColor2;
    seg.bgHexColor = bgHexColor;
    seg.bgHexColor2 = bgHexColor2;
    seg.kern = kern;
    seg.hasKern = hasKern;
    seg.baselineOffset = baselineOffset;
    seg.hasBaselineOffset = hasBaselineOffset;
    return seg;
}

NSArray<AxsDialMateTimeSegment *> *axs_dialmate_renderTimeSegments(
    NSDictionary *settings,
    NSDate *date,
    AxsDialMateBatterySnapshot *battery) {
    BOOL showTime = [settings[@"isShowTimeText"] isKindOfClass:[NSNumber class]] &&
                    [settings[@"isShowTimeText"] boolValue];
    if (!showTime) return nil;

    NSDate *now = date ?: [NSDate date];
    NSString *rawFormat = axs_dialmate_normalizeTimeFormatNewlines(axs_dialmate_resolveTimeFormat(settings));
    if (!rawFormat.length) return nil;

    // 不含电话助手花括号分段时，直接按多行自定义格式渲染。
    if ([rawFormat rangeOfString:@"{"].location == NSNotFound ||
        [rawFormat rangeOfString:@"}"].location == NSNotFound) {
        NSString *rendered = axs_dialmate_formatMultiLine(rawFormat, now, battery);
        if (!rendered.length) return nil;
        AxsDialMateTimeSegment *seg = [[AxsDialMateTimeSegment alloc] init];
        seg.text = rendered;
        return @[seg];
    }

    NSMutableArray<AxsDialMateTimeSegment *> *segments = [NSMutableArray array];
    NSUInteger pos = 0;
    NSUInteger len = rawFormat.length;
    while (pos < len) {
        NSRange open = [rawFormat rangeOfString:@"{" options:0 range:NSMakeRange(pos, len - pos)];
        if (open.location == NSNotFound) {
            NSString *tail = [rawFormat substringFromIndex:pos];
            NSString *rendered = axs_dialmate_formatMultiLine(tail, now, battery);
            if (rendered.length) {
                AxsDialMateTimeSegment *seg = [[AxsDialMateTimeSegment alloc] init];
                seg.text = rendered;
                [segments addObject:seg];
            }
            break;
        }
        if (open.location > pos) {
            NSString *between = [rawFormat substringWithRange:NSMakeRange(pos, open.location - pos)];
            NSString *rendered = axs_dialmate_formatMultiLine(between, now, battery);
            if (rendered.length) {
                AxsDialMateTimeSegment *seg = [[AxsDialMateTimeSegment alloc] init];
                seg.text = rendered;
                [segments addObject:seg];
            }
        }
        NSRange close = [rawFormat rangeOfString:@"}" options:0
                                           range:NSMakeRange(open.location + 1, len - (open.location + 1))];
        if (close.location == NSNotFound) {
            NSString *rest = [rawFormat substringFromIndex:open.location];
            NSString *rendered = axs_dialmate_formatMultiLine(rest, now, battery);
            if (rendered.length) {
                AxsDialMateTimeSegment *seg = [[AxsDialMateTimeSegment alloc] init];
                seg.text = rendered;
                [segments addObject:seg];
            }
            break;
        }
        NSString *body = [rawFormat substringWithRange:NSMakeRange(open.location + 1, close.location - open.location - 1)];
        AxsDialMateTimeSegment *seg = axs_dialmate_parseBraceSegment(body, now, battery);
        if (seg) [segments addObject:seg];
        pos = close.location + 1;
    }
    return segments.count ? segments : nil;
}

NSString *axs_dialmate_formatRichTimePlainText(
    NSDictionary *settings,
    NSDate *date,
    AxsDialMateBatterySnapshot *battery) {
    NSArray<AxsDialMateTimeSegment *> *segments = axs_dialmate_renderTimeSegments(settings, date, battery);
    if (!segments.count) return nil;
    NSMutableString *out = [NSMutableString string];
    for (AxsDialMateTimeSegment *seg in segments) {
        [out appendString:seg.text];
    }
    return out.length ? out : nil;
}

#if TARGET_OS_IPHONE
NSAttributedString *axs_dialmate_formatRichTimeAttributedString(
    NSDictionary *settings,
    NSDate *date,
    AxsDialMateBatterySnapshot *battery,
    UIFont *defaultFont,
    UIColor *defaultColor,
    BOOL *isMultiLineOut,
    BOOL *hasCustomStyleOut) {
    return axs_dialmate_formatRichTimeAttributedStringForStyle(
        settings, date, battery, defaultFont, defaultColor, NO, isMultiLineOut, hasCustomStyleOut);
}

NSAttributedString *axs_dialmate_formatRichTimeAttributedStringForStyle(
    NSDictionary *settings,
    NSDate *date,
    AxsDialMateBatterySnapshot *battery,
    UIFont *defaultFont,
    UIColor *defaultColor,
    BOOL isLightContent,
    BOOL *isMultiLineOut,
    BOOL *hasCustomStyleOut) {
    NSArray<AxsDialMateTimeSegment *> *segments = axs_dialmate_renderTimeSegments(settings, date, battery);
    if (!segments.count) return nil;

    BOOL multiLine = NO;
    BOOL hasCustomStyle = NO;
    for (AxsDialMateTimeSegment *seg in segments) {
        if ([seg.text rangeOfString:@"\n"].location != NSNotFound) multiLine = YES;
        if (seg.fontSize > 0.0 || seg.hasFontWeight || seg.hexColor.length || seg.hexColor2.length ||
            seg.bgHexColor.length || seg.bgHexColor2.length || seg.hasKern || seg.hasBaselineOffset) {
            hasCustomStyle = YES;
        }
    }
    if (isMultiLineOut) *isMultiLineOut = multiLine;
    if (hasCustomStyleOut) *hasCustomStyleOut = hasCustomStyle;

    double customSpacing = axs_dialmate_clampedDouble(settings, @"timeLineSpacing", 0.0, -6.0, 10.0);
    NSInteger alignCode = [settings[@"timeAlignment"] isKindOfClass:[NSNumber class]]
        ? [settings[@"timeAlignment"] integerValue] : 1;

    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.alignment = (alignCode == 0) ? NSTextAlignmentLeft
                   : ((alignCode == 2) ? NSTextAlignmentRight : NSTextAlignmentCenter);
    para.lineBreakMode = NSLineBreakByClipping;
    if (multiLine) {
        para.lineSpacing = customSpacing;
        para.lineHeightMultiple = 0.88;
    }

    CGFloat singleLineSize = defaultFont ? defaultFont.pointSize : 15.0;
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
    NSUInteger lineIndex = 0;

    void (^appendPiece)(NSString *, AxsDialMateTimeSegment *, NSUInteger) =
        ^(NSString *piece, AxsDialMateTimeSegment *seg, NSUInteger pieceLine) {
            if (!piece.length) return;
            CGFloat defaultLineSize = multiLine ? (pieceLine == 0 ? 13.0 : 8.5) : singleLineSize;
            CGFloat size = seg.fontSize > 0.0 ? seg.fontSize : defaultLineSize;
            UIFontWeight defaultWeight = (multiLine && pieceLine > 0) ? UIFontWeightMedium : UIFontWeightBold;
            UIFontWeight weight = seg.hasFontWeight ? (UIFontWeight)seg.fontWeight : defaultWeight;
            UIFont *font = [UIFont monospacedDigitSystemFontOfSize:size weight:weight];

            NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithDictionary:@{
                NSFontAttributeName: font,
                NSParagraphStyleAttributeName: para,
            }];

            // 支持电话助手双色自适应（文字颜色 / 文字颜色二）。
            NSString *chosenHex = isLightContent ? (seg.hexColor2.length ? seg.hexColor2 : seg.hexColor)
                                                 : (seg.hexColor.length ? seg.hexColor : seg.hexColor2);
            if (chosenHex.length) {
                double r = 0, g = 0, b = 0;
                if (axs_dialmate_parseHexColor(chosenHex, &r, &g, &b)) {
                    attrs[NSForegroundColorAttributeName] = [UIColor colorWithRed:r green:g blue:b alpha:1.0];
                }
            } else if (defaultColor) {
                attrs[NSForegroundColorAttributeName] = defaultColor;
            }

            NSString *chosenBg = isLightContent ? (seg.bgHexColor2.length ? seg.bgHexColor2 : seg.bgHexColor)
                                                : (seg.bgHexColor.length ? seg.bgHexColor : seg.bgHexColor2);
            if (chosenBg.length) {
                double r = 0, g = 0, b = 0;
                if (axs_dialmate_parseHexColor(chosenBg, &r, &g, &b)) {
                    attrs[NSBackgroundColorAttributeName] = [UIColor colorWithRed:r green:g blue:b alpha:0.92];
                }
            }

            if (seg.hasKern) {
                attrs[NSKernAttributeName] = @(seg.kern);
            }
            if (seg.hasBaselineOffset) {
                attrs[NSBaselineOffsetAttributeName] = @(seg.baselineOffset);
            }
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:piece attributes:attrs]];
        };

    for (AxsDialMateTimeSegment *seg in segments) {
        if ([seg.text rangeOfString:@"\n"].location == NSNotFound) {
            appendPiece(seg.text, seg, lineIndex);
            continue;
        }
        NSArray<NSString *> *parts = [seg.text componentsSeparatedByString:@"\n"];
        for (NSUInteger i = 0; i < parts.count; i++) {
            NSString *part = parts[i];
            if (part.length) {
                appendPiece(part, seg, lineIndex);
            }
            if (i + 1 < parts.count) {
                appendPiece(@"\n", seg, lineIndex);
                lineIndex++;
            }
        }
    }
    return attr.length ? attr : nil;
}
#endif
