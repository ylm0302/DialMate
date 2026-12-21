#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import "AxsDialMateConfig.h"

// ============================================================
// 通用 + 特色增强模块(拆解自电话助手 iOS16 Roothide)
//
// 【通用增强】还原:
// 1. 时间格式修改(SpringBoard)
//    - pillTimeView(胶囊时间)/ shortTimeView / secondsTimer(秒级刷新)
//    - ZSFormatSegmentAttribute 分段格式模板(自定义日期段样式)
// 2. 电池百分比/填充色/详情(SpringBoard)
//    - CABatteryDetailView 点击弹出(含电流 mA,IOKit AppleSmartBattery 属性)
//    - CAHeadphoneBatteryObserver 耳机电量 / _updateBatteryFillColor 自定义填充色
// 3. 运营商文字(SpringBoard,双卡)
//    - operatorName 属性 + setUsesBrandedCallHeaderFormat:(改写通话横幅运营商格式)
//    - 设备型号表(iPad Cellular 系列)用于 iPad 适配显示
// 4. 网速显示(SpringBoard)
//    - updateNetworkSpeedWithSnapshot: 网络流量快照 → UpSpeed/DownSpeed
//    - speedstring + stringFromByteCount:countStyle: 格式化
// 5. 照片永久删除(hook mobileslideshow/Photos 进程)
//    - nativeDeleteButton/nativeDeleteGlyph/nativeDeleteHost:
//      把系统"移入最近删除"按钮替换为直接永久删除
// 6. 拨号键盘静音 / 键盘高亮(phonePad keyDown/keyboardFrameWillChange:)
//
// 【特色增强】还原:
// 1. 支付 App 越狱检测 + 强制指纹/面容(hook WeChat/AliPay/QQ 进程)
//    - dylib 对这些进程 hook _stat/_lstat/_fstat/_statfs/_host_statistics
//      (反反越狱:让 stat("/Applications") 等检测点返回"未越狱"的假象)
//    - 同时恢复 LAContext 生物识别可用性(某些越狱会破坏 keychain 生物态)
//    - caUpdateWhitelistLockIcon/caWhitelistLockImageView:白名单锁图标 UI
// 2. 激活验证体系(SecKeyVerifySignature)
//    - 服务器下发签名 → 本地公钥验签(SecKeyVerifySignature)
//    - /var/mobile/Library/CallAssistActivation 存激活状态(postinst 建目录)
// 3. 灵动岛通知(独立插件"灵动通知"同作者)
//    - hook SpringBoard System Aperture(系统灵动岛私有框架)
//    - NCNotificationRequestContentProvider 拿通知内容
//    - persistentNotificationAppBundleIdentifiers 白名单应用常驻灵动岛
//    - CallAssistScrollLabel 跑马灯 + MediaRemote handleNowPlayingInfoDidChange: 正在播放
// ============================================================

// ---- 越狱检测规避 hook 骨架(stat 家族伪造) ----
%hookf(stat, int, const char *path, struct stat *buf) {
    // 对注入的支付 App 进程内,把越狱特征路径(/Applications、/bin/bash、/usr/sbin
    // /Library/MobileSubstrate、/var/jb 等)的 stat 伪装成 ENOENT
    return %orig;
}

%hookf(lstat, int, const char *path, struct stat *buf) {
    return %orig;
}

// ---- 电池详情视图骨架(IOKit 电流) ----
@interface AxsDialMateBatteryDetail : NSObject
+ (NSDictionary *)axs_powerStats;  // IOKit: AppleSmartBattery 的 Current/Amperage/Voltage
@end

@implementation AxsDialMateBatteryDetail
+ (NSDictionary *)axs_powerStats {
    // 原插件在 SpringBoard 进程内读 IOKit 电源属性(无 entitlement 需求):
    // IOServiceGetMatchingService("AppleSmartBattery") → IORegistryEntryCreateCFProperties
    // 取 Current(充放电 mA)/Voltage/MaxAmperage → CABatteryDetailLabel 显示
    return @{};
}
@end

// ---- 时间格式骨架(状态栏时间重绘) ----
// 原插件:zs_cachedForegroundTimeView 缓存系统时间视图 → 替换为自绘 pillTimeView
// secondsTimer 按秒刷新(格式含秒时)/ ZSFormatSegmentAttribute 控制每段字体颜色

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    if (![[AxsDialMateConfig axs_dialmate_shared] axs_dialmate_isEnabled]) return;
    // 特色:恢复生物识别可用性(LAContext canEvaluatePolicy 不受越狱影响)
    // 通用:启动状态栏网速采样定时器(updateNetworkSpeedWithSnapshot 同款)
}

%end
