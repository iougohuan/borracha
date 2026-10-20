import Foundation

/// Heurística local (sem IA) para dar tema, nome e grupo a cada print a partir do OCR.
public enum ScreenshotTheme {
    /// Temas conhecidos e as palavras que os denunciam no texto do print.
    /// A ordem desempata: o primeiro com mais acertos vence.
    static var catalog: [(theme: String, keywords: [String])] { [
        ("Figma", ["figma", "auto layout", "prototype", "dev mode", "variants"]),
        ("Xcode", ["xcode", "swiftui", "simulator", "derived data", ".swift"]),
        ("VS Code", ["visual studio code", "vs code", "vscode"]),
        ("Cursor", ["cursor"]),
        ("Claude", ["claude", "anthropic"]),
        ("ChatGPT", ["chatgpt", "openai"]),
        ("Terminal", ["zsh", "bash", "npm ", "pnpm", "yarn ", "git ", "brew ", "sudo ", "~ %", "$ "]),
        ("GitHub", ["github", "pull request"]),
        ("Supabase", ["supabase"]),
        ("Vercel", ["vercel"]),
        ("Linear", ["linear"]),
        ("Notion", ["notion"]),
        ("Slack", ["slack"]),
        ("WhatsApp", ["whatsapp"]),
        (String(localized: "Comprovante"), ["comprovante", "pix", "transferência", "transferencia", "recibo",
                         "pagamento", "boleto", "r$", "receipt", "invoice"]),
        (String(localized: "Erro"), ["error", "erro", "exception", "failed", "falhou", "fatal", "traceback"]),
    ] }

    /// Tema usado quando nada do catálogo aparece.
    public static var fallback: String { String(localized: "Print") }

    public static func detect(in text: String) -> String? {
        let haystack = " " + text.lowercased() + " "
        var best: (theme: String, hits: Int)?
        for (theme, keywords) in catalog {
            let hits = keywords.reduce(0) { $0 + (containsWord(haystack, $1) ? 1 : 0) }
            if hits > 0, hits > (best?.hits ?? 0) { best = (theme, hits) }
        }
        return best?.theme
    }

    /// `contains` que exige início de palavra: "git " não casa com "digit ".
    static func containsWord(_ haystack: String, _ keyword: String) -> Bool {
        var start = haystack.startIndex
        while let r = haystack.range(of: keyword, range: start..<haystack.endIndex) {
            let startsWithLetter = keyword.first.map { $0.isLetter || $0.isNumber } ?? false
            if !startsWithLetter || r.lowerBound == haystack.startIndex { return true }
            let before = haystack[haystack.index(before: r.lowerBound)]
            if !(before.isLetter || before.isNumber) { return true }
            start = haystack.index(after: r.lowerBound)
        }
        return false
    }
}

public enum ScreenshotNamer {
    /// Limite do nome completo, extensão incluída (o APFS aceita 255 bytes).
    public static let maxLength = 120
    static let maxSnippetLength = 60

    /// `AAAA-MM-DD <tema> - <trecho do OCR>.png`
    public static func suggestedName(
        date: Date, ocr: OCRResult?, fileExtension: String = "png",
        calendar: Calendar = .current
    ) -> String {
        let day = dayString(date, calendar: calendar)
        let text = ocr?.text ?? ""
        let theme = ScreenshotTheme.detect(in: text)
        let snippet = ocr.flatMap { bestSnippet(in: $0.lines, excluding: theme) }

        var stem: String
        switch (theme, snippet) {
        case let (theme?, snippet?): stem = "\(day) \(theme) - \(snippet)"
        case let (theme?, nil): stem = "\(day) \(theme)"
        case let (nil, snippet?): stem = "\(day) \(snippet)"
        case (nil, nil): stem = "\(day) \(ScreenshotTheme.fallback)"
        }

        let ext = fileExtension.isEmpty ? "png" : fileExtension.lowercased()
        stem = sanitize(stem)
        let room = maxLength - ext.count - 1
        if stem.count > room { stem = truncate(stem, to: room) }
        return "\(stem).\(ext)"
    }

