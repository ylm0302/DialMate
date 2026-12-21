#import "AxsDialMateNumberSearch.h"

static BOOL axs_dialmate_isIgnorableFormatChar(unichar ch) {
    // 忽略空格、连字符、括号、点以及 iOS 通讯录/通话记录中常见的 Unicode 双向控制符与零宽字符。
    if (ch == '-' || ch == '(' || ch == ')' || ch == '.' || ch == 0x00A0 || ch == 0x00AD ||
        (ch >= 0x200B && ch <= 0x200F) ||
        (ch >= 0x2010 && ch <= 0x2015) ||
        ch == 0x2212 ||
        (ch >= 0x202A && ch <= 0x202E) ||
        ch == 0x2060 ||
        (ch >= 0x2066 && ch <= 0x2069) ||
        ch == 0xFEFF) {
        return YES;
    }
    return NO;
}

NSString *axs_dialmate_normalizedNumber(NSString *value) {
    if (![value isKindOfClass:[NSString class]] || !value.length) return nil;
    NSString *folded = [value stringByFoldingWithOptions:NSWidthInsensitiveSearch
                                                 locale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    NSMutableString *number = [NSMutableString string];
    NSCharacterSet *spacing = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger digits = 0;
    for (NSUInteger index = 0; index < folded.length; index++) {
        unichar character = [folded characterAtIndex:index];
        if (character >= '0' && character <= '9') {
            [number appendFormat:@"%C", character];
            digits++;
        } else if (character == '+' && number.length == 0) {
            [number appendString:@"+"];
        } else if ((character == ',' || character == ';' || character == '#' ||
                    character == 'p' || character == 'P' || character == 'w' || character == 'W') &&
                   digits >= 3) {
            // 遇到分机号/拨号停顿符时截断，保留主号码以正确匹配归属地。
            break;
        } else if (![spacing characterIsMember:character] &&
                   !axs_dialmate_isIgnorableFormatChar(character)) {
            return nil;
        }
    }
    return digits > 0 && digits <= 20 ? number : nil;
}

NSString *axs_dialmate_landlineLocation(NSString *value) {
    NSString *number = axs_dialmate_normalizedNumber(value);
    if ([number hasPrefix:@"+86"]) {
        number = [@"0" stringByAppendingString:[number substringFromIndex:3]];
    } else if ([number hasPrefix:@"0086"]) {
        number = [@"0" stringByAppendingString:[number substringFromIndex:4]];
    } else if (![number hasPrefix:@"0"] || [number hasPrefix:@"00"]) {
        return nil;
    }

    // 仅使用明确的地理区号，部分区号覆盖多个城市。
    static NSDictionary<NSString *, NSString *> *areas;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        areas = @{@"010": @"北京", @"020": @"广州等", @"021": @"上海",
                  @"022": @"天津", @"023": @"重庆", @"024": @"沈阳等",
                  @"025": @"南京", @"027": @"武汉等", @"028": @"成都等",
                  @"029": @"西安等", @"0571": @"杭州", @"0773": @"桂林",
                  @"0871": @"昆明"};
    });

    NSUInteger areaLength = [number hasPrefix:@"01"] || [number hasPrefix:@"02"] ? 3 : 4;
    if (number.length < areaLength + 7 || number.length > areaLength + 8) return nil;
    NSString *areaCode = [number substringToIndex:areaLength];
    NSString *area = areas[areaCode];
    return area ? [NSString stringWithFormat:@"%@（%@）", area, areaCode] : nil;
}

