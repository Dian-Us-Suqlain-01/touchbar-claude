import Cocoa

/// "Brighter display" (menu bar): the Touch Bar's own backlight can't be changed by apps, so this
/// lifts the deliberately faint parts instead: grey labels and hints, button backgrounds, and the
/// dimmed mascot waiting for a prompt. Off, everything draws exactly as designed.
enum Brightness {
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "brighterDisplay") }
        set { UserDefaults.standard.set(newValue, forKey: "brighterDisplay") }
    }

    /// Text and the dimmed mascot (alpha 0.3 and up) go most of the way to opaque;
    /// faint fills (button and chip backgrounds) get about 1.7x stronger.
    static func lift(_ alpha: CGFloat) -> CGFloat {
        guard on else { return alpha }
        return alpha < 0.3 ? min(alpha * 1.7, 0.32) : min(1, alpha + 0.35)
    }

    static func white(_ alpha: CGFloat) -> NSColor { NSColor(white: 1, alpha: lift(alpha)) }
    static func gray(_ alpha: CGFloat) -> CGColor { CGColor(gray: 1, alpha: lift(alpha)) }
}
