#import "AxsDialMateNetSpeed.h"
#import <ifaddrs.h>
#import <net/if.h>
#import <string.h>

BOOL axs_dialmate_readInterfaceBytes(uint64_t *rxOut, uint64_t *txOut) {
    struct ifaddrs *addrs = NULL;
    if (getifaddrs(&addrs) != 0 || !addrs) return NO;
    uint64_t rx = 0;
    uint64_t tx = 0;
    for (struct ifaddrs *cur = addrs; cur != NULL; cur = cur->ifa_next) {
        if (!cur->ifa_addr || cur->ifa_addr->sa_family != AF_LINK || !cur->ifa_data) continue;
        if (!(cur->ifa_flags & IFF_UP) || (cur->ifa_flags & IFF_LOOPBACK)) continue;
        const char *name = cur->ifa_name;
        if (!name) continue;
        if (strncmp(name, "en", 2) == 0 || strncmp(name, "pdp_ip", 6) == 0) {
            const struct if_data *data = (const struct if_data *)cur->ifa_data;
            rx += data->ifi_ibytes;
            tx += data->ifi_obytes;
        }
    }
    freeifaddrs(addrs);
    if (rxOut) *rxOut = rx;
    if (txOut) *txOut = tx;
    return YES;
}

NSString *axs_dialmate_formatBytesPerSecondWithSuffix(double bytesPerSec, BOOL includePerSecond) {
    if (bytesPerSec < 0 || !isfinite(bytesPerSec)) bytesPerSec = 0;
    NSString *suffix = includePerSecond ? @"/s" : @"";
    double kb = bytesPerSec / 1024.0;
    if (kb >= 1024.0 * 1024.0) {
        return [NSString stringWithFormat:@"%.1fG%@", kb / (1024.0 * 1024.0), suffix];
    }
    if (kb >= 1024.0) {
        return [NSString stringWithFormat:@"%.1fM%@", kb / 1024.0, suffix];
    }
    // 仿照电话助手风格：固定保留 1 位小数 K/s（如 0.0K/s、18.0K/s、804.6K/s），不跳动 B/K 单位。
    return [NSString stringWithFormat:@"%.1fK%@", kb, suffix];
}

NSString *axs_dialmate_formatBytesPerSecond(double bytesPerSec) {
    return axs_dialmate_formatBytesPerSecondWithSuffix(bytesPerSec, YES);
}

static void axs_dialmate_parseSpeedPrefixes(NSDictionary *settings, NSString **upPrefixOut, NSString **downPrefixOut) {
    NSString *upP = @"";
    NSString *downP = @"";
    id raw = settings[@"speedPrefix"];
    if ([raw isKindOfClass:[NSString class]]) {
        NSString *normalized = [(NSString *)raw stringByReplacingOccurrencesOfString:@"，" withString:@","];
        NSArray<NSString *> *parts = [normalized componentsSeparatedByString:@","];
        if (parts.count >= 2) {
            upP = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            downP = [parts[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        } else if (parts.count == 1) {
            downP = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    if (upPrefixOut) *upPrefixOut = upP;
    if (downPrefixOut) *downPrefixOut = downP;
}

NSString *axs_dialmate_formatNetSpeed(NSDictionary *settings,
                                      double downBytesPerSec,
                                      double upBytesPerSec) {
    BOOL enabled = [settings[@"isStateSpeed"] isKindOfClass:[NSNumber class]] &&
                   [settings[@"isStateSpeed"] boolValue];
    if (!enabled) return nil;
    BOOL showUp = ![settings[@"isShowUpSpeed"] isKindOfClass:[NSNumber class]] ||
                  [settings[@"isShowUpSpeed"] boolValue];
    BOOL hideWhenIdle = [settings[@"isNoSpeedHidden"] isKindOfClass:[NSNumber class]] &&
                        [settings[@"isNoSpeedHidden"] boolValue];
    BOOL doubleLine = [settings[@"isSpeedDoubleLine"] isKindOfClass:[NSNumber class]] &&
                      [settings[@"isSpeedDoubleLine"] boolValue];
    // speedFormatStyle: 0/2 = 0.0K/s（默认，仿电话助手）, 1 = 0.0K
    NSInteger fmtStyle = [settings[@"speedFormatStyle"] isKindOfClass:[NSNumber class]]
        ? [settings[@"speedFormatStyle"] integerValue] : 0;
    BOOL includePerSec = (fmtStyle != 1);

    if (downBytesPerSec < 0 || !isfinite(downBytesPerSec)) downBytesPerSec = 0;
    if (upBytesPerSec < 0 || !isfinite(upBytesPerSec)) upBytesPerSec = 0;
    if (hideWhenIdle && downBytesPerSec < 102.4 && (!showUp || upBytesPerSec < 102.4)) {
        return nil;
    }

    NSString *upPrefix = @"";
    NSString *downPrefix = @"";
    axs_dialmate_parseSpeedPrefixes(settings, &upPrefix, &downPrefix);

    NSString *downStr = [NSString stringWithFormat:@"%@%@",
                         downPrefix,
                         axs_dialmate_formatBytesPerSecondWithSuffix(downBytesPerSec, includePerSec)];
    if (!showUp) return downStr;

    NSString *upStr = [NSString stringWithFormat:@"%@%@",
                       upPrefix,
                       axs_dialmate_formatBytesPerSecondWithSuffix(upBytesPerSec, includePerSec)];
    // 仿照电话助手顺序：上传在前、下载在后（如 "18.0K/s 804.6K/s" 或双行显示）。
    return [NSString stringWithFormat:@"%@%@%@", upStr, doubleLine ? @"\n" : @" ", downStr];
}

@interface AxsDialMateNetSpeedMonitor ()
@property (nonatomic) BOOL hasBaseline;
@property (nonatomic) uint64_t lastRx;
@property (nonatomic) uint64_t lastTx;
@property (nonatomic) NSTimeInterval lastTimestamp;
@property (nonatomic) double downBytesPerSec;
@property (nonatomic) double upBytesPerSec;
@end

@implementation AxsDialMateNetSpeedMonitor

- (void)axs_dialmate_reset {
    self.hasBaseline = NO;
    self.downBytesPerSec = 0;
    self.upBytesPerSec = 0;
}

- (void)axs_dialmate_sample {
    uint64_t rx = 0, tx = 0;
    if (!axs_dialmate_readInterfaceBytes(&rx, &tx)) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!self.hasBaseline) {
        self.hasBaseline = YES;
        self.lastRx = rx;
        self.lastTx = tx;
        self.lastTimestamp = now;
        self.downBytesPerSec = 0;
        self.upBytesPerSec = 0;
        return;
    }
    NSTimeInterval dt = now - self.lastTimestamp;
    if (dt < 0.2) return;
    uint64_t dRx = (rx >= self.lastRx) ? (rx - self.lastRx) : 0;
    uint64_t dTx = (tx >= self.lastTx) ? (tx - self.lastTx) : 0;
    self.downBytesPerSec = (double)dRx / dt;
    self.upBytesPerSec = (double)dTx / dt;
    self.lastRx = rx;
    self.lastTx = tx;
    self.lastTimestamp = now;
}

@end
