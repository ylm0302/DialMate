#pragma once

#import "AxsDialMatePrivate.h"

@interface AxsDialMateInlineMatch : NSObject
- (instancetype)initWithDialer:(DialerController *)dialer;
- (void)axs_dialmate_show;
- (void)axs_dialmate_hide;
- (void)axs_dialmate_inputChanged;
- (void)axs_dialmate_layout;
- (void)axs_dialmate_prepareCall;
- (void)axs_dialmate_didCall;
@end
