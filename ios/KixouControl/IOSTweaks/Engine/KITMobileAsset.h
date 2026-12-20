//
//  KITMobileAsset.h
//  KixouControl · Tweaks iOS
//
//  Bridge to the private MobileAsset.framework (MAAssetQuery / MAAsset) and
//  UnifiedAssetFramework (UAF ResetAssetSets) to locate and purge the Apple
//  Intelligence model assets (com.apple.MobileAsset.UAF.FM.*).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Queries MobileAsset for one asset type. Returns a dictionary with:
///   ok (BOOL), code (NSNumber, queryMetaDataSync result), error (NSString, optional),
///   assets (NSArray of dictionaries: id, state, size, downloadSize).
FOUNDATION_EXPORT NSDictionary<NSString *, id> *KITMobileAssetQuery(NSString *assetType);

/// Purges the given asset ids of one asset type with -[MAAsset purgeSync].
/// Returns a dictionary with:
///   ok (BOOL), purged (NSArray<NSString *>),
///   failed (NSArray of dictionaries: id, code, optional error), error (NSString, optional).
FOUNDATION_EXPORT NSDictionary<NSString *, id> *KITMobileAssetPurge(NSString *assetType, NSArray<NSString *> *assetIDs);

/// Asks UnifiedAssetFramework to reset the given asset sets (ResetAssetSets).
/// Tries com.apple.siri.uaf.subscription.service then com.apple.siri.uaf.service.
/// Blocks until the reply or timeout. Returns:
///   ok (BOOL), service (NSString, on success), error (NSString, on failure).
FOUNDATION_EXPORT NSDictionary<NSString *, id> *KITMobileAssetResetAssetSets(NSArray<NSString *> *assetSets, NSTimeInterval timeout);

NS_ASSUME_NONNULL_END
