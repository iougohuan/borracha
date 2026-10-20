import Foundation

/// Pasta de tempo: `~/Arquivo/2026/10 Outubro/`.
/// A primeira regra de organização do Borracha; a IA vai sugerir subpastas depois.
public struct TimeArchive: Sendable {
    public let root: URL

    public init(root: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Arquivo", directoryHint: .isDirectory)) {
        self.root = root
    }

    public func folder(for date: Date, calendar: Calendar = .current) -> URL {
        let c = calendar.dateComponents([.year, .month], from: date)
        let year = c.year ?? 1970
        let month = c.month ?? 1
        return root
            .appending(path: String(year), directoryHint: .isDirectory)
            .appending(path: String(format: "%02d %@", month, Self.monthNames[month - 1]),
                       directoryHint: .isDirectory)
    }

    /// `~/Arquivo/Faturas e recibos/2026/10 Outubro/`: tema primeiro, depois o tempo.
    public func folder(for record: FileRecord, label: ContentLabel) -> URL {
        let themed = TimeArchive(root: root.appending(path: label.suggestedFolder, directoryHint: .isDirectory))
        return themed.folder(for: record)
    }

    public func folder(for record: FileRecord) -> URL {
        folder(for: record.created ?? record.modified ?? .now)
    }

    static let monthNames = [
        "Janeiro", "Fevereiro", "Março", "Abril", "Maio", "Junho",
        "Julho", "Agosto", "Setembro", "Outubro", "Novembro", "Dezembro",
    ]
}
