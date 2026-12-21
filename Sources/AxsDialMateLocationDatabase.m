#import "AxsDialMateLocationDatabase.h"
#import "AxsDialMateNumberSearch.h"

static uint16_t axs_dialmate_read16(const uint8_t *bytes, NSUInteger offset) {
    return (uint16_t)bytes[offset] | ((uint16_t)bytes[offset + 1] << 8);
}

static uint32_t axs_dialmate_read32(const uint8_t *bytes, NSUInteger offset) {
    return (uint32_t)axs_dialmate_read16(bytes, offset) |
           ((uint32_t)axs_dialmate_read16(bytes, offset + 2) << 16);
}

static NSString *axs_dialmate_internationalLocationForDigits(NSString *digits) {
    if (!digits.length) return nil;
    static NSDictionary<NSString *, NSString *> *codes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        codes = @{
            @"852": @"中国香港",
            @"853": @"中国澳门",
            @"886": @"中国台湾",
            @"1":   @"美国/加拿大",
            @"7":   @"俄罗斯/哈萨克斯坦",
            @"20":  @"埃及",
            @"27":  @"南非",
            @"30":  @"希腊",
            @"31":  @"荷兰",
            @"32":  @"比利时",
            @"33":  @"法国",
            @"34":  @"西班牙",
            @"36":  @"匈牙利",
            @"39":  @"意大利",
            @"40":  @"罗马尼亚",
            @"41":  @"瑞士",
            @"43":  @"奥地利",
            @"44":  @"英国",
            @"45":  @"丹麦",
            @"46":  @"瑞典",
            @"47":  @"挪威",
            @"48":  @"波兰",
            @"49":  @"德国",
            @"52":  @"墨西哥",
            @"54":  @"阿根廷",
            @"55":  @"巴西",
            @"56":  @"智利",
            @"60":  @"马来西亚",
            @"61":  @"澳大利亚",
            @"62":  @"印度尼西亚",
            @"63":  @"菲律宾",
            @"64":  @"新西兰",
            @"65":  @"新加坡",
            @"66":  @"泰国",
            @"81":  @"日本",
            @"82":  @"韩国",
            @"84":  @"越南",
            @"90":  @"土耳其",
            @"91":  @"印度",
            @"92":  @"巴基斯坦",
            @"95":  @"缅甸",
            @"351": @"葡萄牙",
            @"353": @"爱尔兰",
            @"358": @"芬兰",
            @"380": @"乌克兰",
            @"420": @"捷克",
            @"850": @"朝鲜",
            @"855": @"柬埔寨",
            @"856": @"老挝",
            @"880": @"孟加拉国",
            @"966": @"沙特阿拉伯",
            @"971": @"阿联酋",
            @"972": @"以色列",
            @"976": @"蒙古",
        };
    });
    for (NSUInteger len = MIN((NSUInteger)3, digits.length); len >= 1; len--) {
        NSString *prefix = [digits substringToIndex:len];
        NSString *country = codes[prefix];
        if (country.length) return country;
    }
    return @"境外号码";
}

static NSString *axs_dialmate_stripDomesticCarrierPrefixes(NSString *digits) {
    if (digits.length <= 11) return digits;
    static NSArray<NSString *> *prefixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 常见运营商 IP/副号前缀（参照电话助手默认忽略前缀及三大运营商 IP 拨号前缀）。
        prefixes = @[@"125831", @"125832", @"125833", @"125834", @"125835",
                     @"125836", @"125837", @"125838", @"125839", @"125830",
                     @"17951", @"17909", @"17911", @"17901", @"12593", @"10193"];
    });
    for (NSString *prefix in prefixes) {
        if ([digits hasPrefix:prefix]) {
            NSString *rest = [digits substringFromIndex:prefix.length];
            if (rest.length >= 7) return rest;
        }
    }
    return digits;
}

static BOOL axs_dialmate_isAllDigits(NSString *str) {
    if (!str.length) return NO;
    for (NSUInteger i = 0; i < str.length; i++) {
        unichar ch = [str characterAtIndex:i];
        if (ch < '0' || ch > '9') return NO;
    }
    return YES;
}

static uint32_t axs_dialmate_pow10(NSUInteger n) {
    static const uint32_t table[] = {1, 10, 100, 1000, 10000};
    return n < 5 ? table[n] : 10000;
}

@interface AxsDialMateLocationDatabase ()
@property (nonatomic, strong) NSData *data;
@property (nonatomic) NSUInteger keysOffset;
@property (nonatomic) NSUInteger indexesOffset;
@property (nonatomic) NSUInteger recordsOffset;
@property (nonatomic) NSUInteger stringsOffset;
@property (nonatomic) NSUInteger stringsLength;
@property (nonatomic) NSUInteger keyCount;
@property (nonatomic) NSUInteger recordCapacity;
@property (nonatomic, strong) NSCache<NSString *, NSString *> *cache;
@end

@implementation AxsDialMateLocationDatabase

