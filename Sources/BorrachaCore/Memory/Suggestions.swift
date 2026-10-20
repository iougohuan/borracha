import Foundation

/// Algo que o Borracha propõe fazer, a partir do que aprendeu. Nada roda sem a pessoa aceitar
/// (ou ter ligado "sempre fazer isso" para aquele tipo).
public struct Suggestion: Identifiable, Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case move(String)
        case trash
    }

    public let id: String
    /// Agrupa para "nunca sugerir": "Instaladores", "Repetidos", "Arquivos .pdf".
    public let topic: String
    public let title: String
    public let detail: String
    /// Por que o Borracha sugere isso, em palavras.
    public let basis: String
    public let action: Action
    public let records: [FileRecord]
    /// A regra aprendida que originou a sugestão; só com ela dá para virar "sempre fazer isso".
    public let ruleKey: String?
    public let ext: String?

    public var bytes: Int64 { records.reduce(0) { $0 + $1.bytes } }

    /// `topic` no idioma atual. O `topic` em si segue em português: é a chave de "nunca sugerir".
    public var displayTopic: String { Self.localizedTopic(topic) }

    /// Traduz um tópico guardado ("Arquivos .pdf", "Instaladores", "Repetidos") para mostrar na tela.
    public static func localizedTopic(_ topic: String) -> String {
        if topic == "Instaladores" { return String(localized: "Instaladores") }
        if topic == "Repetidos" { return String(localized: "Repetidos") }
        let prefix = "Arquivos ."
        if topic.hasPrefix(prefix) {
            let ext = String(topic.dropFirst(prefix.count))
            return String(localized: "Arquivos .\(ext)")
        }
        return topic
    }

    /// "Sempre fazer isso" só para o que é seguro automatizar.
    public var canAutomate: Bool {
        guard ruleKey != nil, let ext else { return false }
        if case .trash = action { return AutoPolicy.canTrash(ext: ext) }
        return true
    }

    public var autoRule: AutoRule? {
        guard canAutomate, let ruleKey, let ext else { return nil }
        switch action {
        case .move(let folder): return AutoRule(id: ruleKey, ext: ext, action: .move(folder))
        case .trash: return AutoRule(id: ruleKey, ext: ext, action: .trash)
        }
    }
}

extension MemoryRule {
    /// A pasta de destino de uma regra "Arquivos .pdf costumam ir para ~/Documents/X".
    public var destination: String? {
        guard kind == "salva", let range = text.range(of: " costumam ir para ") else { return nil }
        let folder = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        return folder.isEmpty ? nil : folder
    }

    public var fileExtension: String? {
        guard key.hasPrefix("save:") || key.hasPrefix("trash:") else { return nil }
        return String(key.drop(while: { $0 != ":" }).dropFirst())
    }

    /// A frase da regra no idioma atual, para a tela de Memória. `text` é o que fica gravado
    /// (sempre em português, e é de lá que `destination` lê a pasta); use `displayText` para mostrar.
    public var displayText: String {
        switch key {
        case _ where key.hasPrefix("save:"):
            if let ext = fileExtension, let folder = destination {
                return String(localized: "Arquivos .\(ext) costumam ir para \(folder)")
            }
        case _ where key.hasPrefix("trash:"):
            if let ext = fileExtension {
                return String(localized: "Você costuma mandar arquivos .\(ext) para o Lixo")
            }
        case _ where key.hasPrefix("ignore:"):
            let topic = String(key.dropFirst("ignore:".count))
            let shown = Suggestion.localizedTopic(topic)
            return String(localized: "Você costuma ignorar sugestões sobre \(shown)")
        case "habit:weekday":
            // O dia da semana só existe no texto gravado ("Você costuma limpar na segunda").
            switch MemoryStore.weekdays.first(where: { text.hasSuffix(" " + $0) }) {
            case "domingo": return String(localized: "Você costuma limpar no domingo")
            case "segunda": return String(localized: "Você costuma limpar na segunda")
            case "terça": return String(localized: "Você costuma limpar na terça")
            case "quarta": return String(localized: "Você costuma limpar na quarta")
            case "quinta": return String(localized: "Você costuma limpar na quinta")
            case "sexta": return String(localized: "Você costuma limpar na sexta")
            case "sábado": return String(localized: "Você costuma limpar no sábado")
            default: break
            }
        default: break
        }
        return text
    }
}

public enum SuggestionEngine {
    /// Quantos arquivos soltos de um tipo precisam existir para valer uma sugestão.
    public static let minimumFiles = 1
    public static let minimumDuplicateBytes: Int64 = 10_000_000

