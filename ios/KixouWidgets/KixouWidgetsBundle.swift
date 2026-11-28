import SwiftUI
import WidgetKit

@main
struct KixouWidgetsBundle: WidgetBundle {
    var body: some Widget {
        KixouStatusWidget()
        KixouShutdownActivity()
        KixouLockControl()
        KixouNightModeControl()
        KixouEcoControl()
    }
}
