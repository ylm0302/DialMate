#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateBlockedCallsViewController : UITableViewController
@property (nonatomic) BOOL axs_dialmate_embeddedInRecents;
@property (nonatomic, copy, nullable) void (^axs_dialmate_addToWhitelistHandler)(NSString *number);
- (instancetype)initWithEmbeddedStyle:(BOOL)embedded;
- (void)axs_dialmate_reloadRecords;
@end

NS_ASSUME_NONNULL_END
