//
//  LCUtils.m
//  LiveContainer (trimmed for Kixou Control: signing and certificate helpers)
//
//  The original file also carried multitasking, JIT prompt and IPA sharing
//  helpers. Kixou Control only needs the signing identity plumbing used by
//  LCAppInfo when it patches and signs a guest app.
//

#import "LCUtils.h"
#import "LCAppInfo.h"
#import "../../LiveContainer/LCSharedUtils.h"
#import "../codesign/CodeSigner.h"

@implementation LCUtils

+ (NSData *)certificateData {
    NSString *group = [LCSharedUtils appGroupID];
    if (group.length && ![group isEqualToString:@"Unknown"]) {
        id data = [[[NSUserDefaults alloc] initWithSuiteName:group] objectForKey:@"LCCertificateData"];
        if ([data isKindOfClass:NSData.class]) return data;
    }
    id data = [NSUserDefaults.standardUserDefaults objectForKey:@"LCCertificateData"];
    return [data isKindOfClass:NSData.class] ? data : nil;
}

+ (NSProgress *)signAppBundleWithURL:(NSURL *)path completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    return [SecuritySigner signWithAppURL:path key:self.certificateData pass:LCSharedUtils.certificatePassword completionHandler:completionHandler];
}

+ (NSProgress *)signFilesWithURLs:(NSArray<NSURL *> *)urls completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    return [SecuritySigner signWithFileURLs:urls key:self.certificateData pass:LCSharedUtils.certificatePassword completionHandler:completionHandler];
}

+ (NSString *)getCertTeamIdWithKeyData:(NSData *)keyData password:(NSString *)password {
    NSError *ignored = nil;
    return [LCCertWrapper certificateWithPKCS12Data:keyData password:password error:&ignored].organizationalUnit;
}

// 32-bit guests need a JIT translation layer that Kixou Control does not ship.
+ (BOOL)isTXMScriptRequired {
    return NO;
}

+ (NSString *)base64EncodedUniversalJITScript {
    return nil;
}

@end
