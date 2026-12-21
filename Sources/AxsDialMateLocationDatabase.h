#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateLocationDatabase : NSObject
- (nullable instancetype)initWithData:(NSData *)data;
- (nullable NSString *)axs_dialmate_locationForNumber:(NSString *)number;
@end

NS_ASSUME_NONNULL_END
