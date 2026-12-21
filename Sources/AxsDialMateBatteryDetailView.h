#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AxsDialMateBatteryPopupStyle) {
    AxsDialMateBatteryPopupStyleDark = 1,
    AxsDialMateBatteryPopupStyleLight = 2,
    AxsDialMateBatteryPopupStyleSystem = 3,
};

@interface AxsDialMateBatteryDetailView : UIView
@property (nonatomic, strong, readonly) UILabel *batteryLabel;
@property (nonatomic, strong, readonly) UILabel *deviceLabel;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UILabel *percentLabel;
@property (nonatomic, strong, readonly) UILabel *hintLabel;
@property (nonatomic, strong, readonly) UIImageView *batteryIconView;
- (void)axs_dialmate_applyStyle:(AxsDialMateBatteryPopupStyle)style;
- (void)axs_dialmate_updateBatteryText:(NSString *)batteryText
                            deviceText:(NSString *)deviceText
                            percentage:(NSInteger)percentage
                              charging:(BOOL)charging;
- (void)axs_dialmate_showToast:(NSString *)message;
@end

@interface AxsDialMateBatteryDetailPresenter : NSObject
+ (instancetype)axs_dialmate_shared;
@property (nonatomic, readonly) BOOL isVisible;
- (void)axs_dialmate_toggleWithStyle:(NSInteger)style;
- (void)axs_dialmate_showWithStyle:(NSInteger)style;
- (void)axs_dialmate_dismiss;
@end

NS_ASSUME_NONNULL_END
