#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateBatterySnapshot : NSObject
@property (nonatomic, readonly) NSInteger percentage;
@property (nonatomic, readonly) NSInteger amperageMA;
@property (nonatomic, readonly) double voltageV;
@property (nonatomic, readonly) double powerW;
@property (nonatomic, readonly) double temperatureC;
@property (nonatomic, readonly) NSInteger cycleCount;
@property (nonatomic, readonly) NSInteger designCapacity;
@property (nonatomic, readonly) NSInteger nominalCapacity;
@property (nonatomic, readonly) NSInteger rawMaxCapacity;
@property (nonatomic, readonly) NSInteger rawCurrentCapacity;
@property (nonatomic, readonly) NSInteger timeToFullMinutes;
@property (nonatomic, readonly) NSInteger adapterWatts;
@property (nonatomic, readonly) double adapterVoltageV;
@property (nonatomic, readonly) double adapterCurrentA;
@property (nonatomic, copy, readonly, nullable) NSString *adapterName;
@property (nonatomic, readonly) double healthPercent;
@property (nonatomic, readonly) BOOL charging;
@property (nonatomic, readonly) BOOL fullyCharged;
@property (nonatomic, readonly) BOOL externalConnected;
- (instancetype)initWithProperties:(NSDictionary *)properties;
- (NSString *)axs_dialmate_detailSummary;
- (NSString *)axs_dialmate_popupSummary;
@end

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    NSString * __unsafe_unretained title;
    NSString * __unsafe_unretained enabledKey;
    NSString * __unsafe_unretained xKey;
    NSString * __unsafe_unretained yKey;
    double defaultY;
} AxsDialMateBatteryMetricLayout;

extern const AxsDialMateBatteryMetricLayout AxsDialMateBatteryMetrics[3];

AxsDialMateBatterySnapshot * _Nullable axs_dialmate_readBatterySnapshot(void);
BOOL axs_dialmate_readBatteryCharging(void);
NSString *axs_dialmate_resolveTimeFormat(NSDictionary * _Nullable settings);
BOOL axs_dialmate_formatNeedsSeconds(NSString *format);
double axs_dialmate_clampedDouble(NSDictionary * _Nullable settings,
                                  NSString *key,
                                  double defaultValue,
                                  double minValue,
                                  double maxValue);
NSString * _Nullable axs_dialmate_formatTimeOnlyText(NSDictionary * _Nullable settings,
                                                     NSDate *date);
NSString * _Nullable axs_dialmate_formatBatteryMetric(NSString *key,
                                                     AxsDialMateBatterySnapshot * _Nullable battery);
NSString * _Nullable axs_dialmate_formatBatteryInfoText(NSDictionary * _Nullable settings,
                                                        AxsDialMateBatterySnapshot * _Nullable battery);
NSString * _Nullable axs_dialmate_formatStatusBarText(NSDictionary * _Nullable settings,
                                                      NSDate *date,
                                                      AxsDialMateBatterySnapshot * _Nullable battery);
NSString * _Nullable axs_dialmate_formatStatusBarTextWithSpeed(NSDictionary * _Nullable settings,
                                                               NSDate *date,
                                                               AxsDialMateBatterySnapshot * _Nullable battery,
                                                               NSString * _Nullable speedText);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
