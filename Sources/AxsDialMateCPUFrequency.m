#import "AxsDialMateCPUFrequency.h"
#import <dlfcn.h>

static struct {
    CFDictionaryRef (*copyChannels)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
    CFTypeRef (*createSubscription)(CFAllocatorRef, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
    CFDictionaryRef (*createSamples)(CFTypeRef, CFDictionaryRef, CFTypeRef);
    CFDictionaryRef (*createDelta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    int (*iterate)(CFDictionaryRef, int (^)(CFDictionaryRef));
    CFStringRef (*channelName)(CFDictionaryRef);
    int (*stateCount)(CFDictionaryRef);
    CFStringRef (*stateName)(CFDictionaryRef, int);
    int64_t (*stateResidency)(CFDictionaryRef, int);
} AxsDialMateIOReport;

static BOOL axs_dialmate_loadIOReport(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL);
        if (!library) return;
        AxsDialMateIOReport.copyChannels = dlsym(library, "IOReportCopyChannelsInGroup");
        AxsDialMateIOReport.createSubscription = dlsym(library, "IOReportCreateSubscription");
        AxsDialMateIOReport.createSamples = dlsym(library, "IOReportCreateSamples");
        AxsDialMateIOReport.createDelta = dlsym(library, "IOReportCreateSamplesDelta");
        AxsDialMateIOReport.iterate = dlsym(library, "IOReportIterate");
        AxsDialMateIOReport.channelName = dlsym(library, "IOReportChannelGetChannelName");
        AxsDialMateIOReport.stateCount = dlsym(library, "IOReportStateGetCount");
        AxsDialMateIOReport.stateName = dlsym(library, "IOReportStateGetNameForIndex");
        AxsDialMateIOReport.stateResidency = dlsym(library, "IOReportStateGetResidency");
        available = AxsDialMateIOReport.copyChannels && AxsDialMateIOReport.createSubscription &&
            AxsDialMateIOReport.createSamples && AxsDialMateIOReport.createDelta && AxsDialMateIOReport.iterate &&
            AxsDialMateIOReport.channelName && AxsDialMateIOReport.stateCount && AxsDialMateIOReport.stateName &&
            AxsDialMateIOReport.stateResidency;
    });
    return available;
}

static NSInteger axs_dialmate_reportedMHz(NSString *state) {
    if (!state.length) return 0;
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"([0-9]+(?:\\.[0-9]+)?)\\s*(ghz|mhz|khz|hz)\\b"
            options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    NSTextCheckingResult *match = [pattern firstMatchInString:state options:0 range:NSMakeRange(0, state.length)];
    double mhz;
    if (match) {
        mhz = [[state substringWithRange:[match rangeAtIndex:1]] doubleValue];
        NSString *unit = [[state substringWithRange:[match rangeAtIndex:2]] lowercaseString];
        if ([unit isEqualToString:@"ghz"]) mhz *= 1000;
        else if ([unit isEqualToString:@"khz"]) mhz /= 1000;
        else if ([unit isEqualToString:@"hz"]) mhz /= 1000000;
    } else {
        NSScanner *scanner = [NSScanner scannerWithString:state];
        // 只有纯数值且处于频率范围内时才解释为 MHz，P0/P1 等档位编号不能直接换算。
        if (![scanner scanDouble:&mhz] || !scanner.isAtEnd) return 0;
    }
    return isfinite(mhz) && mhz >= 100 && mhz <= 5000 ? (NSInteger)llround(mhz) : 0;
}

static NSArray<NSNumber *> *axs_dialmate_decodePerformanceTable(NSData *table) {
    if (![table isKindOfClass:NSData.class] || !table.length || table.length % 8 || table.length > 8 * 64) return nil;
    NSMutableArray<NSNumber *> *frequencies = [NSMutableArray arrayWithCapacity:table.length / 8];
    uint32_t previousHz = 0;
    // 每个小端记录包含一项频率和电压。保留频率的硬件档位顺序。
    for (NSUInteger offset = 0; offset < table.length; offset += 8) {
        uint32_t frequencyHz = 0;
        [table getBytes:&frequencyHz range:NSMakeRange(offset, sizeof(frequencyHz))];
        frequencyHz = CFSwapInt32LittleToHost(frequencyHz);
        if (frequencyHz < 100000000 || frequencyHz <= previousHz) return nil;
        [frequencies addObject:@((NSInteger)llround(frequencyHz / 1000000.0))];
        previousHz = frequencyHz;
    }
    return frequencies;
}

