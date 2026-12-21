//
//  SideStoreCertificateSync.h
//  Kixou Control · SideStoreSupport
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Kixou Control: reads the pending certificate staged by Control Center
/// (`<HOME>/KixouCertificate.plist`, HOME being Documents/SideStore for the
/// built-in SideStore) and hands it to SideStore through
/// KixouSideStoreCertificateBridge at load time, before SideStore's UI runs.
/// Does nothing outside the built-in SideStore or in LiveProcess mode.
FOUNDATION_EXPORT void KixouSyncStagedCertificate(void);

#ifdef __cplusplus
}
#endif
