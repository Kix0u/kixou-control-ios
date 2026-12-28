//
//  KixouTweaks-Bridging-Header.h
//  KixouControl · Tweaks iOS
//
//  Exposes the worse_query sandbox escape, pathleak container enumeration and
//  the GestaltX GPL-3.0 helpers (App Groups, MobileGestalt cache layout,
//  device identity) to the Swift iOS tweaks module.
//

#ifndef KixouTweaks_Bridging_Header_h
#define KixouTweaks_Bridging_Header_h

#import <Foundation/Foundation.h>

#include "worse_query.h"
#include "pathleak.h"

#import "GXEntitlementsReader.h"
#import "GXMobileGestaltImage.h"
#import "GXDeviceIdentity.h"
#import "GXCustomizationAccess.h"
#import "KITHelpers.h"
#import "KITMobileAsset.h"

// GestaltMoon : barre d'état (struct SpringBoard) et écrivain CPBitmap (CarPlay).
#import "../GestaltMoon/StatusBar.h"
#import "../GestaltMoon/CCBitmapWriter.h"

// LiveContainer (fusion) : hôte d'apps invitées. Chemins relatifs à ce dossier.
#import "../../LiveContainer/LCBootstrap.h"
#import "../../LiveContainer/KixouLiveContainerGlue.h"
#import "../../LiveContainer/LiveContainer/LCSharedUtils.h"
#import "../../LiveContainer/LiveContainerSwiftUI/Models/LCAppInfo.h"
#import "../../LiveContainer/LiveContainerSwiftUI/Utilities/LCUtils.h"

#endif /* KixouTweaks_Bridging_Header_h */
