#pragma once

#import <Foundation/Foundation.h>

@interface AxsDialMateConfig : NSObject
+ (instancetype)axs_dialmate_shared;
- (NSDictionary *)axs_dialmate_snapshot;
- (BOOL)axs_dialmate_isEnabled;
- (BOOL)axs_dialmate_flagForKey:(NSString *)key defaultValue:(BOOL)defaultValue;
- (id)axs_dialmate_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (void)axs_dialmate_requestReload;
@end
