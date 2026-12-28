import SwiftUI

extension Color {
    /// Primary Wanaka Emerald (#059669 light / #10B981 dark)
    static let brand = Color(
        light: Color(red: 5 / 255, green: 150 / 255, blue: 105 / 255),
        dark: Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255)
    )

    /// Secondary Wanaka Sky (#0EA5E9)
    static let brandSky = Color(red: 14 / 255, green: 165 / 255, blue: 233 / 255)

    static let statusCritical = Color.red
    static let statusWarning = Color.orange
    static let statusGood = Color.brand
    static let statusInfo = Color.brandSky

    init(light: Color, dark: Color) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(dark)
                : NSColor(light)
        })
        #else
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #endif
    }
}

extension ShapeStyle where Self == Color {
    static var brand: Color { Color.brand }
    static var brandSky: Color { Color.brandSky }
}

extension ShapeStyle where Self == LinearGradient {
    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255),
                Color.brandSky,
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var criticalGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 225 / 255, green: 29 / 255, blue: 72 / 255),
                Color(red: 234 / 255, green: 88 / 255, blue: 12 / 255),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var armedGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 5 / 255, green: 150 / 255, blue: 105 / 255),
                Color(red: 2 / 255, green: 132 / 255, blue: 199 / 255),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct BrandButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 16)
            .background {
                if let tint {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tint)
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.brandGradient)
                }
            }
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.99 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondarySystemBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}
