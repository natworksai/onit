import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// The NatWorks colours. The bar is always dark; the windows follow the Mac.
struct Palette {
    let surface, raised, sunken, ink, muted, border, strong, brand, brandSubtle, onBrand: Color
    let success, successSubtle, warning, warningSubtle, danger, dangerSubtle, info, infoSubtle: Color

    static let dark = Palette(
        surface: .init(hex: 0x0c1512), raised: .init(hex: 0x14201c), sunken: .init(hex: 0x08100d),
        ink: .init(hex: 0xeef2ee), muted: .init(hex: 0xa3b3ab), border: .init(hex: 0x243630), strong: .init(hex: 0x5c7269),
        brand: .init(hex: 0x4fd1a1), brandSubtle: .init(hex: 0x12362b), onBrand: .init(hex: 0x08100d),
        success: .init(hex: 0x6fdc9b), successSubtle: .init(hex: 0x0f3320), warning: .init(hex: 0xffc861),
        warningSubtle: .init(hex: 0x3a2a08), danger: .init(hex: 0xff8a80), dangerSubtle: .init(hex: 0x3a1714),
        info: .init(hex: 0x8ab4ff), infoSubtle: .init(hex: 0x10264a))

    static let light = Palette(
        surface: .init(hex: 0xf6f5f0), raised: .init(hex: 0xffffff), sunken: .init(hex: 0xecebe3),
        ink: .init(hex: 0x10201c), muted: .init(hex: 0x475852), border: .init(hex: 0xd9d7cb), strong: .init(hex: 0x7f857c),
        brand: .init(hex: 0x0b6e4f), brandSubtle: .init(hex: 0xdcefe6), onBrand: .init(hex: 0xffffff),
        success: .init(hex: 0x0f6a3a), successSubtle: .init(hex: 0xdff3e6), warning: .init(hex: 0x7a4a00),
        warningSubtle: .init(hex: 0xfff0d1), danger: .init(hex: 0xb42318), dangerSubtle: .init(hex: 0xfde8e6),
        info: .init(hex: 0x1d4f9e), infoSubtle: .init(hex: 0xe1ecfb))
}

/// All text has the normal weight, headings too.
extension Font {
    static let heading2 = Font.custom("Bricolage Grotesque", size: 24)
    static let heading3 = Font.custom("Bricolage Grotesque", size: 20)
    static let body16 = Font.custom("Instrument Sans", size: 16)
    static let body14 = Font.custom("Instrument Sans", size: 14)
    static let label = Font.custom("Instrument Sans", size: 14)
    static let small = Font.custom("Instrument Sans", size: 12)
}

struct PillButton: ButtonStyle {
    enum Kind { case primary, secondary, ghost }
    let kind: Kind
    let palette: Palette
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.label)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(minHeight: small ? 32 : 40)
            .foregroundStyle(kind == .primary ? palette.onBrand : kind == .ghost ? palette.brand : palette.ink)
            .background(kind == .primary ? palette.brand : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(kind == .secondary ? palette.strong : .clear))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
