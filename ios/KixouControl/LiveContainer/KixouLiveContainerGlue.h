//
//  KixouLiveContainerGlue.h
//  Kixou Control · LiveContainer
//
//  Small C helpers around the vendored LiveContainer code so Swift does not
//  depend on the imported Objective-C selector names.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Team identifier (organizational unit) of a PKCS#12 signing identity, or
/// nil when the archive cannot be opened.
FOUNDATION_EXPORT NSString *_Nullable KixouLCCertificateTeamID(NSData *data, NSString *password);

/// Opens a PKCS#12 archive with `password`. Returns NO when the archive can't
/// be opened (wrong password or damaged file). On YES, `team` receives the
/// certificate's team identifier (organizational unit); it may be nil or
/// empty for a certificate without a team.
FOUNDATION_EXPORT BOOL KixouLCInspectPKCS12(NSData *data, NSString *password, NSString *_Nullable *_Nullable team);

NS_ASSUME_NONNULL_END
