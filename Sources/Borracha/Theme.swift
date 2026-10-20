import AppKit
import BorderBeamKit
import BorrachaCore
import SwiftUI

/// Cores e componentes visuais do Borracha. Valores e regras em docs/brand/borracha-brand.md.
///
/// O app é escuro por padrão (grafite neutro). As regras do sistema Bicolor:
/// - azul é ação, vermelho é luz: o vermelho nunca vira botão, link ou alerta;
/// - um azul preenchido por tela, o CTA principal; o resto é pílula grafite;
/// - borda bicolor só nas superfícies de IA (command bar e Assistente);
/// - relevo por luz (1 px claro no topo), não por sombra.
enum Theme {
    // MARK: Marca
    /// Azul-borracha: preenchimento de CTA, check e seleção. Texto branco por cima (4,7:1).
    static let accent = hex(0x2C67FC)
    /// O mesmo azul vivo, um passo mais claro, para texto e ícone sobre o grafite (4,6:1).
    static let accentText = dynamic(light: 0x1F4FD6, dark: 0x4A7DFF)
    /// Texto sobre o botão de acento.
    static let onAccent = Color.white
    /// Vermelho-borracha: só luz ambiente e ícone.
    static let brandRed = hex(0xE8403F)

    // MARK: Riscos
    static let safe = dynamic(light: 0x0E7C70, dark: 0x5FD7C9)
    static let review = dynamic(light: 0x9A6200, dark: 0xF2C14E)
    static let care = dynamic(light: 0xB8400F, dark: 0xFF8A6B)

    // MARK: Superfícies
    static let canvas = dynamic(light: 0xF4F4F6, dark: 0x0E0E0F)
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x1C1C1D)
    static let card = Color.primary.opacity(0.04)
    static let cardStroke = Color.primary.opacity(0.08)
    /// Luz de 1 px no topo de cada peça.
    static let highlight = Color.white.opacity(0.10)
    static let selectedRow = accent.opacity(0.16)

    /// Gradiente da borda das superfícies de IA: vermelho → azul.
    static let bicolor = AngularGradient(
        colors: [brandRed, brandRed.opacity(0.55), accent.opacity(0.55), accent, brandRed],
        center: .center, angle: .degrees(210)
    )

    static func color(for safety: DevSafety) -> Color {
        switch safety {
        case .safe: safe
        case .review: review
        case .care: care
        }
    }

    static func label(for safety: DevSafety) -> String {
        switch safety {
        case .safe: String(localized: "Seguro")
        case .review: String(localized: "Revisar")
        case .care: String(localized: "Cuidado")
        }
    }

    /// Risco também por forma, não só por cor.
    static func icon(for safety: DevSafety) -> String {
        switch safety {
        case .safe: "checkmark.shield.fill"
        case .review: "eye.fill"
        case .care: "exclamationmark.triangle.fill"
        }
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(nsColor: nsColor(value))
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            nsColor(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }
}

// MARK: - Material

extension View {
    /// Peça de vidro grafite: preenchimento leve, borda fina e luz de 1 px no topo.
    func glass(cornerRadius: CGFloat = 18, fill: Color = Theme.card) -> some View {
        background(fill, in: .rect(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.cardStroke))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(LinearGradient(colors: [Theme.highlight, .clear], startPoint: .top, endPoint: .center))
            )
    }

    /// Borda acesa vermelho → azul, parada. Só para superfícies de IA.
    func bicolorBorder(cornerRadius: CGFloat, lineWidth: CGFloat = 1.5) -> some View {
        overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.bicolor, lineWidth: lineWidth))
    }

    /// Borda animada (border-beam) com a paleta da borracha. Só para superfícies de IA.
    /// `.md` faz a luz correr pela borda; `.pulseInner` respira dentro de um botão.
    /// Nos campos, `active` vem do foco: a borda acende quando você clica para digitar.
    /// Com "Reduzir movimento" ligado, vira a borda bicolor parada.
    func aiBeam(_ size: BeamSize = .md, cornerRadius: CGFloat, active: Bool = true) -> some View {
        modifier(AIBeam(size: size, cornerRadius: cornerRadius, active: active))
    }
}

private struct AIBeam: ViewModifier {
    let size: BeamSize
    let cornerRadius: CGFloat
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.overlay {
                if active {
                    RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.bicolor, lineWidth: 1.2)
                }
            }
        } else {
            // Cores fixas (sem o giro de matiz do pacote) para ficar sempre no vermelho e no azul da marca.
            // Uma volta a cada 6 s (o padrão do pacote é ~2 s, rápido demais para ficar parado na tela).
            BorderBeam(size: size, colorVariant: .borracha, theme: .dark, staticColors: true,
                       duration: size.isPulse ? 4.6 : 6, active: active, borderRadius: cornerRadius) {
                content
            }
        }
    }
}

