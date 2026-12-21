#import "AxsDialMateRootListController.h"
#import "AxsDialMateBatteryDetailView.h"
#import "AxsDialMateBatteryInfo.h"
#import "AxsDialMateBlockedCallsViewController.h"
#import "AxsDialMateCallBlockRule.h"
#import "AxsDialMateGuardDatabase.h"
#import "AxsDialMateNetSpeed.h"
#import "AxsDialMatePreferences.h"
#import "AxsDialMateRecentsStyle.h"
#import "AxsDialMateRecordStore.h"
#import "AxsDialMateRecordingsViewController.h"
#import "AxsDialMateTimeFormat.h"
#import "AxsDialMateVibration.h"
#import <Preferences/PSSpecifier.h>

// ============================================================
// 子页面控制器(对应原插件 CallAssistSetting 的分类页面结构)
// 全部继承 RootListController 复用同一套读写入口
// (规范:单写入方 + 原子写 + Darwin 通知,见 references/preferences.md)
// ============================================================

#pragma mark - 归属地(原 CallAssistLocation)

@interface AxsDialMateLocationListController : AxsDialMateRootListController
@end

@implementation AxsDialMateLocationListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}

- (void)viewWillDisappear:(BOOL)animated {
    [self.view endEditing:YES];
    [super viewWillDisappear:animated];
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateLocation"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    BOOL isColorKey = [key isEqualToString:@"recentsIncomingColor"] ||
                      [key isEqualToString:@"recentsOutgoingColor"] ||
                      [key isEqualToString:@"recentsMissedColor"];
    if (isColorKey && [value isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length > 0) {
            NSString *normalized = axs_dialmate_normalizedHexColor(trimmed);
            if (!normalized) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"颜色值格式无效"
                    message:@"请输入 6 位十六进制颜色值，例如 #34C759、#007AFF 或 #FF3B30。"
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                [self reloadSpecifier:specifier];
                return;
            }
            value = normalized;
        } else {
            value = @"";
        }
    }
    [super setPreferenceValue:value specifier:specifier];
    if (isColorKey) [self reloadSpecifier:specifier];
}

