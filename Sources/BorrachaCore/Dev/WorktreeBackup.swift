import Foundation

/// `git worktree remove` apaga de vez tudo que o git ignora (ex.: `.env`), mesmo com o
/// `git status` limpo. Aqui ficam os arquivos ignorados que não se recriam sozinhos, para
/// guardar uma cópia antes de remover e devolver no desfazer.
public enum WorktreeBackup {
    /// Pastas ignoradas que se recriam (install, build) e não precisam de cópia.
    static let regenerable: Set<String> = [
        "node_modules", ".build", "build", "dist", "out", ".next", ".nuxt", ".turbo", ".svelte-kit",
        ".parcel-cache", ".vercel", ".expo", "target", ".venv", "venv", "env", "Pods", "DerivedData",
        ".gradle", "coverage", ".cache", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache",
        ".swiftpm", ".dart_tool", "vendor",
    ]

    /// Acima disso o Borracha não guarda cópia e o worktree vira "Cuidado".
    public static let maxBytes: Int64 = 200_000_000

    public struct Inventory: Sendable, Equatable {
        /// Caminhos relativos ao worktree (pastas terminam em "/").
        public var entries: [String]
        public var bytes: Int64

        public var isEmpty: Bool { entries.isEmpty }
        public var fitsBackup: Bool { bytes <= WorktreeBackup.maxBytes }

        /// Ex.: ".env, .env.local e mais 3".
        public var summary: String {
            let names = entries.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            let shown = names.prefix(3).joined(separator: ", ")
            return names.count > 3 ? String(localized: "\(shown) e mais \(names.count - 3)") : shown
        }
    }

    /// Arquivos e pastas ignorados pelo git que não se recriam sozinhos.
    public static func inventory(of worktree: URL) async -> Inventory {
        guard let git = Shell.which("git"),
              let r = try? await Shell.run(git, ["-C", worktree.path, "ls-files", "--others", "--ignored",
                                                 "--exclude-standard", "--directory"]),
              r.ok else { return Inventory(entries: [], bytes: 0) }
        let entries = r.stdout.split(separator: "\n").map(String.init).filter { entry in
            let components = entry.split(separator: "/").map(String.init)
            if components.contains(where: regenerable.contains) { return false }
            return components.last != ".DS_Store"
        }
        let bytes = entries.reduce(Int64(0)) { total, entry in
            total + ActionExecutor.size(of: worktree.appending(path: entry))
        }
        return Inventory(entries: entries, bytes: bytes)
    }

    /// Copia as entradas para `destination`, mantendo os caminhos relativos.
    public static func copy(_ entries: [String], from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        for entry in entries {
            let relative = entry.hasSuffix("/") ? String(entry.dropLast()) : entry
            let from = source.appending(path: relative)
            let to = destination.appending(path: relative)
            guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: to)
        }
    }

    /// Lista o conteúdo de uma cópia (para restaurar tudo de volta).
    static func entries(in backup: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: backup.path)) ?? []
    }
}
