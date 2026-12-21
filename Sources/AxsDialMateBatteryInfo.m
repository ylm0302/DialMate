#import "AxsDialMateBatteryInfo.h"
#import <dlfcn.h>

typedef uint32_t AxsDialMateMachPort;
typedef uint32_t AxsDialMateIOObject;

const AxsDialMateBatteryMetricLayout AxsDialMateBatteryMetrics[3] = {
    {@"实时电流", @"isShowBTDL", @"batteryCurrentPosX", @"batteryCurrentPosY", 38.0},
    {@"实时功率", @"isShowWats", @"batteryPowerPosX", @"batteryPowerPosY", 51.0},
    {@"电池温度", @"isShowBTDW", @"batteryTemperaturePosX", @"batteryTemperaturePosY", 64.0},
};

static NSInteger axs_dialmate_intProp(NSDictionary *dict, NSString *key) {
    id val = dict[key];
    return [val isKindOfClass:[NSNumber class]] ? [(NSNumber *)val integerValue] : 0;
}

static BOOL axs_dialmate_boolProp(NSDictionary *dict, NSString *key) {
    id val = dict[key];
    return [val isKindOfClass:[NSNumber class]] ? [(NSNumber *)val boolValue] : NO;
}

@implementation AxsDialMateBatterySnapshot

- (instancetype)initWithProperties:(NSDictionary *)properties {
    if (![properties isKindOfClass:[NSDictionary class]] || !properties.count) return nil;
    self = [super init];
    if (self) {
        _percentage = axs_dialmate_intProp(properties, @"CurrentCapacity");
        NSNumber *instant = [properties[@"InstantAmperage"] isKindOfClass:[NSNumber class]]
            ? properties[@"InstantAmperage"] : nil;
        NSNumber *avg = [properties[@"Amperage"] isKindOfClass:[NSNumber class]]
            ? properties[@"Amperage"] : nil;
        int64_t rawAmp = instant ? [instant longLongValue] : (avg ? [avg longLongValue] : 0);
        // 部分内核属性以 64 位补码表示放电电流，统一转有符号整数。
        _amperageMA = (NSInteger)rawAmp;
        NSInteger voltageMV = axs_dialmate_intProp(properties, @"Voltage");
        _voltageV = voltageMV / 1000.0;
        _powerW = (fabs((double)_amperageMA) * (double)voltageMV) / 1000000.0;
        _temperatureC = axs_dialmate_intProp(properties, @"Temperature") / 100.0;
        _cycleCount = axs_dialmate_intProp(properties, @"CycleCount");
        _designCapacity = axs_dialmate_intProp(properties, @"DesignCapacity");
        _nominalCapacity = axs_dialmate_intProp(properties, @"NominalChargeCapacity");
        NSInteger rawMax = axs_dialmate_intProp(properties, @"AppleRawMaxCapacity");
        _rawMaxCapacity = rawMax > 0 ? rawMax : _nominalCapacity;
        _rawCurrentCapacity = axs_dialmate_intProp(properties, @"AppleRawCurrentCapacity");
        if (_designCapacity > 0 && _nominalCapacity > 0) {
            _healthPercent = MIN(100.0, ((double)_nominalCapacity * 100.0) / (double)_designCapacity);
        }
        _charging = axs_dialmate_boolProp(properties, @"IsCharging");
        _fullyCharged = axs_dialmate_boolProp(properties, @"FullyCharged");
        _externalConnected = axs_dialmate_boolProp(properties, @"ExternalConnected");

        NSInteger avgTime = axs_dialmate_intProp(properties, @"AvgTimeToFull");
        if (avgTime > 0 && avgTime < 65535) {
            _timeToFullMinutes = avgTime;
        } else if (_charging && _amperageMA > 0 && _rawMaxCapacity > _rawCurrentCapacity && _rawCurrentCapacity > 0) {
            _timeToFullMinutes = ((_rawMaxCapacity - _rawCurrentCapacity) * 60) / _amperageMA;
        } else {
            _timeToFullMinutes = 0;
        }

        NSDictionary *adapter = [properties[@"AdapterDetails"] isKindOfClass:[NSDictionary class]]
            ? properties[@"AdapterDetails"] : nil;
        if (adapter) {
            _adapterWatts = axs_dialmate_intProp(adapter, @"Watts");
            NSInteger aVoltMV = axs_dialmate_intProp(adapter, @"AdapterVoltage");
            if (aVoltMV <= 0) aVoltMV = axs_dialmate_intProp(adapter, @"Voltage");
            NSInteger aCurrMA = axs_dialmate_intProp(adapter, @"Current");
            if (aVoltMV > 0) _adapterVoltageV = aVoltMV / 1000.0;
            if (aCurrMA > 0) _adapterCurrentA = aCurrMA / 1000.0;
            BOOL isWireless = axs_dialmate_boolProp(adapter, @"IsWireless");
            id desc = adapter[@"Description"];
            if (![desc isKindOfClass:[NSString class]] || ![(NSString *)desc length]) {
                desc = adapter[@"Name"];
            }
            if (isWireless) {
                _adapterName = @"无线充电";
            } else if ([desc isKindOfClass:[NSString class]] && [(NSString *)desc length]) {
                _adapterName = [(NSString *)desc copy];
            }
        }
    }
    return self;
}

