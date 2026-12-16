#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Opens a sandbox extension for `path` with hotd0g (PhotosFileProvider traversal,
/// direct bookmark resolution, or LocalStorage fid=<inode>). Returns a handle >= 0
/// on success; release it with FDReleaseAccess().
int64_t FDGrantAccess(NSString *path, NSString *_Nullable *_Nullable method);

/// Releases a sandbox extension handle returned by FDGrantAccess().
void FDReleaseAccess(int64_t handle);

NSString *FDLastGrantDiagnostic(void);

NS_ASSUME_NONNULL_END
