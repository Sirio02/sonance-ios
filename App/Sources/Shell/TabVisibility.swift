import SwiftUI

extension EnvironmentValues {
    /// The tab holding this view is the one on screen. The four tabs stay alive when hidden, and so do their tasks.
    @Entry var isTabVisible: Bool = true
}
