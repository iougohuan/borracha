import Foundation

extension MemoryStore {
    /// Quantas vezes um padrão precisa se repetir para virar regra.
    public static let minimumEvidence = 3

    static let weekdays = ["domingo", "segunda", "terça", "quarta", "quinta", "sexta", "sábado"]

    /// Transforma os eventos em regras legíveis. Roda de novo sem duplicar (a regra é atualizada pela chave),
    /// e uma regra que a pessoa desligou continua desligada.
    public func deriveRules(calendar: Calendar = .current) throws {
        let db = try handle()
        let minimum = Int64(Self.minimumEvidence)

        // Onde você salva: para cada extensão, a pasta de destino mais comum.
        let saves = try Self.query(db, """
            SELECT ext, to_folder, COUNT(*) AS c FROM events
            WHERE kind = 'moved' AND ext != '' AND to_folder != '' GROUP BY ext, to_folder
            HAVING c >= ? ORDER BY ext, c DESC
            """, [.int(minimum)])
        var seenExtensions = Set<String>()
        for row in saves {
            guard let ext = row[0].string, let folder = row[1].string, let count = row[2].int,
                  seenExtensions.insert(ext).inserted else { continue }
            try upsertRule(key: "save:\(ext)", kind: "salva", text: "Arquivos .\(ext) costumam ir para \(folder)",
                           evidence: Int(count), confidence: min(Double(count) / 10, 1))
        }

        // O que você manda para o Lixo.
        let trashed = try Self.query(db, """
            SELECT ext, COUNT(*) AS c FROM events WHERE kind = 'trashed' AND ext != '' GROUP BY ext HAVING c >= ? ORDER BY c DESC
            """, [.int(minimum)])
        for row in trashed {
            guard let ext = row[0].string, let count = row[1].int else { continue }
            try upsertRule(key: "trash:\(ext)", kind: "apaga", text: "Você costuma mandar arquivos .\(ext) para o Lixo",
                           evidence: Int(count), confidence: min(Double(count) / 10, 1))
        }

        // O que você ignora nas sugestões do Borracha.
        let ignored = try Self.query(db, """
            SELECT detail, COUNT(*) AS c FROM events WHERE source = 'borracha' AND kind = 'ignored' AND detail != ''
            GROUP BY detail HAVING c >= 2 ORDER BY c DESC
            """, [])
        for row in ignored {
            guard let detail = row[0].string, let count = row[1].int else { continue }
            try upsertRule(key: "ignore:\(detail)", kind: "ignora", text: "Você costuma ignorar sugestões sobre \(detail)",
                           evidence: Int(count), confidence: min(Double(count) / 6, 1))
        }

        // Quando você limpa: o dia da semana em que você mais aceita sugestões.
        let accepted = try Self.query(db, "SELECT ts FROM events WHERE source = 'borracha' AND kind = 'accepted'", [])
            .compactMap { $0[0].double }
        if accepted.count >= 4 {
            var perDay = [Int: Int]()
            for ts in accepted { perDay[calendar.component(.weekday, from: Date(timeIntervalSince1970: ts)) - 1, default: 0] += 1 }
            if let best = perDay.max(by: { $0.value < $1.value }), Double(best.value) / Double(accepted.count) >= 0.5 {
                let name = Self.weekdays[best.key]
                let article = (name == "sábado" || name == "domingo") ? "no" : "na"
                try upsertRule(key: "habit:weekday", kind: "hábito",
                               text: "Você costuma limpar \(article) \(name)",
                               evidence: best.value, confidence: min(Double(best.value) / 8, 1))
            }
        }
    }
}
