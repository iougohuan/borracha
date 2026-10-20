import Foundation

/// O que o arquivo parece ser, pelo nome e pelo trecho do conteúdo.
public struct ContentLabel: Sendable, Equatable {
    public enum Category: String, Sendable, CaseIterable {
        case invoice = "Faturas e recibos"
        case bank = "Extratos"
        case tax = "Impostos"
        case contract = "Contratos"
        case resume = "Currículos"
        case identity = "Documentos pessoais"
        case travel = "Viagens"
        case study = "Estudos"
        case manual = "Manuais"

        /// Nome para mostrar na interface, no idioma atual. O `rawValue` (em português) é o nome da
        /// pasta no disco e a chave do índice: não use o `rawValue` como rótulo na tela.
        public var localizedName: String {
            switch self {
            case .invoice: String(localized: "Faturas e recibos")
            case .bank: String(localized: "Extratos")
            case .tax: String(localized: "Impostos")
            case .contract: String(localized: "Contratos")
            case .resume: String(localized: "Currículos")
            case .identity: String(localized: "Documentos pessoais")
            case .travel: String(localized: "Viagens")
            case .study: String(localized: "Estudos")
            case .manual: String(localized: "Manuais")
            }
        }

        /// Rótulo localizado a partir do nome em português guardado (índice, pasta). Se não for
        /// uma categoria conhecida, devolve o próprio texto.
        public static func localizedName(forStored name: String) -> String {
            Category(rawValue: name)?.localizedName ?? name
        }
    }

    public let category: Category
    /// Quantos sinais bateram (nome pesa mais que conteúdo).
    public let score: Int
    /// As palavras que levaram a essa conclusão, para mostrar o porquê.
    public let evidence: [String]

    /// Documentos pessoais e financeiros nunca entram em sugestão de apagar, só de organizar.
    public var isSensitive: Bool {
        switch category {
        case .identity, .bank, .tax, .contract: true
        default: false
        }
    }

    public var suggestedFolder: String { category.rawValue }

    /// Nome da categoria para mostrar na interface (a pasta continua em português).
    public var localizedName: String { category.localizedName }
}

/// Classificação por palavras-chave (português e inglês). Funciona sem IA e sem internet;
/// a IA local pode refinar depois, mas o básico não depende dela.
public enum ContentClassifier {
    private static let rules: [(ContentLabel.Category, [String])] = [
        (.invoice, ["fatura", "invoice", "recibo", "receipt", "nota fiscal", "nfe", "nf-e", "boleto", "pagamento", "total a pagar", "vencimento", "order confirmation"]),
        (.bank, ["extrato", "bank statement", "saldo", "agência", "conta corrente", "pix", "statement"]),
        (.tax, ["imposto de renda", "irpf", "declaração", "darf", "receita federal", "tax return", "w-2", "1099"]),
        (.contract, ["contrato", "contract", "cláusula", "clausula", "contratante", "contratada", "agreement", "termos de serviço", "locação", "locacao"]),
        (.resume, ["currículo", "curriculum", "resume", "cv ", "experiência profissional", "work experience", "formação acadêmica"]),
        (.identity, ["cpf", "rg ", "passaporte", "passport", "carteira de identidade", "cnh", "habilitação", "certidão", "driver license", "social security"]),
        (.travel, ["passagem", "boarding pass", "cartão de embarque", "reserva", "booking", "hotel", "itinerary", "itinerário", "voucher"]),
        (.study, ["abstract", "resumo", "referências", "references", "artigo", "paper", "tese", "dissertação", "apostila", "aula", "lecture", "curso"]),
        (.manual, ["manual", "guia do usuário", "user guide", "instruções de uso", "quick start", "datasheet"]),
    ]

    /// `nil` se nada bateu com força suficiente: melhor não opinar do que chutar.
    public static func classify(name: String, snippet: String?) -> ContentLabel? {
        let fileName = name.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        let body = (snippet ?? "").lowercased()
        var best: ContentLabel?
        for (category, words) in rules {
            var score = 0
            var evidence: [String] = []
            for word in words {
                if fileName.contains(word) { score += 3; evidence.append(word) }
                else if body.contains(word) { score += 1; evidence.append(word) }
            }
            if score >= 3, score > (best?.score ?? 0) {
                best = ContentLabel(category: category, score: score, evidence: Array(evidence.prefix(4)))
            }
        }
        return best
    }
}
