//
//  KixouLiveContainerGlue.m
//  Kixou Control · LiveContainer
//
//  Glue between Kixou's Swift UI and the vendored LiveContainer sources.
//

#import "KixouLiveContainerGlue.h"
#import "LiveContainer/LCSharedUtils.h"
#import "LiveContainerSwiftUI/Utilities/LCUtils.h"
#import "LiveContainerSwiftUI/codesign/CodeSigner.h"

// LiveContainer asks OfflineClassicModeProbe for the default classic mode of a
// guest app. Kixou Control always launches guests in the standard (non
// classic) mode, so the probe is not vendored and this returns mode 0.
NSNumber *LCGetDefaultClassicMode(NSURL *appURL) {
    (void)appURL;
    return @0;
}

NSString *KixouLCCertificateTeamID(NSData *data, NSString *password) {
    if (!data.length) return nil;
    NSError *ignored = nil;
    LCCertWrapper *certificate = [LCCertWrapper certificateWithPKCS12Data:data password:password error:&ignored];
    return certificate.organizationalUnit;
}

BOOL KixouLCInspectPKCS12(NSData *data, NSString *password, NSString * _Nullable * _Nullable team) {
    if (!data.length) return NO;
    NSError *ignored = nil;
    LCCertWrapper *certificate = [LCCertWrapper certificateWithPKCS12Data:data password:password error:&ignored];
    if (!certificate) return NO;
    if (team) *team = certificate.organizationalUnit;
    return YES;
}

void KixouLCSignAppBundle(NSURL *appURL, void (^completion)(BOOL success, NSString *error)) {
    NSData *certificate = [LCUtils certificateData];
    NSString *password = [LCSharedUtils certificatePassword];
    if (!certificate.length || !password.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, @"Certificat de signature manquant.");
        });
        return;
    }
    [SecuritySigner signWithAppURL:appURL key:certificate pass:password completionHandler:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(success, success ? nil : (error.localizedDescription ?: @"La signature a échoué."));
        });
    }];
}
