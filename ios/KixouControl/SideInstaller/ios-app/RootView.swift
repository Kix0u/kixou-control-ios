import SwiftUI

// MARK: - Tools

/// A Tools page's popup, reporting how its last action went.
enum ToolPopup: Hashable {
    case error(String)
    case success(String)
}