- (instancetype)initWithData:(NSData *)data {
    if (data.length < 100) return nil;
    const uint8_t *bytes = data.bytes;
    if (memcmp(bytes, "KD\x01\x00", 4) ||
        axs_dialmate_read16(bytes, 60) != 2 || axs_dialmate_read16(bytes, 62) != 8) return nil;
    NSUInteger keys = axs_dialmate_read32(bytes, 68);
    NSUInteger keysLength = axs_dialmate_read32(bytes, 72);
    NSUInteger indexes = axs_dialmate_read32(bytes, 76);
    NSUInteger indexesLength = axs_dialmate_read32(bytes, 80);
    NSUInteger records = axs_dialmate_read32(bytes, 92);
    NSUInteger strings = axs_dialmate_read32(bytes, 84);
    NSUInteger stringsLength = axs_dialmate_read32(bytes, 88);
    if (keys < 100 || !keysLength || keysLength % 2 ||
        indexes != keys + keysLength || indexesLength != keysLength * 4 ||
        records != indexes + indexesLength || strings < records ||
        strings > data.length || !stringsLength || stringsLength > data.length - strings) return nil;

    NSUInteger count = keysLength / 2;
    NSUInteger capacity = (strings - records) / 4;
    for (NSUInteger i = 0; i < count; i++) {
        uint16_t key = axs_dialmate_read16(bytes, keys + i * 2);
        if (i && key <= axs_dialmate_read16(bytes, keys + (i - 1) * 2)) return nil;
        NSUInteger offset = indexes + i * 8;
        uint16_t first = axs_dialmate_read16(bytes, offset);
        uint16_t last = axs_dialmate_read16(bytes, offset + 2);
        uint32_t reference = axs_dialmate_read32(bytes, offset + 4);
        if (last < first) return nil;
        NSUInteger size = (NSUInteger)last - first + 1;
        NSUInteger recordIndex = reference >> 1;
        if (recordIndex > capacity || size > capacity - recordIndex) return nil;
    }
    self = [super init];
    if (self) {
        // 直接保留只读 mmap NSData（避免触发堆拷贝）。
        _data = [data isKindOfClass:[NSMutableData class]] ? [data copy] : data;
        _keysOffset = keys;
        _indexesOffset = indexes;
        _recordsOffset = records;
        _stringsOffset = strings;
        _stringsLength = stringsLength;
        _keyCount = count;
        _recordCapacity = capacity;
        _cache = [[NSCache alloc] init];
        _cache.countLimit = 1024;
    }
    return self;
}

- (NSString *)axs_dialmate_stringAtOffset:(NSUInteger)offset {
    if (offset >= self.stringsLength) return nil;
    const char *start = (const char *)self.data.bytes + self.stringsOffset + offset;
    const char *end = memchr(start, 0, self.stringsLength - offset);
    if (!end || end == start) return nil;
    NSString *raw = [[NSString alloc] initWithBytes:start length:(NSUInteger)(end - start) encoding:NSUTF8StringEncoding];
    if (!raw.length) return nil;
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length ? trimmed : nil;
}

- (NSString *)axs_dialmate_recordStringAtIndex:(NSUInteger)recordIndex {
    if (recordIndex >= self.recordCapacity) return nil;
    const uint8_t *bytes = self.data.bytes;
    NSUInteger offset = self.recordsOffset + recordIndex * 4;
    NSString *region = [self axs_dialmate_stringAtOffset:axs_dialmate_read16(bytes, offset)];
    NSString *carrier = [self axs_dialmate_stringAtOffset:axs_dialmate_read16(bytes, offset + 2)];
    if (!region.length) return nil;
    if (carrier.length) {
        return [NSString stringWithFormat:@"%@ · %@", region, carrier];
    }
    return region;
}

- (NSInteger)axs_dialmate_indexForKey:(uint16_t)key {
    const uint8_t *bytes = self.data.bytes;
    NSUInteger low = 0, high = self.keyCount;
    while (low < high) {
        NSUInteger mid = low + (high - low) / 2;
        uint16_t candidate = axs_dialmate_read16(bytes, self.keysOffset + mid * 2);
        if (candidate < key) low = mid + 1;
        else high = mid;
    }
    if (low < self.keyCount && axs_dialmate_read16(bytes, self.keysOffset + low * 2) == key) {
        return (NSInteger)low;
    }
    return -1;
}

