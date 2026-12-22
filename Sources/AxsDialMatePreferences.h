#pragma once

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <errno.h>
#import <fcntl.h>
#import <stdio.h>
#import <sys/stat.h>
#import <unistd.h>
#import "AxsDialMatePaths.h"

static NSString * const AxsDialMatePreferencesDomain = @"com.nelson.dialmate";
static NSString * const AxsDialMatePreferencesChanged = @"com.nelson.dialmate.preferences-changed";

static inline NSDictionary *axs_dialmate_readPreferences(void) {
    NSString *path = axs_dialmate_preferencesPath();
    if (path.length == 0) return @{};
    // Read the canonical plist directly so cfprefsd never shadows or flushes stale partial state.
    NSDictionary *values = [NSDictionary dictionaryWithContentsOfFile:path];
    return [values isKindOfClass:[NSDictionary class]] ? values : @{};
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
    @synchronized(AxsDialMatePreferencesDomain) {
        NSFileManager *manager = [NSFileManager defaultManager];
        NSString *dir = [path stringByDeletingLastPathComponent];
        if (![manager createDirectoryAtPath:dir
                withIntermediateDirectories:YES attributes:nil error:error]) {
            return NO;
        }
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:values
                             format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
        if (!data) return NO;

        NSString *tmpPath = [NSString stringWithFormat:@"%@.%d.%p.tmp", path, getpid(), (void *)values];
        const char *tmpCPath = tmpPath.fileSystemRepresentation;
        const char *dstCPath = path.fileSystemRepresentation;
        int fd = open(tmpCPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0) {
            if (error) {
                *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno
                                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to open temp preferences file: %s", strerror(errno)]}];
            }
            return NO;
        }

        const uint8_t *bytes = (const uint8_t *)data.bytes;
        NSUInteger remaining = data.length;
        BOOL writeOK = YES;
        while (remaining > 0) {
            ssize_t written = write(fd, bytes, remaining);
            if (written < 0) {
                if (errno == EINTR) continue;
                writeOK = NO;
                break;
            }
            bytes += written;
            remaining -= (NSUInteger)written;
        }
        int savedErr = writeOK ? 0 : errno;
        if (writeOK && fchmod(fd, 0644) != 0) {
            writeOK = NO;
            savedErr = errno;
        }
        if (writeOK && fsync(fd) != 0) {
            writeOK = NO;
            savedErr = errno;
        }
        if (close(fd) != 0 && writeOK) {
            writeOK = NO;
            savedErr = errno;
        }
        if (!writeOK) {
            unlink(tmpCPath);
            if (error) {
                *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:savedErr
                                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to write preferences file: %s", strerror(savedErr)]}];
            }
            return NO;
        }
        if (rename(tmpCPath, dstCPath) != 0) {
            savedErr = errno;
            unlink(tmpCPath);
            if (error) {
                *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:savedErr
                                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to replace preferences file: %s", strerror(savedErr)]}];
            }
            return NO;
        }
    }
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
    @synchronized(AxsDialMatePreferencesDomain) {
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
            values = [NSMutableDictionary dictionary];
        }
        if (value) values[key] = value;
        else [values removeObjectForKey:key];
        return axs_dialmate_replacePreferences(values, error);
    }
}
