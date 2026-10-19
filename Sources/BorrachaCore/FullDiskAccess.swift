import Foundation

/// O macOS não oferece API para perguntar se temos Full Disk Access.
/// A técnica comum (também usada pelo MacPrune) é tentar ler arquivos
/// que só ficam acessíveis com essa permissão.
public enum FullDiskAccess {
    public enum Status: Sendable, Equatable {
        case granted
        case denied
        /// Nenhum dos arquivos de teste existe nesta máquina.
        case unknown
    }

    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    static func probePaths(home: URL) -> [URL] {
        [
            "Library/Application Support/com.apple.TCC/TCC.db",
            "Library/Safari/Bookmarks.plist",
            "Library/Safari/CloudTabs.db",
        ].map { home.appending(path: $0) }
    }

    public static func status(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Status {
        var sawExisting = false
        for url in probePaths(home: home) {
            let fd = open(url.path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            // EPERM/EACCES: o arquivo existe mas o TCC bloqueou.
            if errno == EPERM || errno == EACCES { sawExisting = true }
        }
        return sawExisting ? .denied : .unknown
    }
}