- (void)axs_dialmate_previewRecentsColors:(id)sender {
    [self.view endEditing:YES];
    NSDictionary *settings = axs_dialmate_readPreferences();
    NSString *inHex = axs_dialmate_resolvedHexForRecentCallKind(settings, AxsDialMateRecentCallKindIncoming);
    NSString *outHex = axs_dialmate_resolvedHexForRecentCallKind(settings, AxsDialMateRecentCallKindOutgoing);
    NSString *missHex = axs_dialmate_resolvedHexForRecentCallKind(settings, AxsDialMateRecentCallKindMissed);

    UIColor *inColor = axs_dialmate_colorForRecentCallKind(settings, AxsDialMateRecentCallKindIncoming);
    UIColor *outColor = axs_dialmate_colorForRecentCallKind(settings, AxsDialMateRecentCallKindOutgoing);
    UIColor *missColor = axs_dialmate_colorForRecentCallKind(settings, AxsDialMateRecentCallKindMissed);

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
    UIFont *font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [attr appendAttributedString:[[NSAttributedString alloc] initWithString:
        [NSString stringWithFormat:@"● 已接来电  %@\n", inHex]
        attributes:@{NSForegroundColorAttributeName: inColor, NSFontAttributeName: font}]];
    [attr appendAttributedString:[[NSAttributedString alloc] initWithString:
        [NSString stringWithFormat:@"● 拨出去电  %@\n", outHex]
        attributes:@{NSForegroundColorAttributeName: outColor, NSFontAttributeName: font}]];
    [attr appendAttributedString:[[NSAttributedString alloc] initWithString:
        [NSString stringWithFormat:@"● 未接来电  %@", missHex]
        attributes:@{NSForegroundColorAttributeName: missColor, NSFontAttributeName: font}]];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"当前来去电配色预览"
        message:@"" preferredStyle:UIAlertControllerStyleAlert];
    @try {
        [alert setValue:attr forKey:@"attributedMessage"];
    } @catch (NSException *e) {
        alert.message = attr.string;
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_resetRecentsColors:(id)sender {
    [self.view endEditing:YES];
    NSDictionary<NSString *, NSString *> *defaults = @{
        @"recentsIncomingColor": axs_dialmate_defaultHexForRecentCallKind(AxsDialMateRecentCallKindIncoming),
        @"recentsOutgoingColor": axs_dialmate_defaultHexForRecentCallKind(AxsDialMateRecentCallKindOutgoing),
        @"recentsMissedColor":   axs_dialmate_defaultHexForRecentCallKind(AxsDialMateRecentCallKindMissed),
    };
    NSError *error = nil;
    for (NSString *key in defaults) {
        if (!axs_dialmate_writePreference(key, defaults[key], &error)) break;
    }
    [self reloadSpecifiers];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:error ? @"重置失败" : @"配色已恢复默认"
        message:error ? (error.localizedDescription ?: @"写入配置失败") : @"来电 #34C759 · 去电 #007AFF · 未接 #FF3B30"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - T9 拨号(原 CallAssistPinYing)

@interface AxsDialMateT9ListController : AxsDialMateRootListController
@end

@implementation AxsDialMateT9ListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateT9"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

@end

#pragma mark - 通话录音(原 CallAssistRecord)

@interface AxsDialMateRecordListController : AxsDialMateRootListController
@end

@implementation AxsDialMateRecordListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateRecord"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_openRecordings:(id)sender {
    (void)sender;
    AxsDialMateRecordingsViewController *vc = [[AxsDialMateRecordingsViewController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)axs_dialmate_checkAudioService:(id)sender {
    (void)sender;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL alive = axs_dialmate_pingAudioServiceSync(1.2);
        NSArray<AxsDialMateRecordingItem *> *items = axs_dialmate_loadRecordingItems();
        BOOL active = axs_dialmate_isRecordingActive(NULL);
        NSString *dir = axs_dialmate_recordingsDirectory();
        NSString *msg = [NSString stringWithFormat:@"后台录音服务：%@\n当前状态：%@\n已保存录音：%lu 条\n存储目录：\n%@",
                         alive ? @"运行正常 (AxsDialMateAudioService)" : @"未响应（请检查 LaunchDaemon 或重启设备）",
                         active ? @"正在录音" : @"空闲",
                         (unsigned long)items.count,
                         dir];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"通话录音服务状态"
                                                                           message:msg
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"复制录音目录"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *action) {
                (void)action;
                [UIPasteboard generalPasteboard].string = dir;
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

@end

#pragma mark - 骚扰拦截(原 CallAssistBlock)

@interface AxsDialMateBlockListController : AxsDialMateRootListController
@end

@implementation AxsDialMateBlockListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}

- (void)viewWillDisappear:(BOOL)animated {
    [self.view endEditing:YES];
    [super viewWillDisappear:animated];
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateBlock"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_openBlockedRecords:(id)sender {
    (void)sender;
    [self.view endEditing:YES];
    AxsDialMateBlockedCallsViewController *vc = [[AxsDialMateBlockedCallsViewController alloc] initWithEmbeddedStyle:NO];
    __weak AxsDialMateBlockListController *weakSelf = self;
    vc.axs_dialmate_addToWhitelistHandler = ^(NSString *number) {
        if (!number.length) return;
        NSDictionary *prefs = axs_dialmate_readPreferences();
        NSString *existing = [prefs[@"whitelist"] isKindOfClass:[NSString class]] ? prefs[@"whitelist"] : @"";
        NSString *trimmed = [existing stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *updated = trimmed.length
            ? ([trimmed containsString:number] ? trimmed : [NSString stringWithFormat:@"%@,%@", trimmed, number])
            : number;
        NSError *err = nil;
        BOOL ok = axs_dialmate_writePreference(@"whitelist", updated, &err);
        [weakSelf reloadSpecifiers];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:ok ? @"已加入白名单" : @"写入失败"
            message:ok ? [NSString stringWithFormat:@"号码 %@ 已加入白名单，后续来电将自动放行。", number]
                       : (err.localizedDescription ?: @"无法保存白名单设置。")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        UIViewController *presenter = weakSelf.navigationController.topViewController ?: weakSelf;
        [presenter presentViewController:alert animated:YES completion:nil];
    };
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)axs_dialmate_showGuardDatabaseStatus:(id)sender {
    [self.view endEditing:YES];
    AxsDialMateGuardDatabaseStatus *status = axs_dialmate_inspectGuardDatabase();
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"本地管家数据库状态"
        message:[status axs_dialmate_summaryText]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制目录路径" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = status.directoryPath ?: axs_dialmate_guardDatabaseDirectory();
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_copySystemGuardDB:(id)sender {
    [self.view endEditing:YES];
    NSString *copiedPath = nil;
    NSError *error = nil;
    BOOL ok = axs_dialmate_copySystemCallDirectoryToFolder(&copiedPath, &error);
    NSString *title = ok ? @"复制成功" : @"复制失败";
    NSString *msg = ok
        ? [NSString stringWithFormat:@"已拷贝至本地目录：\n%@\n\n现在可直接读取，不再依赖系统电话识别开关。", copiedPath]
        : (error.localizedDescription ?: @"未能读取或复制系统 CallDirectory.db。");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_testBlockRule:(id)sender {
    [self.view endEditing:YES];
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"测试号码拦截规则"
        message:@"输入测试来电号码（可选填模拟管家标记，如「诈骗电话」「房产中介」），将联合真实管家库与当前开关判定。"
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"号码，如 17012345678、+12125551234 或留空";
        textField.keyboardType = UIKeyboardTypePhonePad;
    }];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"可选：模拟管家标记（如 诈骗电话 / 保险推销）";
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak AxsDialMateBlockListController *weakSelf = self;
    [prompt addAction:[UIAlertAction actionWithTitle:@"开始测试" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *number = prompt.textFields.firstObject.text ?: @"";
        NSString *simLabel = prompt.textFields.count > 1 ? (prompt.textFields[1].text ?: @"") : @"";
        NSDictionary *settings = axs_dialmate_readPreferences();
        AxsDialMateGuardMatch *dbMatch = number.length ? axs_dialmate_lookupGuardNumber(number) : nil;
        NSString *effectiveLabel = simLabel.length ? simLabel : dbMatch.label;
        BOOL blockedByGuard = dbMatch ? dbMatch.blockedByGuard : NO;

        AxsDialMateBlockReason stranger = axs_dialmate_evaluateCallBlockWithGuardLabel(
            settings, number, YES, NO, NO, NO, effectiveLabel, blockedByGuard);
        AxsDialMateBlockReason contact = axs_dialmate_evaluateCallBlockWithGuardLabel(
            settings, number, YES, NO, NO, YES, effectiveLabel, blockedByGuard);
        NSString *displayNumber = number.length ? number : @"（空 / 未知号码）";
        NSString *guardInfo = dbMatch.label.length
            ? [NSString stringWithFormat:@"%@（%@）", dbMatch.label, axs_dialmate_friendlyGuardNameForBundleID(dbMatch.sourceBundleID)]
            : (simLabel.length ? [NSString stringWithFormat:@"%@（模拟）", simLabel] : @"无匹配");
        NSString *message = [NSString stringWithFormat:@"号码：%@\n管家库标记：%@\n陌生来电：%@\n通讯录联系人：%@",
            displayNumber,
            guardInfo,
            axs_dialmate_blockReasonTitle(stranger),
            axs_dialmate_blockReasonTitle(contact)];
        UIAlertController *result = [UIAlertController alertControllerWithTitle:@"判定结果"
            message:message preferredStyle:UIAlertControllerStyleAlert];
        [result addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [weakSelf presentViewController:result animated:YES completion:nil];
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}

@end

#pragma mark - 振动(原 CallAssistVibration)

@interface AxsDialMateVibrationListController : AxsDialMateRootListController
@end

@implementation AxsDialMateVibrationListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateVibration"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    if ([[specifier propertyForKey:@"key"] isEqualToString:@"vibrationLevel"]) {
        axs_dialmate_playVibration(axs_dialmate_vibrationLevelFromValue(value));
    }
}

- (void)axs_dialmate_testVibration:(id)sender {
    id stored = axs_dialmate_readPreferences()[@"vibrationLevel"];
    axs_dialmate_playVibration(axs_dialmate_vibrationLevelFromValue(stored));
}

@end

#pragma mark - 状态栏子页面公共基类

@interface AxsDialMateStatusBarBaseController : AxsDialMateRootListController
@end

@implementation AxsDialMateStatusBarBaseController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}

- (void)viewWillDisappear:(BOOL)animated {
    [self.view endEditing:YES];
    [super viewWillDisappear:animated];
}

- (void)axs_dialmate_resetPreferenceDefaults:(NSDictionary<NSString *, id> *)defaults
                                       title:(NSString *)title
                                     message:(NSString *)message {
    [self.view endEditing:YES];
    NSError *error = nil;
    for (NSString *key in defaults) {
        if (!axs_dialmate_writePreference(key, defaults[key], &error)) break;
    }
    [self reloadSpecifiers];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:error ? @"重置失败" : title
        message:error ? (error.localizedDescription ?: @"写入配置失败") : message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_previewStatusBar:(id)sender {
    (void)sender;
    [self.view endEditing:YES];
    NSDictionary *settings = axs_dialmate_readPreferences();
    AxsDialMateBatterySnapshot *battery = axs_dialmate_readBatterySnapshot();
    NSString *timeText = axs_dialmate_formatRichTimePlainText(settings, [NSDate date], battery);
    NSString *speedText = ([settings[@"isStateSpeed"] isKindOfClass:[NSNumber class]] && [settings[@"isStateSpeed"] boolValue])
        ? axs_dialmate_formatNetSpeed(settings, 180.0 * 1024.0, 24.0 * 1024.0) : nil;
    NSString *batteryText = axs_dialmate_formatBatteryInfoText(settings, battery);
    double timeX = axs_dialmate_clampedDouble(settings, @"timeOffsetX", 0.0, -60.0, 120.0);
    double timeY = axs_dialmate_clampedDouble(settings, @"timeOffsetY", 0.0, -20.0, 40.0);
    double speedX = axs_dialmate_clampedDouble(settings, @"speedPosX", 274.0, 0.0, 380.0);
    double speedY = axs_dialmate_clampedDouble(settings, @"speedPosY", 3.0, 0.0, 80.0);
    double speedFont = axs_dialmate_clampedDouble(settings, @"speedFontSize", 10.0, 7.0, 18.0);
    double batX = axs_dialmate_clampedDouble(settings, @"batteryInfoPosX", 316.0, 0.0, 380.0);
    double batY = axs_dialmate_clampedDouble(settings, @"batteryInfoPosY", 38.0, 0.0, 80.0);

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (timeText.length || timeX != 0.0 || timeY != 0.0) {
        [lines addObject:[NSString stringWithFormat:@"时间（偏移 %.0f, %.0f）：\n%@",
                          timeX, timeY, timeText ?: @"系统默认"]];
    }
    if (speedText.length) {
        [lines addObject:[NSString stringWithFormat:@"网速（%.0fpt · 坐标 %.0f, %.0f）：%@",
                          speedFont, speedX, speedY, speedText]];
    }
    if ([settings[@"isShowCPUFrequency"] isEqual:@YES]) {
        double x = axs_dialmate_clampedDouble(settings, @"cpuFrequencyPosX", 12.0, 0.0, 380.0);
        double y = axs_dialmate_clampedDouble(settings, @"cpuFrequencyPosY", 38.0, 0.0, 80.0);
        [lines addObject:[NSString stringWithFormat:@"CPU 频率（坐标 %.0f, %.0f）", x, y]];
    }
    if ([settings[@"isBatteryInfoSeparatePositions"] isEqual:@YES]) {
        for (NSUInteger index = 0; index < sizeof(AxsDialMateBatteryMetrics) / sizeof(AxsDialMateBatteryMetrics[0]); index++) {
            AxsDialMateBatteryMetricLayout metric = AxsDialMateBatteryMetrics[index];
            if (![settings[metric.enabledKey] isEqual:@YES]) continue;
            double x = axs_dialmate_clampedDouble(settings, metric.xKey, 316.0, 0.0, 380.0);
            double y = axs_dialmate_clampedDouble(settings, metric.yKey, metric.defaultY, 0.0, 80.0);
            NSString *text = axs_dialmate_formatBatteryMetric(metric.enabledKey, battery) ?: @"—";
            [lines addObject:[NSString stringWithFormat:@"%@（坐标 %.0f, %.0f）：%@", metric.title, x, y, text]];
        }
    } else if (batteryText.length) {
        [lines addObject:[NSString stringWithFormat:@"电池信息（坐标 %.0f, %.0f）：%@",
                          batX, batY, batteryText]];
    }
    NSString *message = lines.count
        ? [lines componentsJoinedByString:@"\n"]
        : @"当前未开启任何状态栏文本或坐标增强项，将保持系统默认显示。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"状态栏预览"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - 状态栏时间

@interface AxsDialMateStatusBarTimeListController : AxsDialMateStatusBarBaseController
@end

@implementation AxsDialMateStatusBarTimeListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateStatusBarTime"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_showTimeFormatHelp:(id)sender {
    (void)sender;
    [self.view endEditing:YES];
    NSString *help =
        @"【常用关键字】\n"
        @"HH/h=时  mm=分  ss=秒  MM=月  dd=日\n"
        @"E=周几  E1=单字  EEEE=星期几\n"
        @"N=农历月日  N1=农历月  N2=农历日  N4=生肖\n"
        @"SC=时辰  a=时段（上午/夜晚）  DL=电流  DW=温度\n\n"
        @"【分段样式参数】\n"
        @"{格式=...,大小=13,加粗=0.5,文字颜色=#000000,文字颜色二=#FFFFFF,背景颜色=...,字距=-0.5,偏移=1,换行=1}\n\n"
        @"点击下方按钮可直接套用电话助手风格模板并切到「自定义」：";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"时间格式语法说明"
                                                                   message:help
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateStatusBarTimeListController *weakSelf = self;
    void (^applyTemplate)(NSString *) = ^(NSString *tpl) {
        axs_dialmate_writePreference(@"timeFormatParma", tpl, nil);
        axs_dialmate_writePreference(@"timeFormatPreset", @(3), nil);
        [weakSelf reloadSpecifiers];
    };
    [alert addAction:[UIAlertAction actionWithTitle:@"套用：双行农历 + 时间周几" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        applyTemplate(@"{格式=MM/dd N,大小=8.5,换行=1}{格式=HH:mm,大小=13.5,加粗=0.6} {格式=E,大小=9,加粗=0.4}");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"套用：时间 + 时段 + 年月日" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        applyTemplate(@"{格式=a,大小=8.5} {格式=HH:mm,大小=13,加粗=0.6,换行=1}{格式=MM-dd EEEE,大小=8.5}");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"套用：双行时分秒 + 星期" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        applyTemplate(@"{格式=HH:mm:ss,大小=12.5,加粗=0.6,换行=1}{格式=MM/dd E,大小=8.5}");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_resetTimeCoords:(id)sender {
    (void)sender;
    [self axs_dialmate_resetPreferenceDefaults:@{
        @"timeLineSpacing": @(0),
        @"timeOffsetX": @(0),
        @"timeOffsetY": @(0),
    } title:@"时间位置已重置" message:@"时间行距与偏移坐标已恢复默认值。"];
}

@end

#pragma mark - 实时网速

@interface AxsDialMateStatusBarSpeedListController : AxsDialMateStatusBarBaseController
@end

@implementation AxsDialMateStatusBarSpeedListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateStatusBarSpeed"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_resetSpeedCoords:(id)sender {
    (void)sender;
    [self axs_dialmate_resetPreferenceDefaults:@{
        @"speedFontSize": @(10),
        @"speedPosX": @(274),
        @"speedPosY": @(3),
    } title:@"网速样式已重置" message:@"网速字号与坐标已恢复默认值。"];
}

@end

#pragma mark - 电池增强与详情

@interface AxsDialMateBatteryListController : AxsDialMateStatusBarBaseController
@property (nonatomic, strong) NSDictionary<NSString *, PSSpecifier *> *axs_dialmate_savedSpecifiers;
@end

@implementation AxsDialMateBatteryListController

- (NSArray<NSString *> *)axs_dialmate_sharedCoordIDs {
    return @[@"batteryInfoPosX", @"batteryInfoPosY"];
}

- (NSArray<NSString *> *)axs_dialmate_separateCoordIDs {
    return @[
        @"batteryCurrentPosX", @"batteryCurrentPosY",
        @"batteryPowerPosX", @"batteryPowerPosY",
        @"batteryTemperaturePosX", @"batteryTemperaturePosY",
    ];
}

- (NSArray<PSSpecifier *> *)axs_dialmate_specifiersForIDs:(NSArray<NSString *> *)ids {
    NSMutableArray<PSSpecifier *> *result = [NSMutableArray arrayWithCapacity:ids.count];
    for (NSString *identifier in ids) {
        PSSpecifier *spec = self.axs_dialmate_savedSpecifiers[identifier];
        if (spec) [result addObject:spec];
    }
    return result;
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateBattery"
                                                  target:self] mutableCopy];
        NSMutableDictionary<NSString *, PSSpecifier *> *saved = [NSMutableDictionary dictionary];
        for (PSSpecifier *spec in _specifiers) {
            if (spec.identifier.length > 0) {
                saved[spec.identifier] = spec;
            }
        }
        self.axs_dialmate_savedSpecifiers = saved;

        BOOL separate = [axs_dialmate_readPreferences()[@"isBatteryInfoSeparatePositions"] boolValue];
        NSArray<NSString *> *idsToHide = separate
            ? [self axs_dialmate_sharedCoordIDs]
            : [self axs_dialmate_separateCoordIDs];
        [_specifiers removeObjectsInArray:[self axs_dialmate_specifiersForIDs:idsToHide]];
    }
    return _specifiers;
}

- (void)axs_dialmate_updateBatteryCoordRowsForSeparate:(BOOL)separate animated:(BOOL)animated {
    PSSpecifier *anchor = self.axs_dialmate_savedSpecifiers[@"batterySeparateToggle"];
    if (!anchor) return;
    NSArray<PSSpecifier *> *toHide = [self axs_dialmate_specifiersForIDs:
        separate ? [self axs_dialmate_sharedCoordIDs] : [self axs_dialmate_separateCoordIDs]];
    NSArray<PSSpecifier *> *toShow = [self axs_dialmate_specifiersForIDs:
        separate ? [self axs_dialmate_separateCoordIDs] : [self axs_dialmate_sharedCoordIDs]];

    NSMutableArray<PSSpecifier *> *actuallyHide = [NSMutableArray array];
    for (PSSpecifier *spec in toHide) {
        if ([_specifiers containsObject:spec]) [actuallyHide addObject:spec];
    }
    if (actuallyHide.count > 0) {
        [self removeContiguousSpecifiers:actuallyHide animated:animated];
    }

    NSMutableArray<PSSpecifier *> *actuallyShow = [NSMutableArray array];
    for (PSSpecifier *spec in toShow) {
        if (![_specifiers containsObject:spec]) [actuallyShow addObject:spec];
    }
    if (actuallyShow.count > 0) {
        [self insertContiguousSpecifiers:actuallyShow afterSpecifier:anchor animated:animated];
    }
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqualToString:@"batteryBreathColor"] && [value isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length > 0) {
            NSString *normalized = axs_dialmate_normalizedHexColor(trimmed);
            if (!normalized) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"颜色值格式无效"
                    message:@"请输入十六进制色值（如 #34C759、#00E5FF、#FF9500），或留空跟随系统颜色。"
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                [self reloadSpecifier:specifier];
                return;
            }
            value = normalized;
        } else {
            value = @"";
        }
    }
    [super setPreferenceValue:value specifier:specifier];
    if ([key isEqualToString:@"batteryBreathColor"]) {
        [self reloadSpecifier:specifier];
    } else if ([key isEqualToString:@"isBatteryInfoSeparatePositions"]) {
        [self axs_dialmate_updateBatteryCoordRowsForSeparate:[value boolValue] animated:YES];
    }
}

- (void)axs_dialmate_showBatteryDetail:(id)sender {
    (void)sender;
    [self.view endEditing:YES];
    NSDictionary *settings = axs_dialmate_readPreferences();
    id styleObj = settings[@"ShowBtWinStyle"];
    NSInteger style = [styleObj isKindOfClass:[NSNumber class]] ? [styleObj integerValue] : 3;
    [AxsDialMateBatteryDetailPresenter.axs_dialmate_shared axs_dialmate_showWithStyle:style];
}

- (void)axs_dialmate_resetBatteryCoords:(id)sender {
    (void)sender;
    NSMutableDictionary<NSString *, NSNumber *> *defaults = [@{
        @"batteryInfoPosX": @(316),
        @"batteryInfoPosY": @(38),
    } mutableCopy];
    for (NSUInteger index = 0; index < sizeof(AxsDialMateBatteryMetrics) / sizeof(AxsDialMateBatteryMetrics[0]); index++) {
        AxsDialMateBatteryMetricLayout metric = AxsDialMateBatteryMetrics[index];
        defaults[metric.xKey] = @(316);
        defaults[metric.yKey] = @(metric.defaultY);
    }
    [self axs_dialmate_resetPreferenceDefaults:defaults
                                         title:@"电池坐标已重置"
                                       message:@"电池信息统一坐标及独立坐标均已恢复默认值。"];
}

@end

#pragma mark - CPU 频率与运营商

@interface AxsDialMateStatusBarOtherListController : AxsDialMateStatusBarBaseController
@end

@implementation AxsDialMateStatusBarOtherListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateStatusBarOther"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_resetCPUCoords:(id)sender {
    (void)sender;
    [self axs_dialmate_resetPreferenceDefaults:@{
        @"cpuFrequencyPosX": @(12),
        @"cpuFrequencyPosY": @(38),
    } title:@"CPU 频率坐标已重置" message:@"CPU 频率坐标已恢复默认值。"];
}

