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

    public func folder(for record: FileRecord) -> URL {
        folder(for: record.created ?? record.modified ?? .now)
    }

    static let monthNames = [
        "Janeiro", "Fevereiro", "Março", "Abril", "Maio", "Junho",
        "Julho", "Agosto", "Setembro", "Outubro", "Novembro", "Dezembro",
    ]
}
