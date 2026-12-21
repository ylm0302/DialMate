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

CNKCallParticipantLabelDescriptor *axs_dialmate_locationDescriptor(
    CNKCallParticipantLabelDescriptor *descriptor, TUCall *call) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    if (![config axs_dialmate_isEnabled] ||
        ![config axs_dialmate_flagForKey:@"isShowLocation" defaultValue:YES] ||
        ![call respondsToSelector:@selector(handle)] ||
        ![descriptor respondsToSelector:@selector(setSecondaryString:)]) return descriptor;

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

    NSString *secondary = descriptor.secondaryString;
    NSMutableArray<NSString *> *toAppend = [NSMutableArray array];
    for (NSString *part in extraParts) {
        if (!secondary.length || ![secondary containsString:part]) {
            [toAppend addObject:part];
        }
    }
    if (!toAppend.count) return descriptor;

    NSString *extra = [toAppend componentsJoinedByString:@" · "];
    NSString *combined = secondary.length ? [NSString stringWithFormat:@"%@ · %@", secondary, extra] : extra;
    // 复制后补充信息，避免污染系统缓存或参与者之间共享的描述对象。
    CNKCallParticipantLabelDescriptor *updated = axs_dialmate_cloneDescriptor(descriptor);
    if (!updated) {
        descriptor.secondaryString = combined;
        return descriptor;
    }
    updated.secondaryString = combined;
    return updated;
}
