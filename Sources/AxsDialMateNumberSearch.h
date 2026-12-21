#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 返回仅由数字和可选开头加号组成的号码。无效输入返回 nil。
FOUNDATION_EXPORT NSString * _Nullable axs_dialmate_normalizedNumber(NSString *value);
FOUNDATION_EXPORT NSString * _Nullable axs_dialmate_landlineLocation(NSString *value);
FOUNDATION_EXPORT NSArray<NSString *> *axs_dialmate_t9NameKeys(NSString *name);

@interface AxsDialMateT9Entry : NSObject
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *displayNumber;
@property (nonatomic, readonly, copy) NSString *dialNumber;

- (nullable instancetype)initWithName:(NSString *)name
                        displayNumber:(NSString *)displayNumber
                             nameKeys:(NSArray<NSString *> *)nameKeys;
@end

FOUNDATION_EXPORT NSArray<AxsDialMateT9Entry *> *axs_dialmate_searchContacts(
    NSArray<AxsDialMateT9Entry *> *entries, NSString *query, NSUInteger limit);
FOUNDATION_EXPORT AxsDialMateT9Entry * _Nullable axs_dialmate_bestPhoneMatch(
    NSArray<AxsDialMateT9Entry *> *entries, NSString *query);
FOUNDATION_EXPORT NSString * _Nullable axs_dialmate_completedNumber(AxsDialMateT9Entry *entry, NSString *query);

NS_ASSUME_NONNULL_END
