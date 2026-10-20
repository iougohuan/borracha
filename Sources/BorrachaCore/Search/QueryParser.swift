import Foundation

/// A pergunta em linguagem natural, separada em filtros (tipo, época) e palavras para buscar.
public struct ParsedQuery: Sendable, Equatable {
    public var original: String
    /// Palavras que importam, sem acento e sem as de ligação ("o", "do", "onde"…).
    public var terms: [String]
    public var kinds: Set<FileKind> = []
    public var extensions: Set<String> = []
    public var dateRange: Range<Date>?
    /// Frase usada para a busca por sentido (embeddings): a pergunta sem os filtros já entendidos.
    public var semanticText: String

    public var hasFilters: Bool { !kinds.isEmpty || !extensions.isEmpty || dateRange != nil }
    public var isEmpty: Bool { terms.isEmpty && !hasFilters }
}

public enum QueryParser {
    static let stopwords: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "uns", "umas", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas",
        "que", "qual", "quais", "eu", "meu", "minha", "meus", "minhas", "arquivo", "arquivos", "aquele", "aquela", "onde",
        "esta", "esta", "estava", "salvei", "baixei", "achar", "ache", "encontrar", "encontre", "procurar", "procure",
        "buscar", "busque", "mostrar", "mostre", "me", "para", "pra", "por", "com", "sobre", "e", "ou", "foi", "fui",
        "tinha", "tenho", "preciso", "quero", "ver", "abrir", "abra", "tem", "ha", "uns", "ao", "aos", "pelo", "pela",
        "the", "of", "my", "file", "files", "where", "is", "was", "find", "show", "that", "this", "from", "i", "a", "an",
        "and", "or", "to", "in", "on", "for", "with", "about", "last", "ultimo", "ultima", "ultimos", "ultimas",
        "passado", "passada", "esse", "essa", "este", "isso", "semana", "mes", "ano", "dia", "dias", "semanas", "meses",
        "anos", "hoje", "ontem", "anteontem", "recente", "recentes",
    ]

    /// Palavras que viram filtro de tipo.
    static let kindWords: [(words: [String], kinds: Set<FileKind>, exts: Set<String>)] = [
        (["pdf", "pdfs"], [], ["pdf"]),
        (["planilha", "planilhas", "excel", "xlsx", "csv", "spreadsheet"], [], ["xlsx", "xls", "csv", "numbers"]),
        (["apresentacao", "apresentacoes", "slides", "slide", "keynote", "pptx", "powerpoint"], [], ["key", "pptx", "ppt"]),
        (["documento", "documentos"], [.document], []),
        (["word", "docx", "doc"], [], ["docx", "doc", "pages"]),
        (["print", "prints", "screenshot", "screenshots", "captura", "capturas"], [.screenshot], []),
        (["foto", "fotos", "imagem", "imagens", "image", "images", "photo", "photos", "png", "jpg", "jpeg", "heic"], [.image, .screenshot], []),
        (["video", "videos", "filme", "filmes", "mp4", "mov"], [.video], []),
        (["audio", "audios", "musica", "musicas", "mp3", "podcast"], [.audio], []),
        (["instalador", "instaladores", "dmg", "pkg"], [.installer], []),
        (["zip", "compactado", "compactados", "rar"], [.archive], ["zip", "rar", "7z", "tar", "gz"]),
    ]

    static let months = ["janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto", "setembro",
                         "outubro", "novembro", "dezembro"]

    public static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> ParsedQuery {
        let folded = fold(text)
        var query = ParsedQuery(original: text, terms: [], semanticText: "")
        var rest = " " + folded.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: " ", options: .regularExpression) + " "

        func consume(_ phrase: String) -> Bool {
            guard rest.contains(" \(phrase) ") else { return false }
            rest = rest.replacingOccurrences(of: " \(phrase) ", with: " ")
            return true
        }

        let startOfToday = calendar.startOfDay(for: now)
        func days(_ n: Int, from date: Date) -> Date { calendar.date(byAdding: .day, value: n, to: date) ?? date }
        func set(_ start: Date, _ end: Date) { query.dateRange = start..<end }

        if consume("anteontem") { set(days(-2, from: startOfToday), days(-1, from: startOfToday)) }
        else if consume("ontem") { set(days(-1, from: startOfToday), startOfToday) }
        else if consume("hoje") { set(startOfToday, days(1, from: startOfToday)) }
        else if consume("semana passada") || consume("na semana passada") {
            let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
            set(days(-7, from: week), week)
        } else if consume("esta semana") || consume("essa semana") {
            let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
            set(week, days(7, from: week))
        } else if consume("mes passado") {
            let month = calendar.dateInterval(of: .month, for: now)?.start ?? startOfToday
            set(calendar.date(byAdding: .month, value: -1, to: month) ?? month, month)
        } else if consume("este mes") || consume("esse mes") {
            let month = calendar.dateInterval(of: .month, for: now)?.start ?? startOfToday
            set(month, calendar.date(byAdding: .month, value: 1, to: month) ?? now)
        } else if consume("ano passado") {
            let year = calendar.dateInterval(of: .year, for: now)?.start ?? startOfToday
            set(calendar.date(byAdding: .year, value: -1, to: year) ?? year, year)
        } else if let match = rest.range(of: #" ultimos? (\d+) (dias?|semanas?|meses|mes) "#, options: .regularExpression) {
            let parts = rest[match].split(separator: " ")
            if let n = Int(parts[1]) {
                let unit = String(parts[2])
                let component: Calendar.Component = unit.hasPrefix("dia") ? .day : unit.hasPrefix("sem") ? .weekOfYear : .month
                set(calendar.date(byAdding: component, value: -n, to: now) ?? now, days(1, from: now))
            }
            rest.replaceSubrange(match, with: " ")
        } else if let match = rest.range(of: #" ha (\d+) (dias?|semanas?|meses|mes) "#, options: .regularExpression) {
            let parts = rest[match].split(separator: " ")
            if let n = Int(parts[1]) {
                let unit = String(parts[2])
                let component: Calendar.Component = unit.hasPrefix("dia") ? .day : unit.hasPrefix("sem") ? .weekOfYear : .month
                let center = calendar.date(byAdding: component, value: -n, to: startOfToday) ?? startOfToday
                let slack = component == .day ? 1 : component == .weekOfYear ? 4 : 15
                set(days(-slack, from: center), days(slack + 1, from: center))
            }
            rest.replaceSubrange(match, with: " ")
        } else if let match = rest.range(of: #" (19|20)\d\d "#, options: .regularExpression), let year = Int(rest[match].trimmingCharacters(in: .whitespaces)),
                  let start = calendar.date(from: DateComponents(year: year)), let end = calendar.date(from: DateComponents(year: year + 1)) {
            set(start, end)
            rest.replaceSubrange(match, with: " ")
        } else if let index = months.firstIndex(where: { consume($0) || consume("de \($0)") }),
                  // "outubro" sozinho: o do ano corrente, ou do anterior se ainda não chegou
                  case let thisYear = calendar.component(.year, from: now),
                  case let year = (index + 1 > calendar.component(.month, from: now)) ? thisYear - 1 : thisYear,
                  let start = calendar.date(from: DateComponents(year: year, month: index + 1)),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) {
            set(start, end)
        }

        var words = rest.split(separator: " ").map(String.init)
        words.removeAll { word in
            for entry in kindWords where entry.words.contains(word) {
                query.kinds.formUnion(entry.kinds)
                query.extensions.formUnion(entry.exts)
                return true
            }
            return false
        }
        query.terms = words.filter { !stopwords.contains($0) && $0.count > 1 }
        query.semanticText = (query.terms.joined(separator: " ")).trimmingCharacters(in: .whitespaces)
        return query
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}
