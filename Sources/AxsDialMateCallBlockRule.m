#import "AxsDialMateCallBlockRule.h"
#import "AxsDialMateNumberSearch.h"

static BOOL axs_dialmate_dictFlag(NSDictionary *settings, NSString *key, BOOL defaultValue) {
    id value = settings[key];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : defaultValue;
}

static NSString *axs_dialmate_dictString(NSDictionary *settings, NSString *key) {
    id value = settings[key];
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : @"";
}

static NSString *axs_dialmate_canonicalComparableNumber(NSString *number) {
    NSString *normalized = axs_dialmate_normalizedNumber(number);
    if (!normalized.length) return nil;
    if ([normalized hasPrefix:@"+86"] || [normalized hasPrefix:@"0086"]) {
        NSString *national = [normalized substringFromIndex:[normalized hasPrefix:@"+"] ? 3 : 4];
        if (!national.length) return nil;
        if (national.length == 11 && [national hasPrefix:@"1"]) return national;
        if (![national hasPrefix:@"0"] && national.length >= 9 && national.length <= 11) {
            return [@"0" stringByAppendingString:national];
        }
        return national;
    }
    return normalized;
}

NSArray<NSString *> *axs_dialmate_parseRuleList(NSString *text) {
    if (![text isKindOfClass:[NSString class]] || !text.length) return @[];
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@",，、;；\r\n"];
    NSArray<NSString *> *parts = [text componentsSeparatedByCharactersInSet:separators];
    NSMutableArray<NSString *> *rules = [NSMutableArray array];
    for (NSString *raw in parts) {
        NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!trimmed.length) continue;
        BOOL wildcard = [trimmed hasSuffix:@"*"];
        NSString *body = wildcard ? [trimmed substringToIndex:trimmed.length - 1] : trimmed;
        NSString *normalized = axs_dialmate_canonicalComparableNumber(body);
        if (!normalized.length) continue;
        [rules addObject:wildcard ? [normalized stringByAppendingString:@"*"] : normalized];
    }
    return rules;
}

BOOL axs_dialmate_numberMatchesRuleList(NSString *number, NSString *ruleList) {
    NSString *canonical = axs_dialmate_canonicalComparableNumber(number);
    NSString *rawNormalized = axs_dialmate_normalizedNumber(number);
    if (!canonical.length && !rawNormalized.length) return NO;
    for (NSString *rule in axs_dialmate_parseRuleList(ruleList)) {
        if ([rule hasSuffix:@"*"]) {
            NSString *prefix = [rule substringToIndex:rule.length - 1];
            if (!prefix.length) continue;
            if ((canonical.length && [canonical hasPrefix:prefix]) ||
                (rawNormalized.length && [rawNormalized hasPrefix:prefix])) {
                return YES;
            }
        } else {
            if ((canonical.length && [canonical isEqualToString:rule]) ||
                (rawNormalized.length && [rawNormalized isEqualToString:rule])) {
                return YES;
            }
        }
    }
    return NO;
}

