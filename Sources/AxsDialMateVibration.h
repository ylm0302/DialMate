#pragma once

#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

typedef NS_ENUM(NSInteger, AxsDialMateVibrationLevel) {
    AxsDialMateVibrationLevelLow = 0,
    AxsDialMateVibrationLevelMedium = 1,
    AxsDialMateVibrationLevelHigh = 2,
};

static inline AxsDialMateVibrationLevel axs_dialmate_vibrationLevelFromValue(id value) {
    if (![value isKindOfClass:[NSNumber class]]) return AxsDialMateVibrationLevelMedium;
    NSInteger level = [(NSNumber *)value integerValue];
    if (level <= AxsDialMateVibrationLevelLow) return AxsDialMateVibrationLevelLow;
    if (level >= AxsDialMateVibrationLevelHigh) return AxsDialMateVibrationLevelHigh;
    return AxsDialMateVibrationLevelMedium;
}

static inline SystemSoundID axs_dialmate_systemSoundIDForVibrationLevel(AxsDialMateVibrationLevel level) {
    switch (level) {
        case AxsDialMateVibrationLevelLow:
            return 1519; // Taptic Engine 轻短振 (Peek)
        case AxsDialMateVibrationLevelHigh:
            return 1521; // Taptic Engine 三连短振 (Nope)
        case AxsDialMateVibrationLevelMedium:
        default:
            return 1520; // Taptic Engine 中等短振 (Pop)
    }
}

static inline void axs_dialmate_playVibration(AxsDialMateVibrationLevel level) {
    AudioServicesPlaySystemSoundWithCompletion(axs_dialmate_systemSoundIDForVibrationLevel(level), nil);
}
