#pragma once

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <sys/stat.h>
#import "AxsDialMatePaths.h"

static NSString * const AxsDialMatePreferencesDomain = @"com.axs.dialmate";
static NSString * const AxsDialMatePreferencesChanged = @"com.axs.dialmate.preferences-changed";

static inline NSDictionary *axs_dialmate_readPreferences(void) {
    NSString *path = axs_dialmate_preferencesPath();
    NSDictionary *values = path.length > 0 ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    if ([values isKindOfClass:[NSDictionary class]]) {
        return values;
    }
    // Compatibility fallback, not a second writable file location.
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:AxsDialMatePreferencesDomain];
    [defaults synchronize];
    return [defaults persistentDomainForName:AxsDialMatePreferencesDomain] ?: @{};
}

// The PreferenceBundle is the only caller allowed to write.
static inline BOOL axs_dialmate_replacePreferences(NSDictionary *values, NSError **error) {
    NSString *path = axs_dialmate_preferencesPath();
    if (![values isKindOfClass:[NSDictionary class]] || path.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AxsDialMatePreferencesDomain code:1
                                    userInfo:@{NSLocalizedDescriptionKey: @"Invalid preference path or dictionary"}];
        }
        return NO;
    }
    NSFileManager *manager = [NSFileManager defaultManager];
    if (![manager createDirectoryAtPath:[path stringByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:error]) {
        return NO;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:values
                         format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:error]) {
        return NO;
    }
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:AxsDialMatePreferencesDomain];
    // Mirror the whole snapshot so cfprefsd cannot flush stale unrelated keys.
    [defaults setPersistentDomain:values forName:AxsDialMatePreferencesDomain];
    [defaults synchronize];
    chmod(path.fileSystemRepresentation, 0644);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)AxsDialMatePreferencesChanged, NULL, NULL, true);
    return YES;
}

static inline BOOL axs_dialmate_resetPreferences(NSError **error) {
    return axs_dialmate_replacePreferences(@{}, error);
}

static inline BOOL axs_dialmate_writePreference(NSString *key, id value, NSError **error) {
    NSString *path = axs_dialmate_preferencesPath();
    if (key.length == 0 || path.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AxsDialMatePreferencesDomain code:1
                                    userInfo:@{NSLocalizedDescriptionKey: @"Invalid preference path or key"}];
        }
        return NO;
    }
    NSFileManager *manager = [NSFileManager defaultManager];
    NSMutableDictionary *values;
    if ([manager fileExistsAtPath:path]) {
        NSData *existing = [NSData dataWithContentsOfFile:path options:0 error:error];
        id decoded = existing ? [NSPropertyListSerialization propertyListWithData:existing
                         options:NSPropertyListMutableContainers format:NULL error:error] : nil;
        if (![decoded isKindOfClass:[NSDictionary class]]) {
            if (error && !*error) {
                *error = [NSError errorWithDomain:AxsDialMatePreferencesDomain code:2
                                        userInfo:@{NSLocalizedDescriptionKey: @"Preferences are not a dictionary"}];
            }
            return NO;
        }
        values = [decoded mutableCopy];
    } else {
        values = [axs_dialmate_readPreferences() mutableCopy];
    }
    if (value) values[key] = value;
    else [values removeObjectForKey:key];
    return axs_dialmate_replacePreferences(values, error);
}
