#pragma once
#import <Foundation/Foundation.h>

// Separate from the plugin folders. Recover missing data without replacing
// explicit values, including a reset or a user-selected backup.
static inline NSString *WXRecoveryCopyPath(NSString *primary) {
    NSString *library = primary.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    return [[library stringByAppendingPathComponent:@"Application Support/WeChatMemberCenter"]
            stringByAppendingPathComponent:primary.lastPathComponent];
}

static inline BOOL WXWriteRecoveryCopy(NSString *primary, NSDictionary *values) {
    NSString *path = WXRecoveryCopyPath(primary);
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:values
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    BOOL saved = data && [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:nil] &&
        [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
    if (!saved) {
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        NSLog(@"[MemberCenter] Could not refresh recovery copy for %@", primary.lastPathComponent);
    }
    return saved;
}

// A temporarily inaccessible file (e.g. before first unlock) is not an empty store.
static inline NSDictionary *WXReadLocalDictionary(NSString *path, BOOL *blocked) {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!data) {
        *blocked = ![error.domain isEqual:NSCocoaErrorDomain] || error.code != NSFileReadNoSuchFileError;
        return nil;
    }
    id value = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    *blocked = ![value isKindOfClass:NSDictionary.class];
    return *blocked ? nil : value;
}