- (NSString *)axs_dialmate_chargingModeDescription {
    if (!self.externalConnected) return @"电池供电";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (self.adapterName.length) {
        NSString *name = self.adapterName;
        if ([name rangeOfString:@"wireless" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [name rangeOfString:@"inductive" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            name = @"无线充电";
        } else if ([name rangeOfString:@"pd" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            name = @"PD快充";
        } else if ([name rangeOfString:@"usb" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            name = @"USB充电";
        } else if ([name isEqualToString:@"brick"] || [name rangeOfString:@"ac" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            name = @"电源适配器";
        }
        [parts addObject:name];
    } else {
        [parts addObject:self.adapterWatts >= 18 ? @"快充适配器" : @"电源适配器"];
    }
    if (self.adapterWatts > 0) {
        [parts addObject:[NSString stringWithFormat:@"%ldW", (long)self.adapterWatts]];
    }
    if (self.adapterVoltageV > 0.1 && self.adapterCurrentA > 0.05) {
        [parts addObject:[NSString stringWithFormat:@"%.0fV/%.1fA", self.adapterVoltageV, self.adapterCurrentA]];
    }
    return [parts componentsJoinedByString:@" "];
}

- (NSString *)axs_dialmate_etaDescription {
    if (!self.externalConnected) return @"未在充电";
    if (self.fullyCharged || self.percentage >= 100) return @"已充满";
    if (!self.charging) return @"已接通未充";
    if (self.timeToFullMinutes <= 0) return @"计算中...";
    NSInteger hours = self.timeToFullMinutes / 60;
    NSInteger mins = self.timeToFullMinutes % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld小时%ld分钟", (long)hours, (long)mins];
    }
    return [NSString stringWithFormat:@"%ld分钟", (long)mins];
}

- (NSString *)axs_dialmate_healthStatusText {
    if (self.healthPercent <= 0.1) return @"未知";
    if (self.healthPercent >= 90.0) return @"良好";
    if (self.healthPercent >= 80.0) return @"正常";
    return @"建议维修";
}

- (NSString *)axs_dialmate_popupSummary {
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:11];
    if (self.healthPercent > 0.1) {
        [lines addObject:[NSString stringWithFormat:@"电池健康状态: %.1f%% (%@)",
                          self.healthPercent, [self axs_dialmate_healthStatusText]]];
    } else {
        [lines addObject:@"电池健康状态: 读取中"];
    }
    [lines addObject:[NSString stringWithFormat:@"电池循环次数: %ld 次", (long)MAX(0, self.cycleCount)]];
    if (self.designCapacity > 0) {
        [lines addObject:[NSString stringWithFormat:@"电池设计容量: %ld mAh", (long)self.designCapacity]];
    }
    NSInteger maxCap = self.nominalCapacity > 0 ? self.nominalCapacity : self.rawMaxCapacity;
    if (maxCap > 0) {
        [lines addObject:[NSString stringWithFormat:@"电池剩余容量: %ld mAh", (long)maxCap]];
    }
    if (self.rawCurrentCapacity > 0) {
        [lines addObject:[NSString stringWithFormat:@"电池实时容量: %ld mAh", (long)self.rawCurrentCapacity]];
    }
    [lines addObject:[NSString stringWithFormat:@"电池预计充电: %@", [self axs_dialmate_etaDescription]]];
    if (self.temperatureC > 0.1) {
        [lines addObject:[NSString stringWithFormat:@"电池当前温度: %.1f ℃", self.temperatureC]];
    }
    [lines addObject:[NSString stringWithFormat:@"电池当前电压: %.2f V", self.voltageV]];
    [lines addObject:[NSString stringWithFormat:@"电池充电方式: %@", [self axs_dialmate_chargingModeDescription]]];
    [lines addObject:[NSString stringWithFormat:@"电池当前功率: %.2f W", self.powerW]];
    [lines addObject:[NSString stringWithFormat:@"电池实时电流: %@%ld mA",
                      self.amperageMA > 0 ? @"+" : @"", (long)self.amperageMA]];
    return [lines componentsJoinedByString:@"\n"];
}

- (NSString *)axs_dialmate_detailSummary {
    NSString *state = self.charging ? @"充电中" : (self.externalConnected ? @"已接电源" : @"电池供电");
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"当前电量：%ld%%（%@）", (long)self.percentage, state]];
    [lines addObject:[self axs_dialmate_popupSummary]];
    return [lines componentsJoinedByString:@"\n"];
}

@end

static struct {
    CFMutableDictionaryRef (*matching)(const char *);
    AxsDialMateIOObject (*getService)(AxsDialMateMachPort, CFDictionaryRef);
    int (*createProperties)(AxsDialMateIOObject, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
    CFTypeRef (*createProperty)(AxsDialMateIOObject, CFStringRef, CFAllocatorRef, uint32_t);
    int (*release)(AxsDialMateIOObject);
} axs_dialmate_batteryRegistry;

static AxsDialMateIOObject axs_dialmate_copyBatteryService(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        if (!handle) return;
        axs_dialmate_batteryRegistry.matching = dlsym(handle, "IOServiceMatching");
        axs_dialmate_batteryRegistry.getService = dlsym(handle, "IOServiceGetMatchingService");
        axs_dialmate_batteryRegistry.createProperties = dlsym(handle, "IORegistryEntryCreateCFProperties");
        axs_dialmate_batteryRegistry.createProperty = dlsym(handle, "IORegistryEntryCreateCFProperty");
        axs_dialmate_batteryRegistry.release = dlsym(handle, "IOObjectRelease");
    });

    if (!axs_dialmate_batteryRegistry.matching || !axs_dialmate_batteryRegistry.getService ||
        !axs_dialmate_batteryRegistry.release) return 0;
    return axs_dialmate_batteryRegistry.getService(0, axs_dialmate_batteryRegistry.matching("AppleSmartBattery"));
}

