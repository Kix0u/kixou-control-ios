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

/// Devine le bundle d'un conteneur par ses dossiers connus (repli quand les
/// attributs étendus d'identité sont illisibles).
FOUNDATION_EXPORT NSString * _Nullable KITProbeBundleID(NSString *path);

/// Décrit en une ligne ce que l'app voit d'un conteneur : version d'iOS,
/// accessibilité, attributs étendus (longueur ou errno et valeur), plist de
/// métadonnées et repli par dossiers. Pour le journal de diagnostic.
FOUNDATION_EXPORT NSString * _Nullable KITIdentityDiagnostics(NSString *path);

/// Opens another app (PosterBoard, Phone) through LSApplicationWorkspace.
FOUNDATION_EXPORT BOOL KITOpenApplication(NSString *bundleID);

NS_ASSUME_NONNULL_END
