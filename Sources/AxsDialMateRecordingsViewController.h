#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateRecordingsViewController : UIViewController
@property (nonatomic, weak, nullable) UINavigationItem *axs_dialmate_hostNavigationItem;
- (void)axs_dialmate_syncNavigationItems;
- (void)axs_dialmate_reloadRecordings;
@end

NS_ASSUME_NONNULL_END