static NSDictionary *axs_dialmate_readBatteryProperties(AxsDialMateIOObject service) {
    if (!axs_dialmate_batteryRegistry.createProperties) return nil;
    CFMutableDictionaryRef props = NULL;
    int result = axs_dialmate_batteryRegistry.createProperties(service, &props, kCFAllocatorDefault, 0);
    NSDictionary *properties = CFBridgingRelease(props);
    return result == 0 ? properties : nil;
}

AxsDialMateBatterySnapshot *axs_dialmate_readBatterySnapshot(void) {
    AxsDialMateIOObject service = axs_dialmate_copyBatteryService();
    if (!service) return nil;
    NSDictionary *props = axs_dialmate_readBatteryProperties(service);
    axs_dialmate_batteryRegistry.release(service);
    return [[AxsDialMateBatterySnapshot alloc] initWithProperties:props];
}

BOOL axs_dialmate_readBatteryCharging(void) {
    AxsDialMateIOObject service = axs_dialmate_copyBatteryService();
    if (!service) return NO;

    BOOL charging = NO;
    BOOL hasChargingState = NO;
    if (axs_dialmate_batteryRegistry.createProperty) {
        id connected = CFBridgingRelease(axs_dialmate_batteryRegistry.createProperty(
            service, CFSTR("ExternalConnected"), kCFAllocatorDefault, 0));
        if ([connected isKindOfClass:[NSNumber class]]) {
            if ([connected boolValue]) {
                id active = CFBridgingRelease(axs_dialmate_batteryRegistry.createProperty(
                    service, CFSTR("IsCharging"), kCFAllocatorDefault, 0));
                hasChargingState = [active isKindOfClass:[NSNumber class]];
                charging = hasChargingState && [active boolValue];
            } else {
                hasChargingState = YES;
            }
        }
    }
    if (!hasChargingState) {
        NSDictionary *props = axs_dialmate_readBatteryProperties(service);
        charging = axs_dialmate_boolProp(props, @"ExternalConnected") &&
                   axs_dialmate_boolProp(props, @"IsCharging");
    }
    axs_dialmate_batteryRegistry.release(service);
    return charging;
}

NSString *axs_dialmate_resolveTimeFormat(NSDictionary *settings) {
    id presetObj = settings[@"timeFormatPreset"];
    NSInteger preset = [presetObj isKindOfClass:[NSNumber class]] ? [presetObj integerValue] : 4;
    switch (preset) {
        case 0: return @"HH:mm:ss";
        case 1: return @"M/d HH:mm";
        case 2: return @"HH:mm\nM/d N";
        case 3: {
            id custom = settings[@"timeFormatParma"];
            if ([custom isKindOfClass:[NSString class]]) {
                NSString *trimmed = [(NSString *)custom stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0 && trimmed.length <= 1024) return trimmed;
            }
            return @"{格式=MM/dd N,大小=8.5,换行=1}{格式=HH:mm,大小=13.5,加粗=0.6} {格式=E,大小=9,加粗=0.4}";
        }
        case 4: return @"HH:mm\nM/d E";
        case 5: return @"EEEE HH:mm";
        default: return @"HH:mm\nM/d E";
    }
}

