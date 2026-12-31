import SwiftUI
import AppKit

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (59, 130, 246)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: 1
        )
    }
}

/// Shared Apple-native visual styling for Strata.
enum StrataTheme {
    static let primaryGradient = LinearGradient(
        colors: [Color(hex: "#3B82F6"), Color(hex: "#6366F1")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let subtleBorder = Color.primary.opacity(0.09)
    static let cardCornerRadius: CGFloat = 14
}

struct StrataCardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: StrataTheme.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: StrataTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(StrataTheme.subtleBorder, lineWidth: 1)
            )
    }
}

extension View {
    func strataCard(padding: CGFloat = 16) -> some View {
        modifier(StrataCardModifier(padding: padding))
    }
}

struct StrataLogoMark: View {
    var size: CGFloat = 24

    var body: some View {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let nsImage = NSImage(contentsOf: iconURL) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(StrataTheme.primaryGradient)
                    .frame(width: size, height: size)
                Image(systemName: "square.3.layers.3d.down.right")
                    .font(.system(size: size * 0.54, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }
}
