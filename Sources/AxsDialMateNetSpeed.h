#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

BOOL axs_dialmate_readInterfaceBytes(uint64_t *rxOut, uint64_t *txOut);
NSString *axs_dialmate_formatBytesPerSecond(double bytesPerSec);
NSString *axs_dialmate_formatBytesPerSecondWithSuffix(double bytesPerSec, BOOL includePerSecond);
NSString * _Nullable axs_dialmate_formatNetSpeed(NSDictionary * _Nullable settings,
                                                 double downBytesPerSec,
                                                 double upBytesPerSec);

#ifdef __cplusplus
}
#endif

@interface AxsDialMateNetSpeedMonitor : NSObject
@property (nonatomic, readonly) double downBytesPerSec;
@property (nonatomic, readonly) double upBytesPerSec;
- (void)axs_dialmate_sample;
- (void)axs_dialmate_reset;
@end

NS_ASSUME_NONNULL_END