BOOL axs_dialmate_formatNeedsSeconds(NSString *format) {
    if (!format.length) return NO;
    return [format rangeOfString:@"s"].location != NSNotFound ||
           [format rangeOfString:@"S"].location != NSNotFound;
}

static NSString *axs_dialmate_formatDate(NSDate *date, NSString *format) {
    static NSDateFormatter *formatter;
    static NSString *cachedFormat;
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        lock = [[NSLock alloc] init];
    });
    [lock lock];
    if (![cachedFormat isEqualToString:format]) {
        formatter.dateFormat = format;
        cachedFormat = [format copy];
    }
    NSString *result = [formatter stringFromDate:date];
    if (!result.length && ![format isEqualToString:@"HH:mm"]) {
        formatter.dateFormat = @"HH:mm";
        cachedFormat = @"HH:mm";
        result = [formatter stringFromDate:date];
    }
    [lock unlock];
    return result ?: @"";
}

double axs_dialmate_clampedDouble(NSDictionary *settings,
                                  NSString *key,
                                  double defaultValue,
                                  double minValue,
                                  double maxValue) {
    id raw = key.length ? settings[key] : nil;
    double val = [raw isKindOfClass:[NSNumber class]] ? [(NSNumber *)raw doubleValue] : defaultValue;
    if (!isfinite(val)) val = defaultValue;
    if (val < minValue) val = minValue;
    if (val > maxValue) val = maxValue;
    return val;
}

NSString *axs_dialmate_formatTimeOnlyText(NSDictionary *settings, NSDate *date) {
    BOOL showTime = [settings[@"isShowTimeText"] isKindOfClass:[NSNumber class]] &&
                    [settings[@"isShowTimeText"] boolValue];
    if (!showTime) return nil;
    NSString *format = axs_dialmate_resolveTimeFormat(settings);
    NSString *text = axs_dialmate_formatDate(date ?: [NSDate date], format);
    return text.length ? text : nil;
}

NSString *axs_dialmate_formatBatteryMetric(NSString *key, AxsDialMateBatterySnapshot *battery) {
    if (!battery) return nil;
    if ([key isEqualToString:@"isShowBTDL"]) {
        return [NSString stringWithFormat:@"%@%ldmA", battery.amperageMA > 0 ? @"+" : @"",
                (long)battery.amperageMA];
    }
    if ([key isEqualToString:@"isShowWats"]) {
        return [NSString stringWithFormat:@"%.1fW", battery.powerW];
    }
    if ([key isEqualToString:@"isShowBTDW"] && battery.temperatureC > 0.1) {
        return [NSString stringWithFormat:@"%.1f℃", battery.temperatureC];
    }
    return nil;
}

NSString *axs_dialmate_formatBatteryInfoText(NSDictionary *settings,
                                             AxsDialMateBatterySnapshot *battery) {
    if (!battery) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:3];
    for (NSString *key in @[@"isShowBTDL", @"isShowWats", @"isShowBTDW"]) {
        id enabled = settings[key];
        if ([enabled isKindOfClass:NSNumber.class] && [enabled boolValue]) {
            NSString *part = axs_dialmate_formatBatteryMetric(key, battery);
            if (part) [parts addObject:part];
        }
    }
    return parts.count ? [parts componentsJoinedByString:@" "] : nil;
}

NSString *axs_dialmate_formatStatusBarText(NSDictionary *settings,
                                           NSDate *date,
                                           AxsDialMateBatterySnapshot *battery) {
    return axs_dialmate_formatStatusBarTextWithSpeed(settings, date, battery, nil);
}

NSString *axs_dialmate_formatStatusBarTextWithSpeed(NSDictionary *settings,
                                                    NSDate *date,
                                                    AxsDialMateBatterySnapshot *battery,
                                                    NSString *speedText) {
    BOOL showTime = [settings[@"isShowTimeText"] isKindOfClass:[NSNumber class]] &&
                    [settings[@"isShowTimeText"] boolValue];
    NSString *batteryPart = axs_dialmate_formatBatteryInfoText(settings, battery);
    if (!showTime && !batteryPart.length && !speedText.length) return nil;

    NSString *format = showTime ? axs_dialmate_resolveTimeFormat(settings) : @"HH:mm";
    NSString *timePart = axs_dialmate_formatDate(date ?: [NSDate date], format);

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (timePart.length) [parts addObject:timePart];
    if (speedText.length) [parts addObject:speedText];
    if (batteryPart.length) [parts addObject:batteryPart];
    return parts.count ? [parts componentsJoinedByString:@" "] : nil;
}