NSArray<NSString *> *axs_dialmate_t9NameKeys(NSString *name) {
    NSString *latin = [name stringByApplyingTransform:NSStringTransformMandarinToLatin reverse:NO] ?: name;
    latin = [latin stringByFoldingWithOptions:(NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch)
                                     locale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    latin = [latin lowercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    static const char digits[] = "22233344455566677778889999";
    NSMutableString *full = [NSMutableString string];
    NSMutableString *initials = [NSMutableString string];
    BOOL beginsWord = YES;
    for (NSUInteger index = 0; index < latin.length; index++) {
        unichar letter = [latin characterAtIndex:index];
        if (letter < 'a' || letter > 'z') {
            beginsWord = YES;
            continue;
        }
        char digit = digits[letter - 'a'];
        [full appendFormat:@"%c", digit];
        if (beginsWord) {
            [initials appendFormat:@"%c", digit];
            beginsWord = NO;
        }
    }
    if (full.length == 0) return @[];
    return [full isEqualToString:initials] ? @[full] : @[full, initials];
}

@interface AxsDialMateT9Entry ()
@property (nonatomic, readonly, copy) NSArray<NSString *> *nameKeys;
@property (nonatomic, readonly, copy) NSString *localNumber;
@end

@implementation AxsDialMateT9Entry

- (instancetype)initWithName:(NSString *)name displayNumber:(NSString *)displayNumber
                     nameKeys:(NSArray<NSString *> *)nameKeys {
    NSString *dialNumber = axs_dialmate_normalizedNumber(displayNumber);
    if (!dialNumber) return nil;
    self = [super init];
    if (self) {
        _name = [name copy];
        _displayNumber = [displayNumber copy];
        _dialNumber = [dialNumber copy];
        _nameKeys = [nameKeys copy];
        _localNumber = _dialNumber;
        BOOL internationalChina = [_dialNumber hasPrefix:@"+86"] || [_dialNumber hasPrefix:@"0086"];
        if (internationalChina) {
            NSUInteger prefixLength = [_dialNumber hasPrefix:@"+"] ? 3 : 4;
            NSString *national = [_dialNumber substringFromIndex:prefixLength];
            if (national.length == 11 && [national hasPrefix:@"1"]) {
                _localNumber = national;
            } else if (axs_dialmate_landlineLocation(_dialNumber)) {
                _localNumber = [@"0" stringByAppendingString:national];
            }
        }
    }
    return self;
}

@end

NSString *axs_dialmate_completedNumber(AxsDialMateT9Entry *entry, NSString *query) {
    NSString *number = axs_dialmate_normalizedNumber(query);
    if (!number) return nil;
    for (NSString *candidate in @[entry.dialNumber, entry.localNumber]) {
        if ([candidate hasPrefix:number]) return candidate;
    }
    for (NSString *prefix in @[@"+86", @"0086"]) {
        if ([number hasPrefix:[prefix stringByAppendingString:@"1"]] &&
            entry.localNumber.length == 11 && [entry.localNumber hasPrefix:@"1"]) {
            NSString *candidate = [prefix stringByAppendingString:entry.localNumber];
            if ([candidate hasPrefix:number]) return candidate;
        }
    }
    return nil;
}

AxsDialMateT9Entry *axs_dialmate_bestPhoneMatch(NSArray<AxsDialMateT9Entry *> *entries, NSString *query) {
    NSString *number = axs_dialmate_normalizedNumber(query);
    if (!number) return nil;

    NSString *mobile = number;
    if ([number hasPrefix:@"+861"]) mobile = [number substringFromIndex:3];
    else if ([number hasPrefix:@"00861"]) mobile = [number substringFromIndex:4];

    AxsDialMateT9Entry *firstPrefix = nil;
    for (AxsDialMateT9Entry *entry in entries) {
        if ([entry.dialNumber isEqualToString:number] || [entry.localNumber isEqualToString:mobile]) {
            return entry;
        }
        if (!firstPrefix && ([entry.dialNumber hasPrefix:number] || [entry.localNumber hasPrefix:mobile])) {
            firstPrefix = entry;
        }
    }
    return firstPrefix;
}

NSArray<AxsDialMateT9Entry *> *axs_dialmate_searchContacts(
    NSArray<AxsDialMateT9Entry *> *entries, NSString *query, NSUInteger limit) {
    NSString *number = axs_dialmate_normalizedNumber(query);
    if (!number || limit == 0) return @[];
    NSMutableArray<AxsDialMateT9Entry *> *exact = [NSMutableArray array];
    NSMutableArray<AxsDialMateT9Entry *> *prefix = [NSMutableArray array];
    NSMutableArray<AxsDialMateT9Entry *> *names = [NSMutableArray array];
    for (AxsDialMateT9Entry *entry in entries) {
        if ([entry.dialNumber isEqualToString:number] || [entry.localNumber isEqualToString:number]) {
            [exact addObject:entry];
            if (exact.count == limit) return exact;
        } else if ([entry.dialNumber hasPrefix:number] || [entry.localNumber hasPrefix:number]) {
            if (prefix.count < limit) [prefix addObject:entry];
        } else if (names.count < limit) {
            for (NSString *key in entry.nameKeys) {
                if ([key hasPrefix:number]) {
                    [names addObject:entry];
                    break;
                }
            }
        }
    }
    for (NSArray<AxsDialMateT9Entry *> *bucket in @[prefix, names]) {
        NSUInteger count = MIN(limit - exact.count, bucket.count);
        [exact addObjectsFromArray:[bucket subarrayWithRange:NSMakeRange(0, count)]];
    }
    return exact;
}