- (void)axs_dialmate_resetStatusBarCoords:(id)sender {
    (void)sender;
    NSMutableDictionary<NSString *, NSNumber *> *defaults = [@{
        @"timeLineSpacing": @(0),
        @"timeOffsetX": @(0),
        @"timeOffsetY": @(0),
        @"speedPosX": @(274),
        @"speedPosY": @(3),
        @"speedFontSize": @(10),
        @"batteryInfoPosX": @(316),
        @"batteryInfoPosY": @(38),
        @"cpuFrequencyPosX": @(12),
        @"cpuFrequencyPosY": @(38),
    } mutableCopy];
    for (NSUInteger index = 0; index < sizeof(AxsDialMateBatteryMetrics) / sizeof(AxsDialMateBatteryMetrics[0]); index++) {
        AxsDialMateBatteryMetricLayout metric = AxsDialMateBatteryMetrics[index];
        defaults[metric.xKey] = @(316);
        defaults[metric.yKey] = @(metric.defaultY);
    }
    [self axs_dialmate_resetPreferenceDefaults:defaults
                                         title:@"全部状态栏坐标已重置"
                                       message:@"时间、网速、CPU 频率与电池信息坐标已全部恢复默认值。"];
}

@end

#pragma mark - 性能与温控

@interface AxsDialMateThermalListController : AxsDialMateRootListController
@end

@implementation AxsDialMateThermalListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateThermal" target:self] mutableCopy];
    }
    return _specifiers;
}

@end

#pragma mark - 桌面外观与锁屏

@interface AxsDialMateAppearanceListController : AxsDialMateRootListController
@end

@implementation AxsDialMateAppearanceListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateAppearance"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

@end

#pragma mark - 手势与系统控制

@interface AxsDialMateSystemControlListController : AxsDialMateRootListController
@end

@implementation AxsDialMateSystemControlListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateSystemControl"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

@end
