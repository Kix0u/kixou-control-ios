//
//  KITMobileAsset.m
//  KixouControl · Tweaks iOS
//
//  MobileAsset and UnifiedAssetFramework are private frameworks: they are
//  loaded with dlopen and every selector is checked before use, so a missing
//  class or method becomes an error message instead of a crash.
//

#import "KITMobileAsset.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// Private MobileAsset classes (load through dlopen, never linked).
@interface MAAssetQuery : NSObject
- (instancetype)initWithType:(NSString *)type;
- (long long)queryMetaDataSync;
- (NSArray *)results;
- (void)augmentResultsWithState:(BOOL)augment;
@end

@interface MAAsset : NSObject
- (NSString *)assetId;
- (long long)state;
- (id)assetProperty:(NSString *)key;
- (NSDictionary *)attributes;
- (long long)purgeSync;
@end

// UnifiedAssetFramework service interface holder.
@interface UAFXPCProxyServiceInterface : NSObject
+ (NSXPCInterface *)defaultInterface;
@end

@protocol KITUAFOperationProxy <NSObject>
- (void)operationWithConfig:(NSDictionary *)configuration completion:(void (^)(NSError * _Nullable error))completion;
@end

#pragma mark - MobileAsset

static BOOL KITLoadMobileAsset(void) {
    static BOOL loaded = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        loaded = dlopen("/System/Library/PrivateFrameworks/MobileAsset.framework/MobileAsset", RTLD_NOW | RTLD_LOCAL) != NULL;
    });
    return loaded;
}

static NSNumber * _Nullable KITNumberValue(id _Nullable value) {
    if ([value isKindOfClass:NSNumber.class]) return (NSNumber *)value;
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = (NSString *)value;
        if (text.length == 0) return nil;
        long long number = text.longLongValue;
        if (number > 0) return @(number);
    }
    return nil;
}

static NSNumber * _Nullable KITAssetNumber(MAAsset *asset, NSDictionary * _Nullable attributes, NSString *key) {
    NSNumber *number = KITNumberValue(attributes[key]);
    if (number) return number;
    if ([asset respondsToSelector:@selector(assetProperty:)]) {
        @try {
            number = KITNumberValue([asset assetProperty:key]);
        } @catch (NSException *exception) {
            (void)exception;
            number = nil;
        }
    }
    return number;
}

// Runs queryMetaDataSync for one asset type. Internal dictionary: ok, code,
// error, objects (raw MAAsset instances).
static NSDictionary<NSString *, id> *KITRunQuery(NSString *assetType) {
    if (assetType.length == 0) {
        return @{@"ok": @NO, @"error": @"type d'asset vide", @"objects": @[]};
    }
    if (!KITLoadMobileAsset()) {
        return @{@"ok": @NO, @"error": @"MobileAsset.framework indisponible", @"objects": @[]};
    }
    Class queryClass = NSClassFromString(@"MAAssetQuery");
    if (!queryClass) {
        return @{@"ok": @NO, @"error": @"MAAssetQuery introuvable", @"objects": @[]};
    }
    MAAssetQuery *query = [[(id)queryClass alloc] initWithType:assetType];
    if (!query || ![query respondsToSelector:@selector(queryMetaDataSync)] || ![query respondsToSelector:@selector(results)]) {
        return @{@"ok": @NO, @"error": @"API MAAssetQuery incompatible", @"objects": @[]};
    }
    long long code = [query queryMetaDataSync];
    if (code != 0) {
        return @{@"ok": @NO,
                 @"code": @(code),
                 @"error": [NSString stringWithFormat:@"requête refusée (code %lld)", code],
                 @"objects": @[]};
    }
    if ([query respondsToSelector:@selector(augmentResultsWithState:)]) {
        [query augmentResultsWithState:YES];
    }
    id raw = [query results];
    NSArray *objects = [raw isKindOfClass:NSArray.class] ? (NSArray *)raw : @[];
    return @{@"ok": @YES, @"code": @(code), @"objects": objects};
}

