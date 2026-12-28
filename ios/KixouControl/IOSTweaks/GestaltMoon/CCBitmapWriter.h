#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
BOOL CCWriteCPBitmap(CGImageRef image, NSURL *path, NSError * _Nullable * _Nullable error);
CGImageRef _Nullable CCCopyCPBitmapImage(NSURL *path, NSError * _Nullable * _Nullable error) CF_RETURNS_RETAINED;
BOOL CCBitmapWriterIsAvailable(void);
NS_ASSUME_NONNULL_END
