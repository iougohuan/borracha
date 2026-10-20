import Foundation

/// Um instalador (.dmg, .pkg) de um app que já está instalado: pode ir para o Lixo.
public struct InstalledInstaller: Sendable, Identifiable, Equatable {
    public init(record: FileRecord, appName: String) { self.record = record; self.appName = appName }
    public var id: String { record.id }
    public let record: FileRecord
    public let appName: String
}

public enum InstallerFinder {
    /// Nomes dos apps em /Applications e ~/Applications (sem `.app`).
    public static func installedAppNames(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationFolders: [URL]? = nil
    ) -> [String] {
        let folders = applicationFolders ?? [
            URL(filePath: "/Applications"), URL(filePath: "/Applications/Utilities"),
            home.appending(path: "Applications"),
        ]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { String($0.dropLast(4)) }
        }
    }

    public static func find(in records: [FileRecord], installedApps: [String]) -> [InstalledInstaller] {
        let apps = installedApps.map { (name: $0, key: key($0)) }.filter { $0.key.count >= 3 }
        return records.compactMap { record in
            guard record.kind == .installer else { return nil }
            let installer = key(record.url.deletingPathExtension().lastPathComponent)
            guard let app = apps.filter({ installer.hasPrefix($0.key) }).max(by: { $0.key.count < $1.key.count })
            else { return nil }
            return InstalledInstaller(record: record, appName: app.name)
        }.sorted { $0.record.bytes > $1.record.bytes }
    }

    /// "Visual-Studio-Code-1.95.dmg" e "Visual Studio Code" viram "visualstudiocode…".
    /// Versões e arquitetura vêm depois do nome, então comparar o começo basta.
    static func key(_ name: String) -> String {
        name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}