NSDictionary<NSString *, id> *KITMobileAssetQuery(NSString *assetType) {
    NSDictionary<NSString *, id> *result = KITRunQuery(assetType);
    if (![result[@"ok"] boolValue]) {
        NSMutableDictionary<NSString *, id> *failure = [result mutableCopy];
        [failure removeObjectForKey:@"objects"];
        failure[@"assets"] = @[];
        return failure;
    }
    NSArray *objects = result[@"objects"];
    NSMutableArray<NSDictionary<NSString *, id> *> *items = [NSMutableArray arrayWithCapacity:objects.count];
    for (id object in objects) {
        if (![object isKindOfClass:NSObject.class]) continue;
        MAAsset *asset = (MAAsset *)object;
        NSMutableDictionary<NSString *, id> *item = [NSMutableDictionary dictionary];
        if ([object respondsToSelector:@selector(assetId)]) {
            id value = [asset assetId];
            if ([value isKindOfClass:NSString.class] && ((NSString *)value).length > 0) {
                item[@"id"] = value;
            }
        }
        if ([object respondsToSelector:@selector(state)]) {
            item[@"state"] = @([asset state]);
        }
        NSDictionary *attributes = nil;
        if ([object respondsToSelector:@selector(attributes)]) {
            id value = [asset attributes];
            if ([value isKindOfClass:NSDictionary.class]) attributes = (NSDictionary *)value;
        }
        NSNumber *download = KITAssetNumber(asset, attributes, @"_DownloadSize");
        NSNumber *unarchived = KITAssetNumber(asset, attributes, @"_UnarchivedSize");
        if (!unarchived) {
            unarchived = KITAssetNumber(asset, attributes, @"com.apple.UnifiedAssetFramework.UnarchivedSize");
        }
        if (download) item[@"downloadSize"] = download;
        if (unarchived) {
            item[@"size"] = unarchived;
        } else if (download) {
            item[@"size"] = download;
        }
        if (item.count == 0) continue;
        [items addObject:item];
    }
    return @{@"ok": @YES, @"code": (result[@"code"] ?: @0), @"assets": items};
}

NSDictionary<NSString *, id> *KITMobileAssetPurge(NSString *assetType, NSArray<NSString *> *assetIDs) {
    if (assetType.length == 0 || assetIDs.count == 0) {
        return @{@"ok": @NO, @"purged": @[], @"failed": @[], @"error": @"aucun asset à supprimer"};
    }
    NSDictionary<NSString *, id> *result = KITRunQuery(assetType);
    if (![result[@"ok"] boolValue]) {
        NSMutableDictionary<NSString *, id> *failure = [result mutableCopy];
        [failure removeObjectForKey:@"objects"];
        failure[@"purged"] = @[];
        failure[@"failed"] = @[];
        return failure;
    }
    NSSet<NSString *> *wanted = [NSSet setWithArray:assetIDs];
    NSArray *objects = result[@"objects"];
    NSMutableArray<NSString *> *purged = [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *failed = [NSMutableArray array];
    for (id object in objects) {
        if (![object isKindOfClass:NSObject.class]) continue;
        if (![object respondsToSelector:@selector(assetId)]) continue;
        MAAsset *asset = (MAAsset *)object;
        id value = [asset assetId];
        if (![value isKindOfClass:NSString.class] || ![wanted containsObject:(NSString *)value]) continue;
        if (![object respondsToSelector:@selector(purgeSync)]) {
            [failed addObject:@{@"id": value, @"code": @(-1), @"error": @"purgeSync absent"}];
            continue;
        }
        long long purgeCode = 0;
        @try {
            purgeCode = [asset purgeSync];
        } @catch (NSException *exception) {
            (void)exception;
            purgeCode = -2;
        }
        if (purgeCode == 0) {
            [purged addObject:(NSString *)value];
        } else {
            [failed addObject:@{@"id": value, @"code": @(purgeCode)}];
        }
    }
    NSMutableDictionary<NSString *, id> *response = [@{@"ok": @(purged.count > 0),
                                                        @"purged": purged,
                                                        @"failed": failed} mutableCopy];
    if (purged.count == 0 && failed.count == 0) {
        response[@"error"] = @"asset introuvable dans la requête";
    }
    return response;
}

#pragma mark - UnifiedAssetFramework (ResetAssetSets)

static NSXPCInterface * _Nullable KITUAFInterface(void) {
    static NSXPCInterface *interface = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!dlopen("/System/Library/PrivateFrameworks/UnifiedAssetFramework.framework/UnifiedAssetFramework", RTLD_NOW | RTLD_LOCAL)) return;
        Class interfaceClass = NSClassFromString(@"UAFXPCProxyServiceInterface");
        if (!interfaceClass) return;
        SEL defaultSelector = @selector(defaultInterface);
        Method method = class_getClassMethod(interfaceClass, defaultSelector);
        if (!method) return;
        id (*getInterface)(id, SEL) = (id (*)(id, SEL))method_getImplementation(method);
        id value = getInterface((id)interfaceClass, defaultSelector);
        if ([value isKindOfClass:NSXPCInterface.class]) interface = (NSXPCInterface *)value;
    });
    return interface;
}

