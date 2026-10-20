import CryptoKit
import Foundation

/// Arquivos com exatamente o mesmo conteúdo. `keep` é o que o Borracha sugere manter; o resto é `extras`.
public struct DuplicateGroup: Sendable, Identifiable, Equatable {
    public var id: String { keep.id }
    public let keep: FileRecord
    public let extras: [FileRecord]

    public init(keep: FileRecord, extras: [FileRecord]) {
        self.keep = keep
        self.extras = extras
    }

    public var files: [FileRecord] { [keep] + extras }
    /// Espaço que volta ao mandar os extras para o Lixo.
    public var reclaimableBytes: Int64 { extras.reduce(0) { $0 + $1.bytes } }
}

/// Acha duplicatas por conteúdo: agrupa pelo tamanho, confere o começo e só então calcula o hash completo.
/// Tudo local; nenhum conteúdo é guardado, só os hashes durante a busca.
public enum DuplicateFinder {
    /// Abaixo disso não vale a pena (e há muitos arquivos minúsculos iguais, como `.gitkeep`).
    public static let minimumBytes: Int64 = 4096

    public static func find(in records: [FileRecord], minimumBytes: Int64 = minimumBytes,
                            progress: (@Sendable (Int) -> Void)? = nil) async -> [DuplicateGroup] {
        await Task.detached(priority: .utility) {
            findSync(in: records, minimumBytes: minimumBytes, progress: progress)
        }.value
    }

    static func findSync(in records: [FileRecord], minimumBytes: Int64,
                         progress: (@Sendable (Int) -> Void)?) -> [DuplicateGroup] {
        var bySize: [Int64: [FileRecord]] = [:]
        var projectCache: [URL: Bool] = [:]
        for record in records {
            // Cópia dentro de um projeto (repositório, app Xcode, pacote) é parte dele: tirar quebra o projeto.
            guard !isInsideProject(record.url, cache: &projectCache) else { continue }
            guard let size = exactSize(record.url), size >= minimumBytes else { continue }
            bySize[size, default: []].append(record)
        }
        var groups: [DuplicateGroup] = []
        var checked = 0
        for (_, sameSize) in bySize where sameSize.count > 1 {
            if Task.isCancelled { break }
            var byHead: [String: [FileRecord]] = [:]
            for record in sameSize {
                guard let digest = hash(record.url, limit: 65_536) else { continue }
                byHead[digest, default: []].append(record)
            }
            for (_, sameHead) in byHead where sameHead.count > 1 {
                var byFull: [String: [FileRecord]] = [:]
                for record in sameHead {
                    guard let digest = hash(record.url, limit: nil) else { continue }
                    byFull[digest, default: []].append(record)
                    checked += 1
                    progress?(checked)
                }
                for (_, same) in byFull where same.count > 1 {
                    let ordered = same.sorted(by: preferred)
                    groups.append(DuplicateGroup(keep: ordered[0], extras: Array(ordered.dropFirst())))
                }
            }
        }
        return groups.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    private static let projectMarkers = [".git", "Package.swift", "package.json", "Cargo.toml", "go.mod",
                                         "pyproject.toml", "Gemfile", "pom.xml", "build.gradle", "Podfile"]
    private static let boundaryNames: Set<String> = ["Desktop", "Downloads", "Documents"]

    /// Sobe pelas pastas até Desktop, Downloads ou Documents procurando marcas de projeto.
    static func isInsideProject(_ url: URL, cache: inout [URL: Bool]) -> Bool {
        var folder = url.deletingLastPathComponent()
        var visited: [URL] = []
        var result = false
        while folder.pathComponents.count > 3 {
            if let known = cache[folder] { result = known; break }
            visited.append(folder)
            if boundaryNames.contains(folder.lastPathComponent) { break }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(where: { projectMarkers.contains($0) || $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }) {
                result = true
                break
            }
            folder = folder.deletingLastPathComponent()
        }
        for v in visited { cache[v] = result }
        return result
    }

    /// Quem fica: fora de Downloads, nome sem cara de cópia, mais antigo, caminho mais curto.
    static func preferred(_ a: FileRecord, _ b: FileRecord) -> Bool {
        let ka = rank(a), kb = rank(b)
        if ka.0 != kb.0 { return ka.0 < kb.0 }
        if ka.1 != kb.1 { return ka.1 < kb.1 }
        if ka.2 != kb.2 { return ka.2 < kb.2 }
        return ka.3 < kb.3
    }

    private static func rank(_ r: FileRecord) -> (Int, Int, Date, Int) {
        let inDownloads = r.url.pathComponents.contains("Downloads") ? 1 : 0
        let name = r.url.deletingPathExtension().lastPathComponent.lowercased()
        let looksLikeCopy = name.range(of: #"( \(\d+\)| copy| cópia| copia|-\d+$)"#, options: .regularExpression) != nil ? 1 : 0
        return (inDownloads, looksLikeCopy, r.created ?? r.modified ?? .distantFuture, r.url.path.count)
    }

    private static func exactSize(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    /// SHA-256 do arquivo (ou só dos primeiros `limit` bytes), lido em blocos.
    static func hash(_ url: URL, limit: Int?) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? .max
        while remaining > 0 {
            let chunk = min(remaining, 1 << 20)
            guard let data = try? handle.read(upToCount: chunk), !data.isEmpty else { break }
            hasher.update(data: data)
            remaining -= data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