static NSArray<NSNumber *> *axs_dialmate_performanceFrequencyTable(void) {
    static NSArray<NSNumber *> *frequencies;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
        if (!library) return;
        uint32_t (*entryFromPath)(uint32_t, const char *) = dlsym(library, "IORegistryEntryFromPath");
        CFTypeRef (*createProperty)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t) = dlsym(library, "IORegistryEntryCreateCFProperty");
        int (*releaseEntry)(uint32_t) = dlsym(library, "IOObjectRelease");
        if (!entryFromPath || !createProperty || !releaseEntry) return;
        uint32_t pmgr = entryFromPath(0, "IODeviceTree:/arm-io/pmgr");
        if (!pmgr) return;
        id table = CFBridgingRelease(createProperty(pmgr, CFSTR("voltage-states5-sram"), kCFAllocatorDefault, 0));
        releaseEntry(pmgr);
        frequencies = axs_dialmate_decodePerformanceTable(table);
    });
    return frequencies;
}

static NSInteger axs_dialmate_frequencyForState(NSString *name, NSArray<NSNumber *> *table, int state, int stateCount) {
    NSInteger mhz = axs_dialmate_reportedMHz(name);
    if (mhz > 0) return mhz;
    NSString *label = name.uppercaseString;
    if ([label isEqualToString:@"IDLE"] || [label isEqualToString:@"DOWN"] ||
        [label isEqualToString:@"OFF"] || [label hasPrefix:@"SLEEP"]) return 0;
    // PCPU 驻留通道在频率档位之前记录一个空闲状态。只在档数与硬件表一致时映射。
    if (state <= 0 || state >= stateCount || stateCount - 1 != (NSInteger)table.count) return 0;
    return table[(NSUInteger)state - 1].integerValue;
}

@implementation AxsDialMateCPUFrequency {
    CFTypeRef _subscription;
    CFDictionaryRef _channels;
    CFDictionaryRef _previousSample;
    BOOL _didTrySubscribe;
}

- (void)dealloc {
    if (_previousSample) CFRelease(_previousSample);
    if (_channels) CFRelease(_channels);
    if (_subscription) CFRelease(_subscription);
}

- (NSInteger)axs_dialmate_sampleMHz {
    if (!_didTrySubscribe) {
        _didTrySubscribe = YES;
        if (!axs_dialmate_loadIOReport()) return 0;
        for (NSString *group in @[@"CPU Core Performance States", @"CPU Performance States"]) {
            CFDictionaryRef available = AxsDialMateIOReport.copyChannels(CFSTR("CPU Stats"),
                (__bridge CFStringRef)group, 0, 0, 0);
            if (!available) continue;
            CFMutableDictionaryRef channels = CFDictionaryCreateMutableCopy(NULL, 0, available);
            CFRelease(available);
            if (!channels) continue;
            CFMutableDictionaryRef subscribed = NULL;
            CFTypeRef subscription = AxsDialMateIOReport.createSubscription(NULL, channels, &subscribed, 0, NULL);
            CFRelease(channels);
            if (subscription && subscribed) {
                _subscription = subscription;
                _channels = subscribed;
                break;
            }
            if (subscription) CFRelease(subscription);
            if (subscribed) CFRelease(subscribed);
        }
    }
    if (!_subscription) return 0;
    CFDictionaryRef current = AxsDialMateIOReport.createSamples(_subscription, _channels, NULL);
    CFDictionaryRef delta = _previousSample && current ? AxsDialMateIOReport.createDelta(_previousSample, current, NULL) : NULL;
    if (_previousSample) CFRelease(_previousSample);
    _previousSample = current;
    if (!delta) return 0;

    __block NSInteger peakMHz = 0;
    AxsDialMateIOReport.iterate(delta, ^int(CFDictionaryRef channel) {
        NSString *name = (__bridge NSString *)AxsDialMateIOReport.channelName(channel);
        if (![name hasPrefix:@"PCPU"] && ![name hasPrefix:@"P-Cluster"]) return 0;
        NSArray<NSNumber *> *table = [name hasPrefix:@"PCPU"] ? axs_dialmate_performanceFrequencyTable() : nil;
        int count = AxsDialMateIOReport.stateCount(channel);
        if (count <= 0 || count > 256) return 0;
        for (int state = 0; state < count; state++) {
            if (AxsDialMateIOReport.stateResidency(channel, state) <= 0) continue;
            NSString *stateName = (__bridge NSString *)AxsDialMateIOReport.stateName(channel, state);
            peakMHz = MAX(peakMHz, axs_dialmate_frequencyForState(stateName, table, state, count));
        }
        return 0;
    });
    CFRelease(delta);
    return peakMHz;
}

@end
