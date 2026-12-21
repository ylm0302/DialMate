#pragma once

#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AxsDialMateRecentCallKind) {
    AxsDialMateRecentCallKindIncoming = 0,
    AxsDialMateRecentCallKindOutgoing = 1,
    AxsDialMateRecentCallKindMissed = 2,
};

#ifdef __cplusplus
extern "C" {
#endif

AxsDialMateRecentCallKind axs_dialmate_recentCallKind(unsigned int callStatus, BOOL mobileOriginated);
BOOL axs_dialmate_parseHexColor(NSString * _Nullable raw, double * _Nullable red,
                                double * _Nullable green, double * _Nullable blue);
NSString * _Nullable axs_dialmate_normalizedHexColor(NSString * _Nullable raw);
NSString *axs_dialmate_defaultHexForRecentCallKind(AxsDialMateRecentCallKind kind);
NSString *axs_dialmate_resolvedHexForRecentCallKind(NSDictionary * _Nullable settings,
                                                    AxsDialMateRecentCallKind kind);
NSString * _Nullable axs_dialmate_formatRecentsSubtitle(NSString * _Nullable existingSubtitle,
                                                        NSString * _Nullable locationWithCarrier,
                                                        BOOL showCarrier);

#if TARGET_OS_IPHONE
UIColor *axs_dialmate_colorForRecentCallKind(NSDictionary * _Nullable settings,
                                             AxsDialMateRecentCallKind kind);
UIImage * _Nullable axs_dialmate_iconForRecentCallKind(AxsDialMateRecentCallKind kind,
                                                       NSInteger mediaType);
BOOL axs_dialmate_isCustomRecentCallIcon(UIImage * _Nullable image);
#endif

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
