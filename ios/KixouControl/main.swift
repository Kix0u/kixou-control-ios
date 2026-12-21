import Foundation

// LiveContainer : une app invitée lancée depuis Control Center relance ce
// processus et prend sa place. Sans invité demandé, KixouLiveContainerBoot
// rend la main et l'interface SwiftUI de Control Center démarre normalement.
let bootStatus = KixouLiveContainerBoot(CommandLine.argc, CommandLine.unsafeArgv)
if bootStatus != 0 {
    exit(bootStatus)
}
KixouControlApp.main()
