import SwiftUI
import UIKit

// The timeline carries the product: in and out points, a rail, and a V that marks a moment.
// Colour states provenance. Blue is what a person did or wrote, neutral monospaced type is what
// the device measured, amber with hatching is an unvalidated hypothesis. Red means recording and
// nothing else. Contrast: text at least 4.5:1, control outlines at least 3:1 on both surfaces.

// MARK: - Colour roles

/// Every colour follows the colour scheme of its surface. The capture screen forces the dark
/// scheme (`captureSurface()`), so components need no separate capture palette.
enum Ink {
    /// Page background.
    static let canvas = dynamic(light: 0xFFFFFF, dark: 0x0F1318)
    /// Raised areas: status panels, docks, selected rows.
    static let surface = dynamic(light: 0xF1F4F8, dark: 0x181D24)

    static let primary = dynamic(light: 0x10151C, dark: 0xEDF1F6)
    static let secondary = dynamic(light: 0x46505D, dark: 0xB3BCC8)
    static let tertiary = dynamic(light: 0x5B6675, dark: 0x939EAC)
    /// Decorative dividers. Not sufficient as the only boundary of a control.
    static let line = dynamic(light: 0xD5DBE3, dark: 0x2A313A)
    /// Outlines of fields and controls.
    static let outline = dynamic(light: 0x76818F, dark: 0x6F7A88)

    /// Actions, human notes and their marks on the timeline.
    static let human = dynamic(light: 0x0B4FCB, dark: 0x82B1FF)
    static let onHuman = dynamic(light: 0xFFFFFF, dark: 0x0F1318)
    static let humanWash = dynamic(light: 0xE3ECFB, dark: 0x1B2A44)
    /// Measured values. Always set in monospaced type.
    static let instrument = dynamic(light: 0x46505D, dark: 0xB3BCC8)
    /// Unvalidated hypotheses. Always paired with hatching and a label.
    static let hypothesis = dynamic(light: 0x775300, dark: 0xE3B143)

    static let secured = dynamic(light: 0x0F6B46, dark: 0x6CCB9B)
    static let attention = dynamic(light: 0x964800, dark: 0xFFB066)
    static let fault = dynamic(light: 0xB3221B, dark: 0xFF8C82)

    /// A running take: the dot, the elapsed part of the rail, the glyph of the record button.
    static let recording = Color(hex: 0xE5243B)
    /// Fill of the stop button; white text on it reaches 7:1.
    static let recordingFill = Color(hex: 0xA30F24)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

// MARK: - Type

/// The system typeface throughout. Monospaced type is reserved for times and measured values.
/// All styles follow Dynamic Type.
enum Typeface {
    static let title = Font.title.weight(.bold)
    static let titleCompact = Font.title2.weight(.bold)
    static let section = Font.title3.weight(.semibold)
    static let heading = Font.headline
    static let body = Font.body
    static let callout = Font.subheadline
    static let label = Font.subheadline.weight(.semibold)
    static let labelSmall = Font.footnote.weight(.semibold)
    static let caption = Font.footnote
    static let captionSmall = Font.caption

    static let value = Font.system(.body, design: .monospaced)
    static let valueSmall = Font.system(.footnote, design: .monospaced)
    static let timecode = Font.system(.largeTitle, design: .monospaced).weight(.medium)
    static let timecodeInline = Font.system(.title3, design: .monospaced).weight(.medium)
}

// MARK: - Space and shape

enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48

    static let gutterCompact: CGFloat = 20
    static let gutterRegular: CGFloat = 32
    /// Readable width for text and forms.
    static let measure: CGFloat = 680
    static let pageMaximum: CGFloat = 1_240
    /// Minimum interactive height.
    static let target: CGFloat = 44
}

enum Radius {
    static let control: CGFloat = 8
    static let panel: CGFloat = 12
}

// MARK: - Helpers

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
