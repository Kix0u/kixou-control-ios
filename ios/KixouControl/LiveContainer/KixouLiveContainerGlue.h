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

/// Signs a guest app bundle (all nested Mach-O files) with the certificate
/// stored for LiveContainer. Runs off the main thread; completion is called on
/// the main thread.
FOUNDATION_EXPORT void KixouLCSignAppBundle(NSURL *appURL, void (^completion)(BOOL success, NSString *_Nullable error));

NS_ASSUME_NONNULL_END
