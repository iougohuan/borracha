import Foundation

/// Uma regra que a pessoa ligou com "Sempre fazer isso". O Borracha a aplica sozinho, com diário e desfazer.
public struct AutoRule: Codable, Sendable, Equatable, Identifiable {
    public enum Action: Codable, Sendable, Equatable {
        /// Pasta de destino, com `~` (ex.: `~/Documents/Financeiro`).
        case move(String)
        case trash
    }

    /// A chave da regra aprendida que a originou (`save:pdf`, `trash:dmg`).
    public let id: String
    public let ext: String
    public var action: Action
    public var enabled: Bool
    public let createdAt: Date

    public init(id: String, ext: String, action: Action, enabled: Bool = true, createdAt: Date = .now) {
        self.id = id
        self.ext = ext
        self.action = action
        self.enabled = enabled
        self.createdAt = createdAt
    }

    /// Frase para a tela de regras.
    public var text: String {
        switch action {
        case .move(let folder): String(localized: "Arquivos .\(ext) de Downloads e Desktop vão sozinhos para \(folder)")
        case .trash: String(localized: "Arquivos .\(ext) velhos de Downloads e Desktop vão sozinhos para o Lixo")
        }
    }

    /// Marca no diário: o desfazer de uma ação automática desliga a regra.
    public var journalTag: String { "auto:\(id)" }
}

/// O que o Borracha aceita fazer sozinho. Conservador de propósito: só tipos descartáveis vão para o Lixo.
public enum AutoPolicy {
    /// Pastas que as regras olham, direto (sem subpastas).
    public static func sourceFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        ["Downloads", "Desktop"].map { home.appending(path: $0, directoryHint: .isDirectory) }
    }

    /// Tipos que dá para sugerir (e fazer sozinho) mandar para o Lixo. PDF, imagem e documentos ficam de fora.
    public static let disposableExtensions: Set<String> = ["dmg", "pkg", "iso", "zip", "torrent", "ipa"]
    /// Download em andamento: nunca mexer.
    public static let partialExtensions: Set<String> = ["crdownload", "download", "part", "tmp", "partial", "opdownload"]

    /// Tempo sem mexer no arquivo antes de movê-lo (o download pode ainda estar terminando).
    public static let settleSeconds: TimeInterval = 10 * 60
    /// Idade mínima para ir ao Lixo.
    public static let trashAgeDays = 14

    public static func canTrash(ext: String) -> Bool { disposableExtensions.contains(ext.lowercased()) }

    /// Os arquivos que a regra pegaria agora. Função pura: o app é quem executa.
    public static func matches(_ rule: AutoRule, in records: [FileRecord], now: Date = .now,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [FileRecord] {
        guard rule.enabled, !partialExtensions.contains(rule.ext) else { return [] }
        let sources = Set(sourceFolders(home: home).map { PathGuard.canonical($0).path })
        if case .trash = rule.action, !canTrash(ext: rule.ext) { return [] }
        return records.filter { record in
            guard record.url.pathExtension.lowercased() == rule.ext,
                  sources.contains(PathGuard.canonical(record.url.deletingLastPathComponent()).path),
                  let touched = record.lastTouched else { return false }
            let age = now.timeIntervalSince(touched)
            switch rule.action {
            case .move(let folder):
                let destination = PathGuard.canonical(URL(filePath: (folder as NSString).expandingTildeInPath)).path
                return age >= settleSeconds && !record.url.path.hasPrefix(destination + "/")
            case .trash:
                return age >= Double(trashAgeDays) * 86_400
            }
        }
    }
}
