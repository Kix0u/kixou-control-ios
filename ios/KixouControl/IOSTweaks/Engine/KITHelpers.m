//
//  KITHelpers.m
//  KixouControl · Tweaks iOS
//
//  Adapted from Erosion (lunginspector, jailbreak.party) — GNU GPL v3.
//

#import "KITHelpers.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/xattr.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (bool)openApplicationWithBundleID:(NSString *)bundleID;
@end

NSString *KITBundleIDForPath(NSString *path) {
    if (path.length == 0) return nil;
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    // iOS 27.2 and later store a multi-line identity blob; earlier builds store
    // the plain bundle identifier. Try the expected attribute first, then the other.
    BOOL newFormat = version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 2);
    const char *attributes[2] = {
        "com.apple.containermanager.identity",
        "com.apple.containermanager.identifier"
    };
    if (!newFormat) {
        const char *swap = attributes[0];
        attributes[0] = attributes[1];
        attributes[1] = swap;
    }
    for (int index = 0; index < 2; index++) {
        char buffer[2048];
        memset(buffer, 0, sizeof(buffer));
        ssize_t length = getxattr(path.fileSystemRepresentation, attributes[index], buffer, sizeof(buffer) - 1, 0, 0);
        if (length <= 0) continue;
        NSString *value = [[NSString alloc] initWithBytes:buffer length:(NSUInteger)length encoding:NSUTF8StringEncoding];
        if (value.length == 0) value = [NSString stringWithUTF8String:buffer];
        if (value.length == 0) continue;
        if (newFormat) {
            NSArray<NSString *> *lines = [value componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
            for (NSString *line in [lines reverseObjectEnumerator]) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if ([trimmed hasPrefix:@"identifier: "]) {
                    NSString *identifier = [trimmed substringFromIndex:[@"identifier: " length]];
                    if (identifier.length > 0) return identifier;
                }
            }
            if (![value containsString:@"\n"]) {
                NSString *plain = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (plain.length > 0) return plain;
            }
        } else {
            return value;
        }
    }
    // Fallback: the metadata plist stored at the root of every data container.
    NSString *metadata = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:metadata];
    id identifier = plist[@"MCMMetadataIdentifier"];
    if ([identifier isKindOfClass:NSString.class] && ((NSString *)identifier).length > 0) {
        return identifier;
    }
    return nil;
}

NSString *KITProbeBundleID(NSString *path) {
    if (path.length == 0) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *posterPaths = @[
        @"Library/Preferences/com.apple.PosterBoard.plist",
        @"Library/Application Support/PRBPosterExtensionDataStore",
        @"Library/PosterBoard"
    ];
    for (NSString *relative in posterPaths) {
        if ([fm fileExistsAtPath:[path stringByAppendingPathComponent:relative]]) return @"com.apple.PosterBoard";
    }
    NSArray<NSString *> *phonePaths = @[
        @"Library/Preferences/com.apple.mobilephone.plist",
        @"Library/AddressBook",
        @"Library/CallHistoryDB"
    ];
    for (NSString *relative in phonePaths) {
        if ([fm fileExistsAtPath:[path stringByAppendingPathComponent:relative]]) return @"com.apple.mobilephone";
    }
    return nil;
}

NSString *KITIdentityDiagnostics(NSString *path) {
    if (path.length == 0) return nil;
    const char *cpath = path.fileSystemRepresentation;
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    NSMutableString *out = [NSMutableString stringWithFormat:@"iOS %ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion];
    struct stat st;
    [out appendFormat:@" lstat=%d", lstat(cpath, &st) == 0 ? 1 : 0];
    [out appendFormat:@" r=%d w=%d", access(cpath, R_OK) == 0 ? 1 : 0, access(cpath, W_OK) == 0 ? 1 : 0];
    const char *attributes[2] = {"com.apple.containermanager.identity", "com.apple.containermanager.identifier"};
    const char *labels[2] = {"identity", "identifier"};
    for (int i = 0; i < 2; i++) {
        char buffer[2049];
        memset(buffer, 0, sizeof(buffer));
        errno = 0;
        ssize_t len = getxattr(cpath, attributes[i], buffer, sizeof(buffer) - 1, 0, 0);
        int err = errno;
        if (len > 0) {
            buffer[len] = 0;
            NSString *value = [[NSString alloc] initWithBytes:buffer length:(NSUInteger)len encoding:NSUTF8StringEncoding];
            if (value.length == 0) value = [NSString stringWithUTF8String:buffer];
            if (value == nil) value = [NSString stringWithFormat:@"<non-UTF8 %zd octets>", len];
            value = [value stringByReplacingOccurrencesOfString:@"\n" withString:@" | "];
            if (value.length > 240) value = [[value substringToIndex:240] stringByAppendingString:@"…"];
            [out appendFormat:@" %s[%zd]=\"%@\"", labels[i], len, value];
        } else {
            [out appendFormat:@" %s[err %zd/%d %s]", labels[i], len, err, strerror(err)];
        }
    }
    NSString *plistPath = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    id identifier = plist[@"MCMMetadataIdentifier"];
    if ([identifier isKindOfClass:NSString.class] && ((NSString *)identifier).length > 0) {
        [out appendFormat:@" plist=%@", identifier];
    } else {
        [out appendFormat:@" plist=%@", plist ? @"sans-identifiant" : @"illisible"];
    }
    NSString *probe = KITProbeBundleID(path);
    [out appendFormat:@" probe=%@", probe ?: @"aucun"];
    return out;
}

BOOL KITOpenApplication(NSString *bundleID) {
    if (bundleID.length == 0) return NO;
    Class workspaceClass = objc_getClass("LSApplicationWorkspace");
    if (!workspaceClass) return NO;
    SEL defaultSelector = sel_registerName("defaultWorkspace");
    Method defaultMethod = class_getClassMethod(workspaceClass, defaultSelector);
    if (!defaultMethod) return NO;
    id (*getDefault)(id, SEL) = (id (*)(id, SEL))method_getImplementation(defaultMethod);
    id workspace = getDefault((id)workspaceClass, defaultSelector);
    if (!workspace) return NO;
    SEL openSelector = sel_registerName("openApplicationWithBundleID:");
    Method openMethod = class_getInstanceMethod(object_getClass(workspace), openSelector);
    if (!openMethod) return NO;
    BOOL (*openApp)(id, SEL, id) = (BOOL (*)(id, SEL, id))method_getImplementation(openMethod);
    return openApp(workspace, openSelector, bundleID);
}