    public static func make(
        rules: [MemoryRule], records: [FileRecord], installers: [InstalledInstaller] = [],
        duplicates: [DuplicateGroup] = [], autoRules: [AutoRule] = [], muted: Set<String> = [],
        now: Date = .now, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [Suggestion] {
        let enabled = rules.filter(\.enabled)
        let ignoredTopics = Set(enabled.filter { $0.kind == "ignora" }.compactMap { rule in
            rule.key.hasPrefix("ignore:") ? String(rule.key.dropFirst("ignore:".count)) : nil
        })
        let automated = Set(autoRules.filter(\.enabled).map(\.id))
        let sources = Set(AutoPolicy.sourceFolders(home: home).map { PathGuard.canonical($0).path })
        let loose = records.filter {
            sources.contains(PathGuard.canonical($0.url.deletingLastPathComponent()).path)
                && !AutoPolicy.partialExtensions.contains($0.url.pathExtension.lowercased())
        }
        var result: [Suggestion] = []

        for rule in enabled {
            guard let ext = rule.fileExtension, !automated.contains(rule.key) else { continue }
            let topic = "Arquivos .\(ext)"
            if rule.kind == "salva", let destination = rule.destination {
                let candidates = AutoPolicy.matches(AutoRule(id: rule.key, ext: ext, action: .move(destination)),
                                                    in: loose, now: now, home: home)
                // Um dia parado já mostra que a pessoa não vai mover sozinha.
                    .filter { now.timeIntervalSince($0.lastTouched ?? now) >= 86_400 }
                guard candidates.count >= minimumFiles else { continue }
                result.append(Suggestion(
                    id: rule.key, topic: topic,
                    title: candidates.count == 1
                        ? String(localized: "Mover 1 arquivo .\(ext) para \(destination)")
                        : String(localized: "Mover \(candidates.count) arquivos .\(ext) para \(destination)"),
                    detail: String(localized: "Estão soltos em Downloads ou Desktop."),
                    basis: String(localized: "Você moveu arquivos .\(ext) para lá \(rule.evidence) vezes."),
                    action: .move(destination), records: candidates, ruleKey: rule.key, ext: ext))
            } else if rule.kind == "apaga", AutoPolicy.canTrash(ext: ext), rule.evidence >= 3 {
                let candidates = AutoPolicy.matches(AutoRule(id: rule.key, ext: ext, action: .trash),
                                                    in: loose, now: now, home: home)
                guard candidates.count >= minimumFiles else { continue }
                result.append(Suggestion(
                    id: rule.key, topic: topic,
                    title: candidates.count == 1
                        ? String(localized: "Mandar 1 arquivo .\(ext) para o Lixo")
                        : String(localized: "Mandar \(candidates.count) arquivos .\(ext) para o Lixo"),
                    detail: String(localized: "Parados há mais de \(AutoPolicy.trashAgeDays) dias em Downloads ou Desktop."),
                    basis: String(localized: "Você já mandou \(rule.evidence) arquivos .\(ext) para o Lixo."),
                    action: .trash, records: candidates, ruleKey: rule.key, ext: ext))
            }
        }

        if !installers.isEmpty {
            result.append(Suggestion(
                id: "installers", topic: "Instaladores",
                title: installers.count == 1
                    ? String(localized: "Mandar 1 instalador para o Lixo")
                    : String(localized: "Mandar \(installers.count) instaladores para o Lixo"),
                detail: installers.prefix(3).map {
                    String(localized: "\($0.record.url.lastPathComponent) (\($0.appName) já está instalado)")
                }.joined(separator: " · "),
                basis: String(localized: "Os apps desses instaladores já estão no seu Mac."),
                action: .trash, records: installers.map(\.record), ruleKey: nil, ext: nil))
        }

        let extras = duplicates.flatMap(\.extras)
        if duplicates.reduce(0, { $0 + $1.reclaimableBytes }) >= minimumDuplicateBytes {
            result.append(Suggestion(
                id: "duplicates", topic: "Repetidos",
                title: String(localized: "Mandar \(extras.count) cópias repetidas para o Lixo"),
                detail: String(localized: "\(duplicates.count) grupos com conteúdo idêntico; o original de cada grupo fica."),
                basis: String(localized: "O Borracha comparou o conteúdo dos arquivos, não só o nome."),
                action: .trash, records: extras, ruleKey: nil, ext: nil))
        }

        return result
            .filter { !muted.contains($0.topic) && !ignoredTopics.contains($0.topic) }
            .sorted { $0.bytes > $1.bytes }
    }
}
