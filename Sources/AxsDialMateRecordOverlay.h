#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateRecordOverlay : NSObject
+ (instancetype)axs_dialmate_shared;
- (void)axs_dialmate_updateActiveCall:(BOOL)hasActiveCall
                           callerName:(nullable NSString *)callerName
                          phoneNumber:(nullable NSString *)phoneNumber
                            direction:(nullable NSString *)direction
                           callSource:(nullable NSString *)callSource
                             callUUID:(nullable NSString *)callUUID;
- (void)axs_dialmate_refreshState;
@end

NS_ASSUME_NONNULL_END