BOOL axs_dialmate_isUnknownNumber(NSString *number) {
    if (![number isKindOfClass:[NSString class]]) return YES;
    NSString *trimmed = [number stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return YES;
    NSString *lower = [trimmed lowercaseString];
    if ([lower isEqualToString:@"unknown"] || [lower isEqualToString:@"anonymous"] ||
        [lower isEqualToString:@"private"] || [lower isEqualToString:@"restricted"] ||
        [lower isEqualToString:@"blocked"] || [lower isEqualToString:@"未知"] ||
        [lower isEqualToString:@"未知号码"] || [lower isEqualToString:@"隐藏号码"]) {
        return YES;
    }
    return axs_dialmate_normalizedNumber(trimmed) == nil;
}

BOOL axs_dialmate_isOverseasNumber(NSString *number) {
    NSString *normalized = axs_dialmate_normalizedNumber(number);
    if (!normalized.length) return NO;
    if ([normalized hasPrefix:@"+"]) {
        return ![normalized hasPrefix:@"+86"];
    }
    if ([normalized hasPrefix:@"00"]) {
        return ![normalized hasPrefix:@"0086"];
    }
    return NO;
}

BOOL axs_dialmate_isVoIPPrefixNumber(NSString *number) {
    NSString *canonical = axs_dialmate_canonicalComparableNumber(number);
    if (!canonical.length) return NO;
    // 国内常见虚拟运营商号段（170/171/162/165/167）与 8 位及以上 95 外呼网络电话号段。
    if (canonical.length == 11) {
        if ([canonical hasPrefix:@"170"] || [canonical hasPrefix:@"171"] ||
            [canonical hasPrefix:@"162"] || [canonical hasPrefix:@"165"] ||
            [canonical hasPrefix:@"167"]) {
            return YES;
        }
    }
    if (canonical.length >= 8 && [canonical hasPrefix:@"95"]) {
        NSString *p3 = [canonical substringToIndex:3];
        if ([p3 isEqualToString:@"950"] || [p3 isEqualToString:@"951"] ||
            [p3 isEqualToString:@"952"] || [p3 isEqualToString:@"954"] ||
            [p3 isEqualToString:@"957"] || [p3 isEqualToString:@"958"] ||
            [p3 isEqualToString:@"959"]) {
            return YES;
        }
    }
    return NO;
}

static BOOL axs_dialmate_labelContainsAny(NSString *lowerLabel, NSArray<NSString *> *keywords) {
    if (!lowerLabel.length) return NO;
    for (NSString *kw in keywords) {
        if ([lowerLabel containsString:kw]) return YES;
    }
    return NO;
}

AxsDialMateBlockReason axs_dialmate_classifyGuardLabel(NSString *guardLabel,
                                                       NSDictionary *settings,
                                                       BOOL blockedByGuard) {
    NSString *lower = [guardLabel isKindOfClass:[NSString class]] ? guardLabel.lowercaseString : @"";

    if (lower.length > 0) {
        if (axs_dialmate_dictFlag(settings, @"isHookJR", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"金融", @"贷款", @"网贷", @"借贷", @"催收", @"信用卡",
                                                   @"股票", @"证券", @"理财", @"投资", @"期货", @"套现", @"pos"])) {
            return AxsDialMateBlockReasonFinance;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookZP", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"诈骗", @"欺诈", @"骗子", @"钓鱼", @"反诈", @"高危", @"scam", @"fraud"])) {
            return AxsDialMateBlockReasonScam;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookZJ", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"中介", @"房产", @"置业", @"售楼", @"楼盘", @"租房", @"二手房", @"装修"])) {
            return AxsDialMateBlockReasonAgent;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookBX", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"保险", @"车险", @"寿险", @"续保", @"人保", @"太保", @"泰康"])) {
            return AxsDialMateBlockReasonInsurance;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookGG", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"广告", @"推销", @"营销", @"推广", @"促销", @"卖课", @"培训", @"微商", @"招商", @"猎头", @"外呼"])) {
            return AxsDialMateBlockReasonAd;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookWLDH", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"网络电话", @"虚拟号", @"虚拟运营", @"voip", @"ip电话", @"呼死你", @"高频外呼", @"机器人"])) {
            return AxsDialMateBlockReasonVoIP;
        }
        if (axs_dialmate_dictFlag(settings, @"isHookSaoRao", NO) &&
            axs_dialmate_labelContainsAny(lower, @[@"骚扰", @"响一声", @"恶意", @"垃圾", @"拉黑", @"黑名单", @"投诉", @"spam", @"harass"])) {
            return AxsDialMateBlockReasonHarassment;
        }
    }

    if (blockedByGuard && axs_dialmate_dictFlag(settings, @"isHookSaoRao", NO)) {
        return AxsDialMateBlockReasonHarassment;
    }

    return AxsDialMateBlockReasonNone;
}

