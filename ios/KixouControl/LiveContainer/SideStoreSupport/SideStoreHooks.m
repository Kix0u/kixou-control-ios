//
//  SideStoreHooks.m
//  LiveContainer
//
//  Created by s s on 2026/8/6.
//
#include "../LiveContainer/utils.h"
#include "../LiveContainer/LCSharedUtils.h"
#include "XPCServer.h"
#import <sys/sysctl.h>
#import <sys/utsname.h>
@import UserNotifications;
@import UIKit;

@interface LCAuthorizedNotificationSettings : UNNotificationSettings
@end

@implementation LCAuthorizedNotificationSettings

- (UNAuthorizationStatus)authorizationStatus {
    return UNAuthorizationStatusAuthorized;
}

@end

static NSMutableDictionary<NSString *, UIWindow *> *SSVersionWindows;
static id SSSceneObserver;

@interface PassthroughWindow : UIWindow
@end

@implementation PassthroughWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    return nil;
}

@end

@implementation UNUserNotificationCenter(SideStoreHooks)

- (void)lc_addNotificationRequest:(UNNotificationRequest*)request
            withCompletionHandler:(void (^)(NSError* error))completionHandler {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server addNotificationRequest:request];
    if (completionHandler) {
        completionHandler(nil);
    }
}

- (void)lc_removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString*>*)identifiers {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server removePendingNotificationRequestsWithIdentifiers:identifiers];
}

- (void)lc_getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings* settings))completionHandler {
    if (!completionHandler) {
        return;
    }

    UNNotificationSettings* settings = class_createInstance(LCAuthorizedNotificationSettings.class, 0);
    completionHandler(settings);
}

@end

//
// Kixou Control: built-in SideStore App Group redirection.
//
// SideStore expects its database and defaults in an App Group container
// (`Bundle.main.altstoreAppGroup`). The sideloaded Control Center app may not
// carry a signed App Group entitlement (the CI IPA is unsigned), so
// `containerURLForSecurityApplicationGroupIdentifier:` would return nil and
// SideStore would stop on "App Group Container Inaccessible". Instead, the
// built-in SideStore's group resolves to a folder inside SideStore's own home
// (Documents/SideStore) and its suite defaults to a local suite name. Both
// persist across launches and need no entitlement; LiveContainer's own group
// lookups are left untouched.
//
static NSString *const kKixouSideStoreAppGroup = @"group.com.kixou.control";
static NSString *const kKixouSideStoreLocalDefaultsSuite = @"com.kdt.livecontainer.shared";

static BOOL KixouIsSideStoreAppGroupIdentifier(NSString *identifier) {
    if (identifier.length == 0) {
        return NO;
    }
    if ([identifier isEqualToString:kKixouSideStoreAppGroup]) {
        return YES;
    }
    return [identifier rangeOfString:@"SideStore.SideStore"].location != NSNotFound;
}

static NSURL *KixouSideStoreSharedDirectory(void) {
    static NSURL *sharedDirectory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        if (!support) {
            support = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        }
        NSURL *directory = [support URLByAppendingPathComponent:@"SideStoreShared" isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
        sharedDirectory = directory;
    });
    return sharedDirectory;
}

@interface NSFileManager (SideStoreAppGroupRedirect)
- (NSURL *)kixou_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@end

@implementation NSFileManager (SideStoreAppGroupRedirect)

- (NSURL *)kixou_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    if (KixouIsSideStoreAppGroupIdentifier(groupIdentifier)) {
        return KixouSideStoreSharedDirectory();
    }
    // IMPs are exchanged: this calls the original implementation.
    return [self kixou_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
}

@end

@interface NSUserDefaults (SideStoreAppGroupRedirect)
- (instancetype)kixou_initWithSuiteName:(NSString *)suiteName;
@end

@implementation NSUserDefaults (SideStoreAppGroupRedirect)

- (instancetype)kixou_initWithSuiteName:(NSString *)suiteName {
    if (KixouIsSideStoreAppGroupIdentifier(suiteName)) {
        // A plain suite name is stored in SideStore's own Preferences folder.
        return [self kixou_initWithSuiteName:kKixouSideStoreLocalDefaultsSuite];
    }
    return [self kixou_initWithSuiteName:suiteName];
}

@end

static void KixouSwizzleInstanceMethod(Class cls, SEL originalSelector, SEL replacementSelector) {
    if (!cls) {
        return;
    }
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    Method replacementMethod = class_getInstanceMethod(cls, replacementSelector);
    if (originalMethod && replacementMethod) {
        method_exchangeImplementations(originalMethod, replacementMethod);
    }
}

static void KixouSwizzleClassMethod(Class cls, SEL originalSelector, SEL replacementSelector) {
    if (!cls) {
        return;
    }
    Method originalMethod = class_getClassMethod(cls, originalSelector);
    Method replacementMethod = class_getClassMethod(cls, replacementSelector);
    if (originalMethod && replacementMethod) {
        method_exchangeImplementations(originalMethod, replacementMethod);
    }
}

