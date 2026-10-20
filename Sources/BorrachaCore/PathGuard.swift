import Foundation

/// Decide se o Borracha pode mover ou mandar um caminho para o Lixo.
///
/// Regra geral: só mexemos dentro da home do usuário, nunca na home inteira,
/// nunca nas pastas-raiz da home (Desktop, Documents…) e nunca em áreas
/// que o macOS ou apps protegem (Containers, iCloud, Keychains, TCC…).
public struct PathGuard: Sendable {
    public enum Violation: Error, Equatable, LocalizedError {
        case outsideHome(String)
        case homeItself
        case topLevelFolder(String)
        case protected(String)

        public var errorDescription: String? {
            switch self {
            case .outsideHome(let p): String(localized: "Fora da sua pasta pessoal: \(p)")
            case .homeItself: String(localized: "Não é possível mexer na pasta pessoal inteira.")
            case .topLevelFolder(let p): String(localized: "Pastas principais da home não podem ser movidas: \(p)")
            case .protected(let p): String(localized: "Caminho protegido pelo macOS ou por apps: \(p)")
            }
        }
    }

    /// Relativos à home. Qualquer coisa dentro deles é intocável.
    public static let protectedSubpaths: [String] = [
        "Library/Containers",
        "Library/Group Containers",
        "Library/Mobile Documents",
        "Library/CloudStorage",
        "Library/Keychains",
        "Library/Application Support/com.apple.TCC",
        "Library/Application Support/MobileSync",
        "Library/Mail",
        "Library/Messages",
        "Library/Photos",
        "Pictures/Photos Library.photoslibrary",
        ".ssh",
        ".gnupg",
        ".Trash",
    ]

    public let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = Self.canonical(home)
    }

    /// Caminho real (via `realpath`) da parte que existe, mais o resto do caminho.
    /// Evita divergências como `/var` × `/private/var` e resolve `..` antes de comparar.
    static func canonical(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let base = realpath(existing.path, &buffer) != nil
            ? URL(filePath: String(cString: buffer))
            : existing
        return rest.reduce(base) { $0.appending(path: $1) }
    }

    public func check(_ url: URL) throws {
        let target = Self.canonical(url)
        let homeComponents = home.pathComponents
        let components = target.pathComponents

        guard components.starts(with: homeComponents) else {
            throw Violation.outsideHome(target.path)
        }
        let relative = Array(components.dropFirst(homeComponents.count))
        if relative.isEmpty { throw Violation.homeItself }
        if relative.count == 1 { throw Violation.topLevelFolder(target.lastPathComponent) }

        for sub in Self.protectedSubpaths {
            let protectedComponents = sub.split(separator: "/").map(String.init)
            if relative.starts(with: protectedComponents) {
                throw Violation.protected(target.path)
            }
        }
    }

    public func isAllowed(_ url: URL) -> Bool {
        (try? check(url)) != nil
    }
}
