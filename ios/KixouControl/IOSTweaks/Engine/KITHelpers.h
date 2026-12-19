//
//  KITHelpers.h
//  KixouControl · Tweaks iOS
//
//  Small Objective-C bridges for container identification and opening the
//  Phone / PosterBoard apps. Adapted from the techniques used by Erosion
//  (lunginspector, jailbreak.party) — GNU GPL v3.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Reads the container bundle identifier stored in the extended attributes of
/// a data container path. Returns nil when the attribute is absent.
FOUNDATION_EXPORT NSString * _Nullable KITBundleIDForPath(NSString *path);

/// Opens another app (PosterBoard, Phone) through LSApplicationWorkspace.
FOUNDATION_EXPORT BOOL KITOpenApplication(NSString *bundleID);

NS_ASSUME_NONNULL_END
