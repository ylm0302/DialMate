#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "AxsDialMateConfig.h"

// ============================================================
// 通讯增强模块(拆解自电话助手 iOS16 Roothide)
//
// 原插件各子功能实现还原:
// 1. T9 拨号(hook mobilephone 进程)
//    - 自研 T9 搜索引擎:nameJianPinVariants(简拼)/ namePinYinVariants(全拼)
//      + bin_search_StepSize 步进二分 + PinYin.txt 映射表(#ZS PinYin 格式:键=汉字列表)
//    - hook 私有 PHHandsetDialerView(TelephonyUI 拨号盘),phonePad:keyUp: 截获按键
//    - 双卡选卡:ca_selectedDialSubscriptionUUID + _activeSIMAlertController(CTCallSubscription)
// 2. 通话录音(hook InCallService + root 守护进程)
//    - dylib 侧通过 SandyXpcMessagingCenter(libSandy XPC)连接 com.xybp888.callaudioservice
//    - 守护进程侧(MachXPCListener + AudioQueue 双路 mic/speaker 采集 PCM
//      → 内嵌 LAME 编码器(lame.c/psymodel.c/bitstream.c 全套 VBR)输出 MP3
//    - 接口:setRecordingState:/removeRecordingNamed:/recordingDeletionReply:
// 3. 通话记录合并(hook CallHistorySyncHelper)
//    - FMDB(FMDatabase/FMStatement)直查通话记录 SQLite
//    - fetchCallsWithPredicate:sortDescriptors:limit:offset:batchSize: 分页查询
//    - WtJg...:callHistoryNumbers:writingCachePath:error: 合并结果写缓存
// 4. 短信双卡选卡(hook imagent/MobileSMS)
//    - _chat:updateLastAddressedSIMID: 改写上次使用的 SIM
//    - AddLocalMsg:MsgWrap:fixTime:NewMsgArriveNotify: 本地短信注入
// 5. 来去电归属地(hook InCallService/SpringBoard)
//    - phonedata 二进制库:头部 magic "KD"+版本日期+索引表+UTF-16 字符串区
//    - numberMarkCache/ locationCache NSCache 缓存查询
// ============================================================

// ---- T9 引擎骨架:拼音映射 + 步进二分 ----
@interface AxsDialMateT9Index : NSObject
@property (nonatomic, strong) NSDictionary<NSString *, NSArray<NSString *> *> *pinYinMap; // 键:数字串 值:汉字
@property (nonatomic, strong) NSArray<NSString *> *sortedKeys;
- (NSArray<NSString *> *)axs_match:(NSString *)digits;
@end

@implementation AxsDialMateT9Index

- (instancetype)init {
    if ((self = [super init])) {
        // 数据源:与原包同格式的 PinYin.txt(键=汉字列表,如 "22=八丷仈巴扒...")
        // deb layout 随包分发只读资源,运行时加载一次建索引
        _pinYinMap = @{};
    }
    return self;
}

- (NSArray<NSString *> *)axs_match:(NSString *)digits {
    NSMutableArray *out = [NSMutableArray array];
    // 原插件用 bin_search_StepSize 步进二分在 sortedKeys 里找前缀匹配,
    // 避免全表扫描;重写时对排序键做前缀 lower_bound 即可
    [self.sortedKeys enumerateObjectsUsingBlock:^(NSString *k, NSUInteger idx, BOOL *stop) {
        if ([k hasPrefix:digits]) [out addObject:k];
    }];
    return out;
}

@end

// ---- 拨号盘 hook 骨架(T9 输入截获) ----
%hook PHHandsetDialerView

- (void)phonePad:(id)phonePad keyUp:(NSString *)digit {
    %orig;
    if (![[AxsDialMateConfig axs_dialmate_shared] axs_dialmate_isEnabled]) return;
    // 累积 T9 数字串 → axs_match: 出汉字集 → 按简拼/全拼匹配联系人
    // → 弹出选卡面板(_activeSIMAlertController 同款交互,双卡时选卡后再拨)
}

%end

// ---- 通话记录查询骨架(FMDB 直查 CallHistory 库) ----
// iOS16 通话库路径 /var/mobile/Library/CallHistoryDB/CallHistory.sqlite(iOS17 起换 protobuf)
// 合并规则:同号码同日去重 + unknown callHistory 分组(对应 V_unknownCallHistory)