// NSXPCConnection's -initWithMachServiceName:options: is marked unavailable on
// iOS in the public SDK, but the runtime implements it. Build the connection
// through NSInvocation so the call does not depend on that availability.
static NSXPCConnection * _Nullable KITMakeMachConnection(NSString *service) {
    Class cls = NSClassFromString(@"NSXPCConnection");
    SEL selector = NSSelectorFromString(@"initWithMachServiceName:options:");
    if (!cls || !class_getInstanceMethod(cls, selector)) return nil;
    id allocated = [(id)cls alloc];
    NSMethodSignature *signature = [allocated methodSignatureForSelector:selector];
    if (!signature) return nil;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.selector = selector;
    void *rawAllocated = (__bridge_retained void *)allocated;
    invocation.target = (__bridge id)rawAllocated;
    NSString *name = service;
    NSUInteger options = 0;
    [invocation setArgument:&name atIndex:2];
    [invocation setArgument:&options atIndex:3];
    [invocation invoke];
    void *rawResult = NULL;
    [invocation getReturnValue:&rawResult];
    if (rawResult == NULL) {
        // -init… returned nil: release the +1 reference kept for the call, or
        // the allocated connection leaks on every failed attempt.
        CFRelease(rawAllocated);
        return nil;
    }
    // +initWithMachServiceName:options: returns the same +1 object as alloc.
    return (__bridge_transfer NSXPCConnection *)rawResult;
}

static NSError *KITUAFResetOnce(NSString *service, NSArray<NSString *> *assetSets, NSTimeInterval timeout) {
    NSXPCInterface *interface = KITUAFInterface();
    if (!interface) {
        return [NSError errorWithDomain:@"KITMobileAsset" code:1 userInfo:@{NSLocalizedDescriptionKey: @"UnifiedAssetFramework indisponible"}];
    }
    SEL operation = @selector(operationWithConfig:completion:);
    Protocol *protocol = interface.protocol;
    BOOL declared = NO;
    if (protocol) {
        struct objc_method_description instance = protocol_getMethodDescription(protocol, operation, NO, YES);
        struct objc_method_description classMethod = protocol_getMethodDescription(protocol, operation, YES, YES);
        declared = instance.name != NULL || classMethod.name != NULL;
    }
    if (!declared) {
        return [NSError errorWithDomain:@"KITMobileAsset" code:2 userInfo:@{NSLocalizedDescriptionKey: @"interface UAF sans opération"}];
    }
    NSXPCConnection *connection = KITMakeMachConnection(service);
    if (!connection) {
        return [NSError errorWithDomain:@"KITMobileAsset" code:3 userInfo:@{NSLocalizedDescriptionKey: @"connexion XPC UAF indisponible"}];
    }
    connection.remoteObjectInterface = interface;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block BOOL finished = NO;
    __block NSError *reply = nil;
    void (^finish)(NSError *) = ^(NSError *error) {
        @synchronized (connection) {
            if (finished) return;
            finished = YES;
            reply = error;
        }
        dispatch_semaphore_signal(semaphore);
    };
    connection.invalidationHandler = ^{
        finish([NSError errorWithDomain:NSCocoaErrorDomain
                                   code:4099
                               userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"connexion XPC « %@ » refusée", service]}]);
    };
    [connection resume];
    id<KITUAFOperationProxy> proxy = (id<KITUAFOperationProxy>)[connection remoteObjectProxyWithErrorHandler:^(NSError *error) {
        finish(error);
    }];
    if (!proxy) {
        [connection invalidate];
        return [NSError errorWithDomain:@"KITMobileAsset" code:4 userInfo:@{NSLocalizedDescriptionKey: @"proxy XPC UAF indisponible"}];
    }
    NSDictionary *configuration = @{@"Operation": @"ResetAssetSets", @"AssetSets": assetSets};
    [proxy operationWithConfig:configuration completion:^(NSError *error) {
        finish(error);
    }];
    NSError *outcome = nil;
    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC))) != 0) {
        outcome = [NSError errorWithDomain:@"KITMobileAsset"
                                      code:5
                                  userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"service « %@ » injoignable (délai dépassé)", service]}];
    } else {
        outcome = reply;
    }
    [connection invalidate];
    return outcome;
}

NSDictionary<NSString *, id> *KITMobileAssetResetAssetSets(NSArray<NSString *> *assetSets, NSTimeInterval timeout) {
    if (assetSets.count == 0) {
        return @{@"ok": @NO, @"error": @"aucun asset set"};
    }
    if (!KITUAFInterface()) {
        return @{@"ok": @NO, @"error": @"UnifiedAssetFramework indisponible"};
    }
    NSArray<NSString *> *services = @[@"com.apple.siri.uaf.subscription.service",
                                      @"com.apple.siri.uaf.service"];
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    for (NSString *service in services) {
        NSError *error = KITUAFResetOnce(service, assetSets, timeout);
        if (!error) {
            return @{@"ok": @YES, @"service": service};
        }
        NSString *reason = error.localizedDescription.length > 0
            ? error.localizedDescription
            : [NSString stringWithFormat:@"erreur %ld", (long)error.code];
        [errors addObject:[NSString stringWithFormat:@"%@ : %@", service, reason]];
    }
    return @{@"ok": @NO, @"error": [errors componentsJoinedByString:@" ; "]};
}
