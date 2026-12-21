#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMatePowerMenuPresenter : NSObject
+ (instancetype)axs_dialmate_shared;
@property (nonatomic, readonly) BOOL isVisible;
@property (nonatomic, copy, nullable) void (^axs_dialmate_enterHomeEditingHandler)(void);
- (void)axs_dialmate_show;
- (void)axs_dialmate_dismiss;
- (void)axs_dialmate_toggle;
@end

NS_ASSUME_NONNULL_END