AxsDialMateBlockReason axs_dialmate_evaluateCallBlockWithGuardLabel(NSDictionary *settings,
                                                                    NSString *number,
                                                                    BOOL incoming,
                                                                    BOOL outgoing,
                                                                    BOOL emergency,
                                                                    BOOL knownContact,
                                                                    NSString *guardLabel,
                                                                    BOOL blockedByGuard) {
    if (!incoming || outgoing || emergency) return AxsDialMateBlockReasonNone;
    if (!axs_dialmate_dictFlag(settings, @"enabled", NO) ||
        !axs_dialmate_dictFlag(settings, @"isLanJieHook", NO)) {
        return AxsDialMateBlockReasonNone;
    }

    NSString *whitelist = axs_dialmate_dictString(settings, @"whitelist");
    if (whitelist.length && axs_dialmate_numberMatchesRuleList(number, whitelist)) {
        return AxsDialMateBlockReasonNone;
    }

    NSString *blocklist = axs_dialmate_dictString(settings, @"blocklist");
    if (blocklist.length && axs_dialmate_numberMatchesRuleList(number, blocklist)) {
        return AxsDialMateBlockReasonBlocklist;
    }

    if (axs_dialmate_dictFlag(settings, @"isHookWZHM", NO) && axs_dialmate_isUnknownNumber(number)) {
        return AxsDialMateBlockReasonUnknownNumber;
    }

    if (axs_dialmate_dictFlag(settings, @"isHookJWInCall", NO) && axs_dialmate_isOverseasNumber(number)) {
        return AxsDialMateBlockReasonOverseas;
    }

    AxsDialMateBlockReason guardReason = axs_dialmate_classifyGuardLabel(guardLabel, settings, blockedByGuard);
    if (guardReason != AxsDialMateBlockReasonNone) {
        return guardReason;
    }

    if (axs_dialmate_dictFlag(settings, @"isHookWLDH", NO) && !knownContact &&
        axs_dialmate_isVoIPPrefixNumber(number)) {
        return AxsDialMateBlockReasonVoIP;
    }

    if (axs_dialmate_dictFlag(settings, @"isHookContact", NO) && !knownContact) {
        return AxsDialMateBlockReasonNonContact;
    }

    return AxsDialMateBlockReasonNone;
}

AxsDialMateBlockReason axs_dialmate_evaluateCallBlock(NSDictionary *settings,
                                                      NSString *number,
                                                      BOOL incoming,
                                                      BOOL outgoing,
                                                      BOOL emergency,
                                                      BOOL knownContact) {
    return axs_dialmate_evaluateCallBlockWithGuardLabel(
        settings, number, incoming, outgoing, emergency, knownContact, nil, NO);
}

NSString *axs_dialmate_blockReasonTitle(AxsDialMateBlockReason reason) {
    switch (reason) {
        case AxsDialMateBlockReasonBlocklist:     return @"命中黑名单";
        case AxsDialMateBlockReasonUnknownNumber: return @"未知或隐藏号码";
        case AxsDialMateBlockReasonOverseas:      return @"境外来电";
        case AxsDialMateBlockReasonNonContact:    return @"非联系人来电";
        case AxsDialMateBlockReasonHarassment:    return @"骚扰电话";
        case AxsDialMateBlockReasonAgent:         return @"中介电话";
        case AxsDialMateBlockReasonFinance:       return @"金融诈骗";
        case AxsDialMateBlockReasonAd:            return @"广告骚扰";
        case AxsDialMateBlockReasonScam:          return @"诈骗电话";
        case AxsDialMateBlockReasonInsurance:     return @"保险骚扰";
        case AxsDialMateBlockReasonVoIP:          return @"网络电话";
        case AxsDialMateBlockReasonNone:
        default:                                  return @"放行";
    }
}
