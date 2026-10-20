import Foundation
import NaturalLanguage

/// Vetores de sentido feitos no próprio Mac (framework NaturalLanguage da Apple). Nada é enviado.
/// Cada idioma tem o seu espaço de vetores: só dá para comparar textos do mesmo idioma.
public struct TextVector: Sendable, Equatable {
    public let language: String
    /// Normalizado (norma 1) e guardado em Int8 para ocupar pouco espaço.
    public let values: [Int8]

    public var encoded: String { "\(language):" + Data(values.map { UInt8(bitPattern: $0) }).base64EncodedString() }

    public init(language: String, values: [Int8]) {
        self.language = language
        self.values = values
    }

    public init?(encoded: String) {
        guard let colon = encoded.firstIndex(of: ":"),
              let data = Data(base64Encoded: String(encoded[encoded.index(after: colon)...])) else { return nil }
        language = String(encoded[..<colon])
        values = data.map { Int8(bitPattern: $0) }
    }

    /// Similaridade de cosseno entre dois vetores normalizados (0 se forem de idiomas diferentes).
    public func similarity(to other: TextVector) -> Double {
        guard language == other.language, values.count == other.values.count else { return 0 }
        var sum = 0
        for i in values.indices { sum += Int(values[i]) * Int(other.values[i]) }
        return Double(sum) / (127 * 127)
    }
}

public enum LocalEmbedder {
    static let languages: [NLLanguage] = [.portuguese, .english, .spanish]

    /// `nil` se o macOS não tiver o modelo do idioma ou o texto for curto demais.
    public static func vector(for text: String, forcing forced: NLLanguage? = nil) -> TextVector? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 3 else { return nil }
        let language = forced ?? detect(clean)
        guard let embedding = NLEmbedding.sentenceEmbedding(for: language),
              let raw = embedding.vector(for: String(clean.prefix(600))) else { return nil }
        let norm = sqrt(raw.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        let values = raw.map { Int8(max(-127, min(127, ($0 / norm * 127).rounded()))) }
        return TextVector(language: language.rawValue, values: values)
    }

    /// Entre os idiomas com modelo, o que mais combina; português quando houver dúvida (é o do app).
    static func detect(_ text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages
        recognizer.processString(text)
        return recognizer.dominantLanguage ?? .portuguese
    }
}
