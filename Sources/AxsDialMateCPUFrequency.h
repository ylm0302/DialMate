#pragma once

#import <Foundation/Foundation.h>

@interface AxsDialMateCPUFrequency : NSObject
// 在同一后台队列调用。首次采样建立驻留计数基线。
- (NSInteger)axs_dialmate_sampleMHz;
@end
