#pragma once

#import <Foundation/Foundation.h>
#import "AxsDialMateCallBlockRule.h"
#import "AxsDialMatePrivate.h"

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateCallBlocker : NSObject
+ (instancetype)axs_dialmate_start;
+ (BOOL)axs_dialmate_wasCallBlockedWithUUID:(nullable NSString *)uuidString;
- (AxsDialMateBlockReason)axs_dialmate_handleCall:(nullable TUCall *)call center:(nullable TUCallCenter *)center;
@end

NS_ASSUME_NONNULL_END
