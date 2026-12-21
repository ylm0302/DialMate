#pragma once

#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif
#import "AxsDialMateBatteryInfo.h"

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateTimeSegment : NSObject
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, readonly) double fontSize;
@property (nonatomic, readonly) double fontWeight;
@property (nonatomic, readonly) BOOL hasFontWeight;
@property (nonatomic, copy, readonly, nullable) NSString *hexColor;
@property (nonatomic, copy, readonly, nullable) NSString *hexColor2;
@property (nonatomic, copy, readonly, nullable) NSString *bgHexColor;
@property (nonatomic, copy, readonly, nullable) NSString *bgHexColor2;
@property (nonatomic, readonly) double kern;
@property (nonatomic, readonly) BOOL hasKern;
@property (nonatomic, readonly) double baselineOffset;
@property (nonatomic, readonly) BOOL hasBaselineOffset;
@end

#ifdef __cplusplus
extern "C" {
#endif

NSString *axs_dialmate_normalizeTimeFormatNewlines(NSString *format);
BOOL axs_dialmate_formatNeedsBattery(NSString *format);
BOOL axs_dialmate_isCapsuleTimePreset(NSDictionary * _Nullable settings);
NSArray<AxsDialMateTimeSegment *> * _Nullable axs_dialmate_renderTimeSegments(
    NSDictionary * _Nullable settings,
    NSDate *date,
    AxsDialMateBatterySnapshot * _Nullable battery);
NSString * _Nullable axs_dialmate_formatRichTimePlainText(
    NSDictionary * _Nullable settings,
    NSDate *date,
    AxsDialMateBatterySnapshot * _Nullable battery);
void axs_dialmate_capsuleWeekdayAndTime(NSDate *date,
                                        NSString * _Nonnull * _Nullable weekdayOut,
                                        NSString * _Nonnull * _Nullable timeOut);

#if TARGET_OS_IPHONE
NSAttributedString * _Nullable axs_dialmate_formatRichTimeAttributedString(
    NSDictionary * _Nullable settings,
    NSDate *date,
    AxsDialMateBatterySnapshot * _Nullable battery,
    UIFont *defaultFont,
    UIColor * _Nullable defaultColor,
    BOOL * _Nullable isMultiLineOut,
    BOOL * _Nullable hasCustomStyleOut);

NSAttributedString * _Nullable axs_dialmate_formatRichTimeAttributedStringForStyle(
    NSDictionary * _Nullable settings,
    NSDate *date,
    AxsDialMateBatterySnapshot * _Nullable battery,
    UIFont *defaultFont,
    UIColor * _Nullable defaultColor,
    BOOL isLightContent,
    BOOL * _Nullable isMultiLineOut,
    BOOL * _Nullable hasCustomStyleOut);
#endif

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
