import SwiftUI
import WidgetKit

@main
struct KixouWidgetsBundle: WidgetBundle {
    var body: some Widget {
        KixouStatusWidget()
        KixouScenesWidget()
        KixouShutdownActivity()
        KixouLockControl()
        KixouNightModeControl()
        KixouAudioControl()
        KixouRgbControl()
        KixouEcoControl()
        KixouSceneControl()
    }
}
