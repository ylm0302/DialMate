#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AxsDialMateBlockReason) {
    AxsDialMateBlockReasonNone = 0,
    AxsDialMateBlockReasonBlocklist = 1,
    AxsDialMateBlockReasonUnknownNumber = 2,
    AxsDialMateBlockReasonOverseas = 3,
    AxsDialMateBlockReasonNonContact = 4,
    AxsDialMateBlockReasonHarassment = 5,
    AxsDialMateBlockReasonAgent = 6,
    AxsDialMateBlockReasonFinance = 7,
    AxsDialMateBlockReasonAd = 8,
    AxsDialMateBlockReasonScam = 9,
    AxsDialMateBlockReasonInsurance = 10,
    AxsDialMateBlockReasonVoIP = 11,
};

#ifdef __cplusplus
extern "C" {
#endif

NSArray<NSString *> *axs_dialmate_parseRuleList(NSString * _Nullable text);
BOOL axs_dialmate_numberMatchesRuleList(NSString * _Nullable number, NSString * _Nullable ruleList);
BOOL axs_dialmate_isUnknownNumber(NSString * _Nullable number);
BOOL axs_dialmate_isOverseasNumber(NSString * _Nullable number);
BOOL axs_dialmate_isVoIPPrefixNumber(NSString * _Nullable number);
AxsDialMateBlockReason axs_dialmate_classifyGuardLabel(NSString * _Nullable guardLabel,
                                                       NSDictionary * _Nullable settings,
                                                       BOOL blockedByGuard);
AxsDialMateBlockReason axs_dialmate_evaluateCallBlockWithGuardLabel(NSDictionary * _Nullable settings,
                                                                    NSString * _Nullable number,
                                                                    BOOL incoming,
                                                                    BOOL outgoing,
                                                                    BOOL emergency,
                                                                    BOOL knownContact,
                                                                    NSString * _Nullable guardLabel,
                                                                    BOOL blockedByGuard);
AxsDialMateBlockReason axs_dialmate_evaluateCallBlock(NSDictionary * _Nullable settings,
                                                      NSString * _Nullable number,
                                                      BOOL incoming,
                                                      BOOL outgoing,
                                                      BOOL emergency,
                                                      BOOL knownContact);
NSString *axs_dialmate_blockReasonTitle(AxsDialMateBlockReason reason);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
