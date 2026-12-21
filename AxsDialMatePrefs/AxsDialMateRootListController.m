#import "AxsDialMateRootListController.h"
#import "AxsDialMateBackup.h"
#import "AxsDialMatePreferences.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface AxsDialMateRootListController () <UIDocumentPickerDelegate>
@end

@implementation AxsDialMateRootListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateRoot"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return nil;
    return axs_dialmate_readPreferences()[key] ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    NSError *error = nil;
    if (!axs_dialmate_writePreference(key, value, &error)) {
        [self axs_dialmate_showAlertWithTitle:@"设置未保存"
                                      message:(error.localizedDescription ?: @"请检查配置文件路径和写入权限。")];
        [self reloadSpecifiers];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([PSListController instancesRespondToSelector:_cmd]) {
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    }
    if ([cell isKindOfClass:[AxsDialMateSliderCell class]]) {
        AxsDialMateSliderCell *sliderCell = (AxsDialMateSliderCell *)cell;
        sliderCell.handler = self;
        [sliderCell axs_dialmate_reloadState];
    }
}

- (double)axs_dialmate_sliderValueForSpecifier:(PSSpecifier *)specifier {
    id value = [self readPreferenceValue:specifier];
    return [value isKindOfClass:[NSNumber class]] ? [value doubleValue] : 0.0;
}

- (void)axs_dialmate_setSliderValue:(double)value specifier:(PSSpecifier *)specifier {
    double minimum = [[specifier propertyForKey:@"min"] doubleValue];
    double maximum = [[specifier propertyForKey:@"max"] doubleValue];
    if (!isfinite(minimum)) minimum = 0.0;
    if (!isfinite(maximum) || maximum <= minimum) maximum = minimum + 1.0;
    if (!isfinite(value)) value = minimum;
    [self setPreferenceValue:@(fmax(minimum, fmin(maximum, value))) specifier:specifier];
}

#pragma mark - 备份 / 恢复 / 重置配置文件

- (void)axs_dialmate_showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_configurePopoverForController:(UIViewController *)controller {
    UIPopoverPresentationController *popover = controller.popoverPresentationController;
    if (!popover) return;
    popover.sourceView = self.view;
    CGRect bounds = self.view.bounds;
    popover.sourceRect = CGRectMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds), 1.0, 1.0);
    popover.permittedArrowDirections = 0;
}

