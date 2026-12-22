#pragma once

#import <Foundation/Foundation.h>

static inline BOOL axs_dialmate_unknownPartStringContainsAny(NSString *haystack,
                                                             NSString *const *needles,
                                                             size_t count) {
    if (!haystack.length) return NO;
    for (size_t i = 0; i < count; i++) {
        NSString *needle = needles[i];
        if (needle.length && [haystack rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static inline BOOL axs_dialmate_isExcludedNonRepairIdentifier(NSString *value) {
    if (![value isKindOfClass:[NSString class]] || !value.length) return NO;
    static NSString *const kExcluded[] = {
        @"softwareupdate",
        @"software_update",
        @"software-update",
        @"mobileasset",
        @"ota",
        @"appleid",
        @"icloud",
        @"account",
        @"findmy",
        @"backup",
        @"wallet",
        @"applepay",
        @"screentime",
        @"warranty",
        @"applecare",
        @"newdeviceoutreach",
        @"com.apple.ndo"
    };
    return axs_dialmate_unknownPartStringContainsAny(value, kExcluded, sizeof(kExcluded) / sizeof(kExcluded[0]));
}

static inline BOOL axs_dialmate_stringMatchesUnknownPartIdentifier(NSString *value) {
    if (![value isKindOfClass:[NSString class]] || !value.length) return NO;
    if (axs_dialmate_isExcludedNonRepairIdentifier(value)) return NO;

    static NSString *const kStrong[] = {
        @"corerepair",
        @"mobilerepair",
        @"nongenuine",
        @"non-genuine",
        @"non_genuine",
        @"unknownpart",
        @"unknown_part",
        @"unknown.part",
        @"unknown-part",
        @"repairhistory",
        @"repair_history",
        @"repair.history",
        @"partsandservice",
        @"partservice",
        @"batteryrepair",
        @"displayrepair",
        @"camerarepair",
        @"faceidrepair",
        @"truedepthrepair",
        @"com.apple.repair",
        @"com.apple.followup.repair",
        @"systemhealth",
        @"crunongenuine",
        @"component_group",
        @"importantdisplay",
        @"importantbattery",
        @"importantcamera"
    };
    if (axs_dialmate_unknownPartStringContainsAny(value, kStrong, sizeof(kStrong) / sizeof(kStrong[0]))) {
        return YES;
    }

    if ([value rangeOfString:@"repair" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        static NSString *const kPartQualifiers[] = {
            @"battery", @"display", @"screen", @"camera", @"faceid", @"truedepth",
            @"part", @"component", @"genuine", @"unverified", @"calib", @"history", @"service"
        };
        return axs_dialmate_unknownPartStringContainsAny(
            value, kPartQualifiers, sizeof(kPartQualifiers) / sizeof(kPartQualifiers[0]));
    }
    return NO;
}

static inline BOOL axs_dialmate_stringMatchesUnknownPartText(NSString *value) {
    if (![value isKindOfClass:[NSString class]] || !value.length) return NO;
    static NSString *const kPhrases[] = {
        @"未知部件",
        @"部件和服务历史记录",
        @"部件和服务历史",
        @"部件与维修历史",
        @"重要电池信息",
        @"重要显示屏信息",
        @"重要摄像头信息",
        @"重要相机信息",
        @"无法验证此 iPhone",
        @"无法验证此iPhone",
        @"非正品",
        @"unknown part",
        @"important battery message",
        @"important display message",
        @"important camera message",
        @"unable to verify this iphone",
        @"non-genuine",
        @"parts and service history"
    };
    return axs_dialmate_unknownPartStringContainsAny(value, kPhrases, sizeof(kPhrases) / sizeof(kPhrases[0]));
}

static inline NSString *axs_dialmate_safeStringFromSelector(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id value = [obj performSelector:sel];
#pragma clang diagnostic pop
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static inline BOOL axs_dialmate_isUnknownPartFollowUpItem(id item) {
    if (!item) return NO;
    SEL idSelectors[] = {
        @selector(clientIdentifier),
        @selector(uniqueIdentifier),
        @selector(groupIdentifier),
        @selector(typeIdentifier),
        @selector(categoryIdentifier),
        @selector(collectionIdentifier),
        @selector(bundleIconName)
    };
    for (size_t i = 0; i < sizeof(idSelectors) / sizeof(idSelectors[0]); i++) {
        NSString *val = axs_dialmate_safeStringFromSelector(item, idSelectors[i]);
        if (axs_dialmate_stringMatchesUnknownPartIdentifier(val)) return YES;
    }

    NSString *title = axs_dialmate_safeStringFromSelector(item, @selector(title));
    if (axs_dialmate_stringMatchesUnknownPartText(title)) return YES;

    NSString *info = axs_dialmate_safeStringFromSelector(item, @selector(informativeText));
    if (axs_dialmate_stringMatchesUnknownPartText(info)) return YES;

    return NO;
}

static inline NSArray *axs_dialmate_filterUnknownPartFollowUpItems(NSArray *items, NSUInteger *removedOut) {
    if (![items isKindOfClass:[NSArray class]] || !items.count) {
        if (removedOut) *removedOut = 0;
        return items;
    }
    NSMutableArray *kept = nil;
    NSUInteger removed = 0;
    for (id item in items) {
        if (axs_dialmate_isUnknownPartFollowUpItem(item)) {
            if (!kept) {
                kept = [NSMutableArray arrayWithCapacity:items.count];
                NSUInteger idx = [items indexOfObjectIdenticalTo:item];
                if (idx != NSNotFound && idx > 0) {
                    [kept addObjectsFromArray:[items subarrayWithRange:NSMakeRange(0, idx)]];
                }
            }
            removed++;
        } else if (kept) {
            [kept addObject:item];
        }
    }
    if (removedOut) *removedOut = removed;
    return kept ? [kept copy] : items;
}

static NSString *const AxsDialMateUnknownPartKey = @"isHiddenUnknownPart";
static const char *const AxsDialMatePrefsBadgeStateNotify = "com.nelson.dialmate.prefsBadgeState";
static const uint64_t AxsDialMatePrefsBadgeStateValidMask = (1ULL << 63);
static const uint64_t AxsDialMatePrefsBadgeValueMask = 0x7fffffffULL;
