import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    private static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            Self.rgb(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

enum Palette {
    static let cream = Color(light: 0xF8F6EF, dark: 0x121517)
    static let card = Color(light: 0xFFFEFA, dark: 0x1D2124)
    static let surface = Color(light: 0xFFFFFF, dark: 0x282D31)
    static let well = Color(light: 0xF1F1EB, dark: 0x30363A)
    static let receive = Color(light: 0xE8F6EF, dark: 0x1E3532)
    static let ink = Color(light: 0x191C1D, dark: 0xF6F5EE)
    static let muted = Color(light: 0x555D60, dark: 0xBBC5C9)
    static let edge = Color(light: 0x292D2E, dark: 0x526066)
    static let line = Color(light: 0xD7DAD4, dark: 0x444F54)
    static let shadow = Color(light: 0x191C1D, dark: 0x090B0D)
    static let yellow = Color(light: 0xFFE584, dark: 0x5A4515)
    static let favorite = Color(light: 0x996600, dark: 0xFFD22F)
    static let pink = Color(light: 0xFF8CBB, dark: 0x643047)
    static let cyan = Color(light: 0x78E3F4, dark: 0x174E5C)
    static let mint = Color(light: 0xCCF8EB, dark: 0x1E403A)
    static let lime = Color(light: 0xBAF25A, dark: 0x34532C)
    static let orange = Color(light: 0xFFAC69, dark: 0x603811)
    static let red = Color(light: 0xFFB2B6, dark: 0x682837)
    static let danger = Color(light: 0xA32432, dark: 0xFF99A5)
    static let warning = Color(light: 0x8F4700, dark: 0xFFCB82)
    static let positive = Color(light: 0x006143, dark: 0x79EDBE)

    // Fixed paints for brand artwork and high-contrast primary actions.
    static let black = Color(hex: 0x191C1D)
    static let gold = Color(hex: 0xFFD22F)
    static let bubblegum = Color(hex: 0xFF69AA)
    static let purple = Color(hex: 0x6332B8)
}

extension Font {
    static func display(_ size: CGFloat) -> Font {
        .custom("Manrope-ExtraBold", size: size, relativeTo: size >= 22 ? .title2 : .body)
    }

    static func manrope(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Manrope-Bold" : "Manrope-Medium", size: size, relativeTo: .body)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
