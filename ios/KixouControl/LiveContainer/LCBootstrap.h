//
//  LCBootstrap.h
//  Kixou Control · LiveContainer
//
//  Entry point of the LiveContainer host merged into Control Center.
//  Called from main.swift before the SwiftUI app starts.
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Returns 0 when Kixou's UI must start: no guest app was requested, or the
/// guest launch failed (the reason is then stored under "error" in the
/// standard defaults and the UI shows it). When a guest app starts, this
/// function does not return: the guest takes over the process.
int KixouLiveContainerBoot(int argc, char *argv[]);

#ifdef __cplusplus
}
#endif