- (void)axs_dialmate_backupConfig:(id)sender {
    [self.view endEditing:YES];
    NSDictionary *settings = axs_dialmate_readPreferences() ?: @{};
    NSString *savedPath = nil;
    NSError *error = nil;
    if (!axs_dialmate_saveBackupDictionaryToDirectory(settings, axs_dialmate_backupDirectory(), &savedPath, &error)) {
        [self axs_dialmate_showAlertWithTitle:@"备份失败"
                                      message:(error.localizedDescription ?: @"无法写入备份文件，请检查目录权限。")];
        return;
    }

    NSString *msg = [NSString stringWithFormat:@"已备份当前配置（共 %lu 项设置，重复备份自动覆盖）至：\n%@",
                     (unsigned long)settings.count, savedPath];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"备份成功"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateRootListController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"导出 / 分享备份文件"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSURL *fileURL = [NSURL fileURLWithPath:savedPath];
        UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                               applicationActivities:nil];
        [weakSelf axs_dialmate_configurePopoverForController:activity];
        [weakSelf presentViewController:activity animated:YES completion:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制路径"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = savedPath;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_dialmate_restoreConfig:(id)sender {
    [self.view endEditing:YES];
    NSArray<NSString *> *backups = axs_dialmate_listBackupFilesInDirectory(axs_dialmate_backupDirectory());
    NSString *message = backups.count > 0
        ? @"选择本地备份文件，或从「文件」App 导入配置文件："
        : @"本地备份目录暂无文件，可从「文件」App 导入 .plist 配置文件。";

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"恢复配置文件"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak AxsDialMateRootListController *weakSelf = self;
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm";
    NSFileManager *fm = [NSFileManager defaultManager];

    NSUInteger limit = MIN(backups.count, (NSUInteger)8);
    for (NSUInteger i = 0; i < limit; i++) {
        NSString *path = backups[i];
        NSString *fileName = path.lastPathComponent;
        NSDate *modDate = [fm attributesOfItemAtPath:path error:nil].fileModificationDate;
        NSString *title = modDate
            ? [NSString stringWithFormat:@"%@（%@）", fileName, [fmt stringFromDate:modDate]]
            : fileName;
        [sheet addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [weakSelf axs_dialmate_loadAndConfirmRestoreFromPath:path displayName:fileName];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"从「文件」App 选择..."
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePropertyList, UTTypeData]
                                                                        asCopy:YES];
        picker.delegate = weakSelf;
        picker.allowsMultipleSelection = NO;
        [weakSelf presentViewController:picker animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self axs_dialmate_configurePopoverForController:sheet];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)axs_dialmate_confirmAndApplyBackupDictionary:(NSDictionary *)dict displayName:(NSString *)displayName {
    NSString *name = displayName.length > 0 ? displayName : @"所选文件";
    NSString *msg = [NSString stringWithFormat:@"将使用「%@」（共 %lu 项设置）覆盖当前全部配置并立即生效。",
                     name, (unsigned long)dict.count];
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"确认恢复配置文件？"
                                                                     message:msg
                                                              preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateRootListController *weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"恢复"
                                                style:UIAlertActionStyleDestructive
                                              handler:^(UIAlertAction *action) {
        NSError *writeError = nil;
        if (!axs_dialmate_replacePreferences(dict, &writeError)) {
            [weakSelf axs_dialmate_showAlertWithTitle:@"恢复失败"
                                              message:(writeError.localizedDescription ?: @"写入配置文件失败，请检查权限。")];
            return;
        }
        [weakSelf reloadSpecifiers];
        NSString *okMsg = [NSString stringWithFormat:@"已恢复 %lu 项配置并立即生效。若涉及「禁用桌面资源库」变更，请注销桌面（Respring）。",
                           (unsigned long)dict.count];
        [weakSelf axs_dialmate_showAlertWithTitle:@"恢复成功" message:okMsg];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)axs_dialmate_loadAndConfirmRestoreFromPath:(NSString *)path displayName:(NSString *)displayName {
    NSError *error = nil;
    NSDictionary *dict = axs_dialmate_loadBackupDictionaryFromPath(path, &error);
    if (!dict) {
        [self axs_dialmate_showAlertWithTitle:@"无法读取备份文件"
                                      message:(error.localizedDescription ?: @"文件格式无效或无读取权限。")];
        return;
    }
    [self axs_dialmate_confirmAndApplyBackupDictionary:dict
                                           displayName:(displayName.length > 0 ? displayName : path.lastPathComponent)];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL accessed = [url startAccessingSecurityScopedResource];
    NSString *path = url.path;
    NSString *name = url.lastPathComponent ?: @"所选文件";
    NSError *error = nil;
    NSDictionary *dict = axs_dialmate_loadBackupDictionaryFromPath(path, &error);
    if (accessed) {
        [url stopAccessingSecurityScopedResource];
    }
    if (!dict) {
        [self axs_dialmate_showAlertWithTitle:@"无法读取备份文件"
                                      message:(error.localizedDescription ?: @"文件格式无效或无读取权限。")];
        return;
    }
    [self axs_dialmate_confirmAndApplyBackupDictionary:dict displayName:name];
}

- (void)axs_dialmate_resetConfig:(id)sender {
    [self.view endEditing:YES];
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"确认重置配置文件？"
        message:@"将清空来电伴侣的全部自定义设置并恢复为初始默认状态（插件总开关将关闭）。本地备份目录中的备份文件不会被删除。"
        preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateRootListController *weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"重置"
                                                style:UIAlertActionStyleDestructive
                                              handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if (!axs_dialmate_resetPreferences(&error)) {
            [weakSelf axs_dialmate_showAlertWithTitle:@"重置失败"
                                              message:(error.localizedDescription ?: @"无法重置配置文件，请检查写入权限。")];
            return;
        }
        [weakSelf reloadSpecifiers];
        [weakSelf axs_dialmate_showAlertWithTitle:@"重置成功"
                                          message:@"所有配置已恢复为默认状态。"];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

@end
