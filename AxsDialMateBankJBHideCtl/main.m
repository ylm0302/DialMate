#import <Foundation/Foundation.h>
#import <errno.h>
#import <roothide.h>
#import <sys/stat.h>
#import <unistd.h>

static BOOL axs_dialmate_icbcfix_write(NSDictionary *values, NSString *path, mode_t mode, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:values
        format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:error]) return NO;
    if (chmod(path.fileSystemRepresentation, mode) != 0 || chown(path.fileSystemRepresentation, 501, 501) != 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        return NO;
    }
    return YES;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2 || (strcmp(argv[1], "enable") && strcmp(argv[1], "restore"))) {
            fputs("用法：AxsDialMateBankJBHideCtl enable|restore\n", stderr);
            return 2;
        }
        NSString *path = jbroot(@"/var/mobile/Library/RootHide/cn.zqbb.inject.plist");
        NSString *directory = jbroot(@"/var/mobile/Library/AxsDialMateBankJBHide");
        NSString *statePath = [directory stringByAppendingPathComponent:@"state.plist"];
        NSArray<NSString *> *keys = @[@"ICBCBankTest", @"YCReBank"];
        BOOL enable = strcmp(argv[1], "enable") == 0;
        NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:statePath];
        if (!enable && !state) return 0;
        NSDictionary *existing = [NSDictionary dictionaryWithContentsOfFile:path];
        if (![existing isKindOfClass:NSDictionary.class]) {
            fputs("无法读取 RootHide 注入配置，未覆盖原文件。\n", stderr);
            return 1;
        }
        NSError *error = nil;
        if (enable && !state) {
            if (![NSFileManager.defaultManager createDirectoryAtPath:directory
                    withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
                fprintf(stderr,"建立备份目录失败：%s\n",error.localizedDescription.UTF8String);
                return 1;
            }
            NSMutableDictionary *saved = [NSMutableDictionary dictionary];
            for (NSString *key in keys) {
                id previous = existing[key];
                NSMutableDictionary *entry = [@{@"hadKey":@(previous != nil)} mutableCopy];
                if (previous) entry[@"previousValue"] = previous;
                saved[key] = entry;
            }
            if (!axs_dialmate_icbcfix_write(saved, statePath, 0600, &error)) {
                fprintf(stderr,"保存原始配置失败：%s\n",error.localizedDescription.UTF8String);
                return 1;
            }
            state = saved;
        }
        NSMutableDictionary *updated = [existing mutableCopy];
        for (NSString *key in keys) {
            if (enable) {
                updated[key] = @YES;
            } else if ([existing[key] isEqual:@YES] && [state[key] isKindOfClass:NSDictionary.class]) {
                NSDictionary *entry = state[key];
                if ([entry[@"hadKey"] boolValue]) updated[key] = entry[@"previousValue"];
                else [updated removeObjectForKey:key];
            }
        }
        if (![updated isEqual:existing] && !axs_dialmate_icbcfix_write(updated, path, 0644, &error)) {
            fprintf(stderr,"写入银行注入配置失败：%s\n",error.localizedDescription.UTF8String);
            return 1;
        }
        if (!enable && ![NSFileManager.defaultManager removeItemAtPath:statePath error:&error]) {
            fprintf(stderr,"移除恢复状态失败：%s\n",error.localizedDescription.UTF8String);
            return 1;
        }
        puts(enable ? "已开启工行和邮储专用模块加载。" : "已恢复银行应用原注入配置。");
        return 0;
    }
}