- (NSString *)axs_dialmate_lookupDigits:(NSString *)digits areaCodeMode:(BOOL)areaCodeMode {
    if (!digits.length || !axs_dialmate_isAllDigits(digits)) return nil;
    const uint8_t *bytes = self.data.bytes;
    uint32_t expectedFlag = areaCodeMode ? 1U : 0U;

    // KD\x01\x00 格式中所有 key 均以哨兵位 '1' 开头（长度 2~4 位数字 -> key 范围 100~19999）。
    // 优先匹配更长前缀（如 4 位区号/号段/子局号），再退回更短前缀（如 3 位/2 位区号或特服号）。
    for (NSUInteger prefixLen = MIN((NSUInteger)4, digits.length); prefixLen >= 2; prefixLen--) {
        // 非区号模式下的 3 位前缀（110/119/120/122/114 等）仅精确匹配 3 位短号，避免误伤更长号码。
        if (!areaCodeMode && prefixLen == 3 && digits.length != 3) continue;
        uint32_t prefixVal = (uint32_t)[[digits substringToIndex:prefixLen] intValue];
        uint32_t key32 = axs_dialmate_pow10(prefixLen) + prefixVal;
        if (key32 > UINT16_MAX) continue;
        NSInteger keyIdx = [self axs_dialmate_indexForKey:(uint16_t)key32];
        if (keyIdx < 0) continue;

        NSUInteger offset = self.indexesOffset + (NSUInteger)keyIdx * 8;
        uint16_t first = axs_dialmate_read16(bytes, offset);
        uint16_t last = axs_dialmate_read16(bytes, offset + 2);
        uint32_t reference = axs_dialmate_read32(bytes, offset + 4);
        if ((reference & 1U) != expectedFlag) continue;

        NSUInteger baseRecord = reference >> 1;
        NSString *remaining = [digits substringFromIndex:prefixLen];

        // 优先尝试最长的后缀匹配（最多 4 位，例如 1380+0138 或 1008+611 或 05952+20），跳过稀疏空记录。
        NSUInteger maxSuffixLen = MIN((NSUInteger)4, remaining.length);
        for (NSUInteger suffixLen = maxSuffixLen; suffixLen >= 1; suffixLen--) {
            uint32_t sufVal = (uint32_t)[[remaining substringToIndex:suffixLen] intValue];
            uint32_t sufKey = axs_dialmate_pow10(suffixLen) + sufVal;
            if (sufKey >= first && sufKey <= last) {
                NSString *hit = [self axs_dialmate_recordStringAtIndex:(baseRecord + (sufKey - first))];
                if (hit.length) return hit;
            }
        }

        // first == 0 表示该前缀存在无后缀兜底记录（例如 4008、110、010、0571、05953）。
        if (first == 0) {
            NSString *hit = [self axs_dialmate_recordStringAtIndex:baseRecord];
            if (hit.length) return hit;
        }
    }
    return nil;
}

- (NSString *)axs_dialmate_locationForNumber:(NSString *)number {
    NSString *normalized = axs_dialmate_normalizedNumber(number);
    if (!normalized.length) return nil;

    NSString *cached = [self.cache objectForKey:normalized];
    if (cached) return cached.length ? cached : nil;

    NSString *result = nil;
    NSString *national = normalized;
    BOOL fromChinaIntl = NO;

    // 1. 处理国际号码前缀：区分中国 (+86 / 0086) 与境外国家/地区号码。
    if ([national hasPrefix:@"+"]) {
        NSString *afterPlus = [national substringFromIndex:1];
        if ([afterPlus hasPrefix:@"86"] && afterPlus.length > 2) {
            national = [afterPlus substringFromIndex:2];
            fromChinaIntl = YES;
        } else {
            result = axs_dialmate_internationalLocationForDigits(afterPlus);
        }
    } else if ([national hasPrefix:@"00"]) {
        NSString *after00 = [national substringFromIndex:2];
        if ([after00 hasPrefix:@"86"] && after00.length > 2) {
            national = [after00 substringFromIndex:2];
            fromChinaIntl = YES;
        } else if (after00.length > 0) {
            result = axs_dialmate_internationalLocationForDigits(after00);
        }
    } else if ([national hasPrefix:@"861"] && national.length == 13) {
        // 部分 VoLTE / CallKit 来电会省略 '+' 直接下发 861xxxxxxxxxx。
        national = [national substringFromIndex:2];
        fromChinaIntl = YES;
    }

    if (!result.length && national.length) {
        national = axs_dialmate_stripDomesticCarrierPrefixes(national);

        // 漫游或部分交换机来电会在 11 位手机号前多加一个 '0'（如 013800138000）。
        if (national.length == 12 && [national hasPrefix:@"01"] && ![national hasPrefix:@"010"]) {
            unichar second = [national characterAtIndex:2];
            if (second >= '3' && second <= '9') {
                national = [national substringFromIndex:1];
            }
        }

        if ([national hasPrefix:@"0"] && ![national hasPrefix:@"00"]) {
            NSString *withoutZero = [national substringFromIndex:1];
            result = [self axs_dialmate_lookupDigits:withoutZero areaCodeMode:YES];
        } else {
            // 先按非区号模式查询（手机号、10086/10010/10000、95xxx、400x、110/123xx、106xx、96xxx）。
            result = [self axs_dialmate_lookupDigits:national areaCodeMode:NO];
            // 若来自 +86/0086 且去掉国家码后未补 0 的固话（如 +861088888888、+8657188888888），再按区号模式查询。
            if (!result.length && fromChinaIntl && national.length >= 6) {
                result = [self axs_dialmate_lookupDigits:national areaCodeMode:YES];
            }
            // 常见特服/企业号兜底（phonedata 未单独收录的 800 / 400）。
            if (!result.length) {
                if ([national hasPrefix:@"800"] && national.length == 10) {
                    result = @"800免费电话";
                } else if ([national hasPrefix:@"400"] && national.length == 10) {
                    result = @"400企业热线";
                }
            }
        }
    }

    [self.cache setObject:(result ?: @"") forKey:normalized];
    return result;
}

@end
