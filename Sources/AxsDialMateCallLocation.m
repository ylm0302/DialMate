#import "AxsDialMateCallLocation.h"
#import "AxsDialMateConfig.h"
#import "AxsDialMateGuardDatabase.h"
#import "AxsDialMateLocationLookup.h"

static CNKCallParticipantLabelDescriptor *axs_dialmate_cloneDescriptor(CNKCallParticipantLabelDescriptor *descriptor) {
    if ([descriptor respondsToSelector:@selector(copyWithZone:)]) {
        return [(id)descriptor copy];
    }
    Class cls = [descriptor class];
    CNKCallParticipantLabelDescriptor *clone = nil;
    if ([cls instancesRespondToSelector:@selector(initWithString:)]) {
        NSString *first = ([descriptor respondsToSelector:@selector(strings)] && descriptor.strings.count)
            ? descriptor.strings.firstObject : @"";
        clone = [[cls alloc] initWithString:first ?: @""];
    } else {
        clone = [[cls alloc] init];
    }
    if (!clone) return nil;
    if ([descriptor respondsToSelector:@selector(strings)] &&
        [clone respondsToSelector:@selector(setStrings:)]) {
        clone.strings = descriptor.strings;
    }
    if ([descriptor respondsToSelector:@selector(layoutState)] &&
        [clone respondsToSelector:@selector(setLayoutState:)]) {
        clone.layoutState = descriptor.layoutState;
    }
    if ([descriptor respondsToSelector:@selector(isDynamic)] &&
        [clone respondsToSelector:@selector(setIsDynamic:)]) {
        clone.isDynamic = descriptor.isDynamic;
    }
    if ([descriptor respondsToSelector:@selector(localizedSenderIdentity)] &&
        [clone respondsToSelector:@selector(setLocalizedSenderIdentity:)]) {
        clone.localizedSenderIdentity = descriptor.localizedSenderIdentity;
    }
    return clone;
}

static NSString *axs_dialmate_appendMissingParts(NSString *base, NSArray<NSString *> *extraParts) {
    if (!extraParts.count) return base;
    NSMutableArray<NSString *> *toAppend = [NSMutableArray array];
    for (NSString *part in extraParts) {
        if (!base.length || ![base containsString:part]) {
            [toAppend addObject:part];
        }
    }
    if (!toAppend.count) return base;
    NSString *extra = [toAppend componentsJoinedByString:@" · "];
    return base.length ? [NSString stringWithFormat:@"%@ · %@", base, extra] : extra;
}

CNKCallParticipantLabelDescriptor *axs_dialmate_locationDescriptor(
    CNKCallParticipantLabelDescriptor *descriptor, TUCall *call) {
    return axs_dialmate_locationDescriptorForBanner(descriptor, call, NO);
}

CNKCallParticipantLabelDescriptor *axs_dialmate_locationDescriptorForBanner(
    CNKCallParticipantLabelDescriptor *descriptor, TUCall *call, BOOL isBanner) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isShowLocation" defaultValue:YES] ||
        ![call respondsToSelector:@selector(handle)] ||
        !descriptor) return descriptor;

    TUHandle *handle = call.handle;
    if (![handle respondsToSelector:@selector(value)]) return descriptor;
    NSString *number = handle.value;
    if (![number isKindOfClass:NSString.class]) return descriptor;
    NSString *location = axs_dialmate_locationForNumber(number);
    BOOL guardHit = NO;
    AxsDialMateGuardMatch *guardMatch = axs_dialmate_cachedGuardLookup(number, &guardHit);
    if (!guardHit) {
        guardMatch = axs_dialmate_lookupGuardNumber(number);
    }
    NSString *guardLabel = guardMatch.label;

    NSMutableArray<NSString *> *extraParts = [NSMutableArray array];
    if (location.length) [extraParts addObject:location];
    if (guardLabel.length && (!location.length || ![location containsString:guardLabel])) {
        [extraParts addObject:guardLabel];
    }
    if (!extraParts.count) return descriptor;

    BOOL canSetSecondary = [descriptor respondsToSelector:@selector(setSecondaryString:)];
    BOOL canSetStrings = isBanner && [descriptor respondsToSelector:@selector(setStrings:)];
    if (!canSetSecondary && !canSetStrings) return descriptor;

    NSString *secondary = [descriptor respondsToSelector:@selector(secondaryString)] ? descriptor.secondaryString : nil;
    NSString *combinedSecondary = canSetSecondary ? axs_dialmate_appendMissingParts(secondary, extraParts) : secondary;
    BOOL secondaryChanged = canSetSecondary && combinedSecondary.length &&
                            (!secondary || ![combinedSecondary isEqualToString:secondary]);

    NSArray<NSString *> *updatedStrings = nil;
    BOOL stringsChanged = NO;
    if (canSetStrings) {
        // 来电小窗口（Banner）会隐藏 secondaryInfoLabel，仅渲染 descriptor.strings 到 statusLabel，
        // 参照电话助手实现直接将归属地与管家标记写入 descriptor.strings。
        NSArray<NSString *> *origStrings = [descriptor respondsToSelector:@selector(strings)] ? descriptor.strings : nil;
        if ([origStrings isKindOfClass:[NSArray class]] && origStrings.count > 0) {
            NSMutableArray<NSString *> *mapped = [NSMutableArray arrayWithCapacity:origStrings.count];
            for (id obj in origStrings) {
                if (![obj isKindOfClass:[NSString class]]) {
                    [mapped addObject:obj];
                    continue;
                }
                NSString *raw = (NSString *)obj;
                NSString *merged = axs_dialmate_appendMissingParts(raw, extraParts);
                if (![merged isEqualToString:raw]) stringsChanged = YES;
                [mapped addObject:merged ?: raw];
            }
            updatedStrings = mapped;
        } else {
            updatedStrings = @[[extraParts componentsJoinedByString:@" · "]];
            stringsChanged = YES;
        }
    }

    if (!secondaryChanged && !stringsChanged) return descriptor;

    // 复制后补充信息，避免污染系统缓存或参与者之间共享的描述对象。
    CNKCallParticipantLabelDescriptor *updated = axs_dialmate_cloneDescriptor(descriptor);
    if (!updated) {
        if (secondaryChanged) descriptor.secondaryString = combinedSecondary;
        if (stringsChanged) descriptor.strings = updatedStrings;
        return descriptor;
    }
    if (secondaryChanged) updated.secondaryString = combinedSecondary;
    if (stringsChanged) updated.strings = updatedStrings;
    return updated;
}