@implementation NSBundle(SideStoreHooks)

+ (NSString*)hook_appbundleIdentifier {
    return @"com.kdt.livecontainer";
}

+ (NSString*)hook_storeAppBundleIdentifier {
    return @"com.kdt.livecontainer";
}

- (NSString*)hook_altstoreAppGroup {
    return kKixouSideStoreAppGroup;
}

+ (NSString*)hook_baseAltStoreAppGroupID {
    return @"group.com.SideStore.SideStore";
}

+ (NSBundle*)hook_activeBundle {
    if (!NSUserDefaults.isLiveProcess) return NSUserDefaults.lcMainBundle;
    
    static NSBundle* lcAppBundle = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lcAppBundle = [NSBundle bundleWithURL: NSUserDefaults.lcMainBundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent];
    });
    return lcAppBundle;
}

@end

NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
    static NSURL* sourceURL = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sourceURL = [NSURL URLWithString:@"https://github.com/LiveContainer/LiveContainer/releases/download/1.0/apps_ss_lc.json"];
    });
    return sourceURL;
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
void (*SideStoreMyAppsViewController_orig_viewDidload)(UICollectionViewController* self, SEL cmd) = nil;
void SideStoreMyAppsViewController_hook_viewDidload(UICollectionViewController* self, SEL cmd) {
    if(!SideStoreMyAppsViewController_orig_viewDidload) return;
    SideStoreMyAppsViewController_orig_viewDidload(self, cmd);
    
    UIImage *escapeImage = [UIImage systemImageNamed:@"escape"];
    UIBarButtonItem *escapeItem = [[UIBarButtonItem alloc] initWithImage:escapeImage
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(escapeButtonTapped:)];
        
    NSMutableArray* oldToolBarItems = [self.navigationItem.leftBarButtonItems mutableCopy];
    [oldToolBarItems addObject:escapeItem];
    self.navigationItem.leftBarButtonItems = oldToolBarItems;
}

void SideStoreMyAppsViewController_hook_escapeButtonTapped(UICollectionViewController* self, SEL cmd, id target) {
    // Kixou Control: runtime lookup (LCSharedUtils lives in the host binary).
    [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithClassicMode:0];
}





static void SSInstallVersionWindow(UIWindowScene *windowScene)
{
    NSString *identifier = windowScene.session.persistentIdentifier;
    if (identifier.length == 0 || SSVersionWindows[identifier] != nil) {
        return;
    }
    
    
    // Kixou Control: LCVersionInfo isn't set in Control Center's Info.plist
    // (it showed "LC 4.4-(null)"); fall back to the build number.
    NSString *lcShortVersion = NSUserDefaults.lcMainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
    NSString *lcBuild = NSUserDefaults.lcMainBundle.infoDictionary[@"LCVersionInfo"]
        ?: NSUserDefaults.lcMainBundle.infoDictionary[@"CFBundleVersion"]
        ?: @"?";
    NSString* LCVersion = [NSString stringWithFormat:@"%@-%@", lcShortVersion, lcBuild];
    
    NSString* SSVersion = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    
    NSString *osVersion = [[UIDevice currentDevice] systemVersion];
    size_t size = 32;
    char iosBuild[32];
    sysctlbyname("kern.osversion", iosBuild, &size, NULL, 0);
    
    struct utsname systemInfo;
    uname(&systemInfo);
    
    bool isPhone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    NSString* allVersionString = [NSString stringWithFormat:isPhone ? @"LC %@, SS %@\niOS %@ (%s), %s" : @"LC %@, SS %@, iOS %@ (%s), %s", LCVersion, SSVersion, osVersion, iosBuild, systemInfo.machine];

    UILabel* versionLabel = [UILabel new];
    versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    versionLabel.font = [UIFont systemFontOfSize:9 weight:UIFontWeightRegular];
    versionLabel.textColor = UIColor.labelColor;
    versionLabel.textAlignment = NSTextAlignmentCenter;
    versionLabel.userInteractionEnabled = NO;
    versionLabel.text = allVersionString;
    versionLabel.numberOfLines = 0;
    versionLabel.lineBreakMode = NSLineBreakByWordWrapping;
    
    UIViewController *rootController = [[UIViewController alloc] init];
    rootController.view.backgroundColor = UIColor.clearColor;
    [rootController.view addSubview:versionLabel];
    
    if(windowScene.keyWindow.safeAreaInsets.bottom == 0) {
        // old devices with no bottom safe area
        [NSLayoutConstraint activateConstraints:@[
            [versionLabel.centerXAnchor constraintEqualToAnchor:rootController.view.centerXAnchor],
            [versionLabel.topAnchor constraintEqualToAnchor: rootController.view.safeAreaLayoutGuide.topAnchor]
        ]];
    } else {
        // new devices
        [NSLayoutConstraint activateConstraints:@[
            [versionLabel.centerXAnchor constraintEqualToAnchor:rootController.view.centerXAnchor],
            [versionLabel.bottomAnchor constraintEqualToAnchor: rootController.view.safeAreaLayoutGuide.bottomAnchor
                                                      constant: isPhone ? 22 : 0]
        ]];
    }
    PassthroughWindow *window = [[PassthroughWindow alloc] initWithWindowScene:windowScene];

    window.rootViewController = rootController;
    window.backgroundColor = UIColor.clearColor;

    window.windowLevel = UIWindowLevelAlert;

    window.hidden = NO;

    SSVersionWindows[identifier] = window;
}


