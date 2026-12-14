import SwiftUI

/// Guardian design tokens (spec: title/body/caption at 15/13/11 pt, 12 pt
/// mono, 12 pt card padding, 10 pt card radius, 6 pt button radius; accent
/// #0A84FF in both appearances). Kept as plain constants; this file is exempt
/// from lint rules so literals stay literal.
enum Guardian {
    enum Metrics {
        static let titleSize: CGFloat = 15
        static let bodySize: CGFloat = 13
        static let captionSize: CGFloat = 11
        static let monoSize: CGFloat = 12
        static let cardPadding: CGFloat = 12
        static let cardRadius: CGFloat = 10
        static let buttonRadius: CGFloat = 6
        /// Minimum hit area for every control, as the iPhone layout requires.
        static let minimumHitSize: CGFloat = 44
        /// Width of the import preview sheet.
        static let previewWidth: CGFloat = 320
        /// Mac windows narrower than this stack the cards like the iPhone.
        static let sideBySideWidth: CGFloat = 560
    }

    enum Palette {
        /// Bright blue accent, identical in light and dark appearance.
        static let accent = Color(red: 0x0A / 255.0, green: 0x84 / 255.0, blue: 0xFF / 255.0)
        /// Green ON badge.
        static let on = Color(red: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0)
        /// Neutral OFF badge.
        static let off = Color(red: 0x8E / 255.0, green: 0x8E / 255.0, blue: 0x93 / 255.0)
    }
}
