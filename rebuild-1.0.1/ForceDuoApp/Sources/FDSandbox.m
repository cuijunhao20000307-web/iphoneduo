#import "FDSandbox.h"
#import "Hotd0gShim.h"
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

static NSMutableString *gDiag;
static NSString *const kDiagLock = @"FDDiagLock";

static void appendDiag(NSString *line) {
    @synchronized (kDiagLock) {
        if (!gDiag) gDiag = [NSMutableString string];
        if (gDiag.length > 32768) {
            [gDiag deleteCharactersInRange:NSMakeRange(0, gDiag.length - 16384)];
        }
        [gDiag appendFormat:@"%@\n", line ?: @""];
    }
}

NSString *FDLastGrantDiagnostic(void) {
    @synchronized (kDiagLock) {
        return gDiag ? [gDiag copy] : @"";
    }
}

static void ensureLoggerInstalled(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hd_set_logger(^(NSString *line) {
            appendDiag(line);
        });
    });
}

static NSString *canonicalPath(NSString *path) {
    NSString *std = [path stringByStandardizingPath] ?: path ?: @"";
    if ([std hasPrefix:@"/var/"]) return [@"/private" stringByAppendingString:std];
    return std;
}

// Only a sandbox denial (EPERM) or missing target (ENOENT) means the token did not help;
// EACCES is ordinary file permissions, which a token never changes.
static BOOL grantOpens(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd >= 0) { close(fd); return YES; }
    return errno != EPERM && errno != ENOENT;
}

void FDReleaseAccess(int64_t handle) {
    hd_release(handle);
}

int64_t FDGrantAccess(NSString *path, NSString **method) {
    ensureLoggerInstalled();
    NSString *target = canonicalPath(path);
    if (!target.length) {
        if (method) *method = @"empty path";
        return -1;
    }

    NSDictionary *conn = hd_connect();
    if (![conn[@"ok"] boolValue]) {
        NSString *err = conn[@"error"] ?: @"VoiceShortcuts XPC connect failed";
        if (method) *method = err;
        appendDiag([NSString stringWithFormat:@"hotd0g connect failed: %@", err]);
        return -1;
    }

    NSMutableArray<NSString *> *attempts = [NSMutableArray array];
    BOOL carrierMissing = NO;

    BOOL isPhotosScope =
        [target isEqualToString:@"/private/var/mobile/Media"] ||
        [target hasPrefix:@"/private/var/mobile/Media/"] ||
        [target hasPrefix:@"/private/var/mobile/Containers/"];

    if (isPhotosScope) {
        NSDictionary *res = hd_photos_grant(target);
        int64_t handle = [res[@"handle"] longLongValue];
        if ([res[@"ok"] boolValue] && handle >= 0 && grantOpens(target)) {
            if (method) *method = [NSString stringWithFormat:@"hotd0g photos (%@)", res[@"tokenClass"] ?: @"?"];
            return handle;
        }
        if (handle >= 0) hd_release(handle);
        NSString *err = res[@"error"] ?: res[@"state"] ?: @"failed";
        if ([err isEqualToString:@"no carrier"]) carrierMissing = YES;
        [attempts addObject:[NSString stringWithFormat:@"photos: %@", err]];
    }

    struct stat st;
    if (lstat(target.fileSystemRepresentation, &st) == 0) {
        NSDictionary *res = hd_grant(target);
        int64_t handle = [res[@"handle"] longLongValue];
        if ([res[@"ok"] boolValue] && handle >= 0 && grantOpens(target)) {
            if (method) *method = [NSString stringWithFormat:@"hotd0g bookmark (%@)", res[@"tokenClass"] ?: @"?"];
            return handle;
        }
        if (handle >= 0) hd_release(handle);
        [attempts addObject:[NSString stringWithFormat:@"bookmark: %@", res[@"error"] ?: res[@"stage"] ?: @"failed"]];
    }

    BOOL isMobileRoot = [target isEqualToString:@"/private/var/mobile"] || [target hasPrefix:@"/private/var/mobile/"];
    if (isMobileRoot && !carrierMissing) {
        NSDictionary *res = hd_fid_grant(target);
        int64_t handle = [res[@"handle"] longLongValue];
        if ([res[@"ok"] boolValue] && handle >= 0 && grantOpens(target)) {
            if (method) *method = [NSString stringWithFormat:@"hotd0g fid (%@)", res[@"tokenClass"] ?: @"?"];
            return handle;
        }
        if (handle >= 0) hd_release(handle);
        [attempts addObject:[NSString stringWithFormat:@"fid: %@", res[@"detail"] ?: res[@"stage"] ?: @"failed"]];
    } else if (!isMobileRoot && !attempts.count) {
        [attempts addObject:@"outside hotd0g scope"];
    }

    NSString *summary = [attempts componentsJoinedByString:@"; "];
    if (method) *method = summary;
    appendDiag([NSString stringWithFormat:@"hotd0g %@ failed: %@", target, summary]);
    return -1;
}
