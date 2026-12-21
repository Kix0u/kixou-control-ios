//
//  SideStoreCertificateSync.m
//  Kixou Control · SideStoreSupport
//
//  Kixou Control: gives Control Center's selected certificate to the
//  built-in SideStore before its UI starts.
//

#import "SideStoreCertificateSync.h"
#import "../LiveContainer/utils.h"
#import <objc/runtime.h>
#include <stdlib.h>

void KixouSyncStagedCertificate(void) {
    if (!NSUserDefaults.isSideStore || NSUserDefaults.isLiveProcess) {
        return;
    }

    // LCBootstrap points HOME at Documents/SideStore for the built-in
    // SideStore; getenv("HOME") is that path even if Foundation cached
    // NSHomeDirectory() earlier in the process.
    const char *home = getenv("HOME");
    if (!home) {
        return;
    }
    NSString *path = [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"KixouCertificate.plist"];
    NSDictionary *pending = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![pending isKindOfClass:NSDictionary.class]) {
        return;
    }

    NSData *p12 = pending[@"p12"];
    NSString *password = pending[@"password"];
    if (![p12 isKindOfClass:NSData.class] || p12.length == 0) {
        NSLog(@"[KixouCertificateSync] Pending certificate file has no p12 data.");
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        return;
    }
    if (![password isKindOfClass:NSString.class]) {
        password = @"";
    }

    Class bridge = NSClassFromString(@"KixouSideStoreCertificateBridge");
    SEL selector = NSSelectorFromString(@"adoptCertificateWithP12Data:password:");
    Method method = bridge ? class_getClassMethod(bridge, selector) : NULL;
    if (!method) {
        // Leave the file in place: the next launch retries.
        NSLog(@"[KixouCertificateSync] Certificate bridge not found in SideStore.");
        return;
    }

    // Swift returns the serial (+0, autoreleased); void * keeps ARC out of
    // the function-pointer signature and __bridge retains it in `serial`.
    typedef void *(*AdoptFn)(id, SEL, NSData *, NSString *);
    AdoptFn adopt = (AdoptFn)method_getImplementation(method);
    NSString *serial = (__bridge NSString *)(adopt(bridge, selector, p12, password));
    if (serial.length > 0) {
        NSLog(@"[KixouCertificateSync] Control Center certificate adopted by SideStore (serial %@).", serial);
    } else {
        NSLog(@"[KixouCertificateSync] SideStore refused Control Center's certificate.");
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}