void installSideStoreHooks(void) {

    // All swizzles are guarded: a missing method must never crash SideStore.
    KixouSwizzleClassMethod(NSBundle.class, @selector(appbundleIdentifier), @selector(hook_appbundleIdentifier));
    KixouSwizzleClassMethod(NSBundle.class, @selector(storeAppBundleIdentifier), @selector(hook_storeAppBundleIdentifier));
    KixouSwizzleInstanceMethod(NSBundle.class, @selector(altstoreAppGroup), @selector(hook_altstoreAppGroup));
    KixouSwizzleClassMethod(NSBundle.class, @selector(activeBundle), @selector(hook_activeBundle));
    KixouSwizzleClassMethod(NSBundle.class, @selector(baseAltStoreAppGroupID), @selector(hook_baseAltStoreAppGroupID));

    // Keep SideStore's shared container and shared defaults inside its own sandbox.
    // NSFileManager.defaultManager may be a private subclass that overrides
    // containerURLForSecurityApplicationGroupIdentifier:; swizzle the class that
    // actually implements it (the fork also has a direct sandbox fallback).
    SEL containerSelector = @selector(containerURLForSecurityApplicationGroupIdentifier:);
    SEL kixouContainerSelector = @selector(kixou_containerURLForSecurityApplicationGroupIdentifier:);
    Class containerClass = NSFileManager.class;
    Class concreteFileManagerClass = object_getClass(NSFileManager.defaultManager);
    if (concreteFileManagerClass && concreteFileManagerClass != containerClass &&
        class_getInstanceMethod(concreteFileManagerClass, containerSelector) != class_getInstanceMethod(containerClass, containerSelector)) {
        containerClass = concreteFileManagerClass;
    }
    KixouSwizzleInstanceMethod(containerClass, containerSelector, kixouContainerSelector);
    KixouSwizzleInstanceMethod(NSUserDefaults.class,
                               @selector(initWithSuiteName:),
                               @selector(kixou_initWithSuiteName:));
    
    // replace altStoreSourceURL
    Method altStoreSourceURLMethod = class_getClassMethod(PrivClass(Source), @selector(altStoreSourceURL));
    if (altStoreSourceURLMethod) {
        method_setImplementation(altStoreSourceURLMethod, (IMP)SideStoreSource_hook_altStoreSourceURL);
    }
    
    if (!NSUserDefaults.isLiveProcess) {
        // add escape button
        Class myAppsClass = PrivClass(MyAppsViewController);
        Method viewDidLoadMethod = class_getInstanceMethod(myAppsClass, @selector(viewDidLoad));
        if (viewDidLoadMethod) {
            SideStoreMyAppsViewController_orig_viewDidload = (void (*)(UICollectionViewController *, SEL))method_getImplementation(viewDidLoadMethod);
            method_setImplementation(viewDidLoadMethod, (IMP)SideStoreMyAppsViewController_hook_viewDidload);
        }
        if (myAppsClass) {
            class_addMethod(myAppsClass, @selector(escapeButtonTapped:), (IMP)SideStoreMyAppsViewController_hook_escapeButtonTapped, "v@:@");
        }
        
        // add version number
        SSVersionWindows = [NSMutableDictionary dictionary];

        SSSceneObserver =
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *notification) {
            UIScene *scene = notification.object;
            
            if ([scene isKindOfClass:UIWindowScene.class]) {
                SSInstallVersionWindow((UIWindowScene *)scene);
            }
        }];
        
        
        
    }
    

}
#pragma clang diagnostic pop

void installSideStoreNotificationHooks(void) {
    KixouSwizzleInstanceMethod(UNUserNotificationCenter.class,
                               @selector(addNotificationRequest:withCompletionHandler:),
                               @selector(lc_addNotificationRequest:withCompletionHandler:));
    KixouSwizzleInstanceMethod(UNUserNotificationCenter.class,
                               @selector(removePendingNotificationRequestsWithIdentifiers:),
                               @selector(lc_removePendingNotificationRequestsWithIdentifiers:));
    KixouSwizzleInstanceMethod(UNUserNotificationCenter.class,
                               @selector(getNotificationSettingsWithCompletionHandler:),
                               @selector(lc_getNotificationSettingsWithCompletionHandler:));
}
