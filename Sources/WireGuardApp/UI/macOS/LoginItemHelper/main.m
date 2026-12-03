// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

#import <Cocoa/Cocoa.h>

int main(int argc, char *argv[])
{
    NSString *appId = [NSBundle.mainBundle objectForInfoDictionaryKey:@"com.wireguard.macos.app_id"];
    if (!appId)
        return 1;
    // Developer ID 分发版本：helper 不带沙盒也不带 App Group，
    // 时间戳写到 ~/Library/Application Support/<主 App Bundle ID>/，主 App 从同一路径读取。
    NSURL *supportUrl = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    if (!supportUrl)
        return 2;
    NSURL *containerUrl = [supportUrl URLByAppendingPathComponent:appId isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:containerUrl withIntermediateDirectories:YES attributes:nil error:nil];
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (![[NSData dataWithBytes:&now length:sizeof(now)] writeToURL:[containerUrl URLByAppendingPathComponent:@"login-helper-timestamp.bin"] atomically:YES])
    return 3;

    NSCondition *condition = [[NSCondition alloc] init];
    NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:appId];
    if (!appURL)
       return 4;
    NSWorkspaceOpenConfiguration *openConfiguration = [NSWorkspaceOpenConfiguration configuration];
    openConfiguration.activates = NO;
    openConfiguration.addsToRecentItems = NO;
    openConfiguration.hides = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:openConfiguration completionHandler:^(NSRunningApplication * _Nullable app, NSError * _Nullable error) {
        [condition signal];
    }];
    [condition wait];
    return 0;
}
