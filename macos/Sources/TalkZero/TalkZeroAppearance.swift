import AppKit
import AppUpdates
import SwiftUI

enum TalkZeroAppearance {
    static let preferenceKey = "darkAppearance"

    @MainActor
    static func restore(on app: NSApplication) {
        if let saved = UserDefaults.standard.object(forKey: preferenceKey) as? Bool {
            apply(dark: saved, to: app)
        }
    }

    @MainActor
    static func apply(dark: Bool?, to app: NSApplication) {
        app.appearance = ProductAppearance(dark: dark).appKitAppearance
    }

    static func preview(dark: Bool) -> AppearancePreviewColors {
        AppearancePreviewColors(sidebar: Color(white: dark ? 0.17 : 0.90),
                                canvas: Color(white: dark ? 0.21 : 0.97),
                                ink: Color(white: dark ? 0.93 : 0.14),
                                rule: Color(white: dark ? 0.36 : 0.79),
                                accent: inkAccent)
    }
}
