import AppKit
import BorrachaCore
import SwiftUI

/// Cores e componentes visuais do Borracha (ver o mockup em docs/research/ui-referencias.md).
/// Cada cor tem variante clara e escura; as claras são mais escuras para manter contraste.
enum Theme {
    static let accent = dynamic(light: 0xC2306A, dark: 0xF7A1C4)
    /// Texto sobre o botão de acento.
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let safe = dynamic(light: 0x0E7C70, dark: 0x5FD7C9)
    static let review = dynamic(light: 0x9A6200, dark: 0xF2C14E)
    static let care = dynamic(light: 0xB8400F, dark: 0xFF8A6B)

    static let card = Color.primary.opacity(0.045)
    static let cardStroke = Color.primary.opacity(0.08)
    static let selectedRow = accent.opacity(0.14)

    static func color(for safety: DevSafety) -> Color {
        switch safety {
        case .safe: safe
        case .review: review
        case .care: care
        }
    }

    static func label(for safety: DevSafety) -> String {
        switch safety {
        case .safe: "Seguro"
        case .review: "Revisar"
        case .care: "Cuidado"
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

struct RiskBadge: View {
    let safety: DevSafety

    var body: some View {
        let color = Theme.color(for: safety)
        Text(Theme.label(for: safety))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
    }
}

/// Cartão com fundo e borda sutis, como no mockup.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardStroke))
    }
}

/// Tecla de atalho desenhada como no mockup (ex.: ⌘ K).
struct KeyCap: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5)))
    }
}

/// Botão principal, no rosa da borracha.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: .rect(cornerRadius: 9))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

extension ButtonStyle where Self == AccentButtonStyle {
    static var accent: AccentButtonStyle { AccentButtonStyle() }
}

/// Barra empilhada Seguro / Revisar / Cuidado.
struct RiskBar: View {
    let safe: Int64
    let review: Int64
    let care: Int64

    var body: some View {
        let total = max(Double(safe + review + care), 1)
        GeometryReader { geo in
            HStack(spacing: 2) {
                Rectangle().fill(Theme.safe).frame(width: geo.size.width * Double(safe) / total)
                Rectangle().fill(Theme.review).frame(width: geo.size.width * Double(review) / total)
                Rectangle().fill(Theme.care).frame(width: geo.size.width * Double(care) / total)
            }
        }
        .frame(height: 10)
        .clipShape(.capsule)
        .background(Theme.card, in: .capsule)
        .accessibilityHidden(true)
    }
}
