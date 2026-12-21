#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateCallState : NSObject
// 初始化快照只建立基线。返回值为应检查的振动开关键。
- (nullable NSString *)axs_dialmate_updateCall:(NSUUID *)identifier
                                    outgoing:(BOOL)outgoing
                                   connected:(BOOL)connected
                                       ended:(BOOL)ended
                                     initial:(BOOL)initial;
@end

NS_ASSUME_NONNULL_END