/// Fundo das janelas: grafite com a luz das duas metades da borracha atravessando.
struct AmbientBackground: View {
    var body: some View {
        ZStack {
            Theme.canvas
            RadialGradient(colors: [Theme.brandRed.opacity(0.16), .clear], center: UnitPoint(x: 0.08, y: 0.0),
                           startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.accent.opacity(0.20), .clear], center: UnitPoint(x: 1.0, y: 1.0),
                           startRadius: 0, endRadius: 620)
        }
        .ignoresSafeArea()
    }
}

/// Metadado em mono versal, como "ORGANIZADOS 12/48" ou "LIDO NO SEU MAC".
struct MonoLabel: View {
    let text: String
    var color: Color = .secondary

    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(LocalizedStringKey(text))
            .textCase(.uppercase)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .tracking(0.8)
            .foregroundStyle(color)
    }
}

struct RiskBadge: View {
    let safety: DevSafety

    var body: some View {
        let color = Theme.color(for: safety)
        Label(Theme.label(for: safety), systemImage: Theme.icon(for: safety))
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .imageScale(.small)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
    }
}

/// Cartão de vidro.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
    }
}

/// Tecla de atalho (ex.: ⌘ K).
struct KeyCap: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.cardStroke))
    }
}

/// Botão principal: pílula no azul-borracha, com luz no topo e brilho embaixo.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.82 : 1), in: .capsule)
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                                           startPoint: .top, endPoint: .center)))
            .shadow(color: Theme.accent.opacity(isEnabled ? 0.45 : 0), radius: 10, y: 4)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(.capsule)
    }
}

/// Botão secundário: pílula grafite.
struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small || controlSize == .mini
        return configuration.label
            .font(small ? .caption.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, small ? 10 : 14)
            .padding(.vertical, small ? 4 : 7)
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06), in: .capsule)
            .overlay(Capsule().strokeBorder(Theme.cardStroke))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [Theme.highlight, .clear],
                                                           startPoint: .top, endPoint: .center)))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == AccentButtonStyle {
    static var accent: AccentButtonStyle { AccentButtonStyle() }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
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
        .frame(height: 8)
        .clipShape(.capsule)
        .background(Theme.card, in: .capsule)
        .accessibilityHidden(true)
    }
}

/// Símbolo da barra de menu: a silhueta do ícone (borracha com o canto gasto, dividida ao meio)
/// em uma cor só, como template para o macOS pintar.
enum MenuBarGlyph {
    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let body = NSRect(x: 2.5, y: 3.5, width: 13, height: 11)
            let path = NSBezierPath()
            let wear: CGFloat = 5.5, r: CGFloat = 1.6
            path.move(to: NSPoint(x: body.minX + r, y: body.minY))
            path.line(to: NSPoint(x: body.maxX - r, y: body.minY))
            path.curve(to: NSPoint(x: body.maxX, y: body.minY + r),
                       controlPoint1: NSPoint(x: body.maxX, y: body.minY), controlPoint2: NSPoint(x: body.maxX, y: body.minY))
            path.line(to: NSPoint(x: body.maxX, y: body.maxY - r))
            path.curve(to: NSPoint(x: body.maxX - r, y: body.maxY),
                       controlPoint1: NSPoint(x: body.maxX, y: body.maxY), controlPoint2: NSPoint(x: body.maxX, y: body.maxY))
            path.line(to: NSPoint(x: body.minX + wear, y: body.maxY))
            path.curve(to: NSPoint(x: body.minX, y: body.maxY - wear),
                       controlPoint1: NSPoint(x: body.minX + wear * 0.3, y: body.maxY),
                       controlPoint2: NSPoint(x: body.minX, y: body.maxY - wear * 0.3))
            path.line(to: NSPoint(x: body.minX, y: body.minY + r))
            path.curve(to: NSPoint(x: body.minX + r, y: body.minY),
                       controlPoint1: NSPoint(x: body.minX, y: body.minY), controlPoint2: NSPoint(x: body.minX, y: body.minY))
            path.close()
            NSColor.black.setFill()
            path.fill()
            // a divisão entre as duas cores vira um corte vazado
            NSGraphicsContext.current?.compositingOperation = .clear
            NSRect(x: body.midX - 0.6, y: body.minY, width: 1.2, height: body.height).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