    public static func suggestedName(for record: FileRecord, ocr: OCRResult?) -> String {
        suggestedName(date: record.created ?? record.modified ?? .now, ocr: ocr,
                      fileExtension: record.url.pathExtension)
    }

    /// Tira o que o Finder ou o sistema de arquivos não aceitam bem e junta espaços.
    public static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let replaced = name.unicodeScalars.map { invalid.contains($0) ? " " : String($0) }.joined()
        var collapsed = replaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Nome começando com ponto vira arquivo oculto.
        while collapsed.hasPrefix(".") { collapsed.removeFirst() }
        collapsed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " -.").union(.whitespaces))
        return collapsed
    }

    /// A linha do OCR que melhor descreve o print: um título curto, com palavras de verdade.
    static func bestSnippet(in lines: [String], excluding theme: String?) -> String? {
        let menuWords: Set<String> = ["file", "edit", "view", "window", "help", "arquivo", "editar",
                                      "visualizar", "janela", "ajuda", "go", "tools", "history"]
        // Só as primeiras linhas: costumam ser título, cabeçalho ou a mensagem principal.
        for raw in lines.prefix(15) {
            var line = sanitize(raw)
            // "Figma — Checkout" com tema Figma vira só "Checkout".
            if let theme, line.lowercased().hasPrefix(theme.lowercased() + " ") {
                line = sanitize(String(line.dropFirst(theme.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -—–·|")))
            }
            let words = line.split(separator: " ")
            guard (2...12).contains(words.count), line.count >= 6 else { continue }
            let letters = line.unicodeScalars.filter(CharacterSet.letters.contains).count
            guard Double(letters) / Double(line.count) >= 0.6 else { continue }
            let lower = Set(words.map { $0.lowercased() })
            if lower.intersection(menuWords).count >= 2 { continue }
            if let theme, line.lowercased() == theme.lowercased() { continue }
            return truncate(line, to: maxSnippetLength)
        }
        return nil
    }

    /// Corta no último espaço antes do limite, para não partir palavras.
    static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let cut = String(text.prefix(limit))
        let trimmed = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: " -"))
    }

    static func dayString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}

/// Um print com o que o Borracha sugere para ele.
public struct ScreenshotSuggestion: Sendable, Identifiable, Hashable {
    public var id: String { record.id }
    public let record: FileRecord
    public let theme: String
    public let suggestedName: String

    public var date: Date { record.created ?? record.modified ?? .distantPast }

    public init(record: FileRecord, ocr: OCRResult?) {
        self.record = record
        self.theme = ScreenshotTheme.detect(in: ocr?.text ?? "") ?? ScreenshotTheme.fallback
        self.suggestedName = ScreenshotNamer.suggestedName(for: record, ocr: ocr)
    }
}

/// Prints do mesmo dia e do mesmo tema.
public struct ScreenshotGroup: Sendable, Identifiable, Hashable {
    public var id: String { "\(ScreenshotNamer.dayString(day, calendar: .current)) \(theme)" }
    public let day: Date
    public let theme: String
    public let items: [ScreenshotSuggestion]

    public var bytes: Int64 { items.reduce(0) { $0 + $1.record.bytes } }
}

public enum ScreenshotGrouper {
    /// Agrupa por dia e tema; dias mais recentes primeiro, e dentro do dia por tema.
    public static func group(
        _ suggestions: [ScreenshotSuggestion], calendar: Calendar = .current
    ) -> [ScreenshotGroup] {
        let fallbackTheme = ScreenshotTheme.fallback
        let buckets = Dictionary(grouping: suggestions) {
            GroupKey(day: calendar.startOfDay(for: $0.date), theme: $0.theme)
        }
        return buckets
            .map { key, items in
                ScreenshotGroup(day: key.day, theme: key.theme,
                                items: items.sorted { $0.date < $1.date })
            }
            .sorted { a, b in
                if a.day != b.day { return a.day > b.day }
                // O tema genérico vai por último no dia.
                if (a.theme == fallbackTheme) != (b.theme == fallbackTheme) {
                    return b.theme == fallbackTheme
                }
                return a.theme.localizedStandardCompare(b.theme) == .orderedAscending
            }
    }

    private struct GroupKey: Hashable {
        let day: Date
        let theme: String
    }
}
