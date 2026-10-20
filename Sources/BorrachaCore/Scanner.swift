import CoreServices
import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, Codable, Sendable, CaseIterable {
    case screenshot, image, video, audio, document, archive, installer, code, other

    public var label: String {
        switch self {
        case .screenshot: String(localized: "Prints")
        case .image: String(localized: "Imagens")
        case .video: String(localized: "Vídeos")
        case .audio: String(localized: "Áudio")
        case .document: String(localized: "Documentos")
        case .archive: String(localized: "Compactados")
        case .installer: String(localized: "Instaladores")
        case .code: String(localized: "Código")
        case .other: String(localized: "Outros")
        }
    }

    static func classify(type: UTType?, isScreenshot: Bool) -> FileKind {
        if isScreenshot { return .screenshot }
        guard let type else { return .other }
        if type.conforms(to: .diskImage) || type.identifier == "com.apple.installer-package-archive" {
            return .installer
        }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return .code }
        if type.conforms(to: .pdf) || type.conforms(to: .text)
            || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet)
            || type.conforms(to: .compositeContent) {
            return .document
        }
        return .other
    }
}

public struct FileRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    public let created: Date?
    public let modified: Date?
    /// Última vez que foi aberto, segundo o Spotlight (`kMDItemLastUsedDate`).
    public let lastUsed: Date?
    public let kind: FileKind

    /// A data mais recente de uso real disponível.
    public var lastTouched: Date? {
        [lastUsed, modified, created].compactMap { $0 }.max()
    }

    public func isStale(olderThan days: Int, now: Date = .now) -> Bool {
        guard let touched = lastTouched else { return false }
        return now.timeIntervalSince(touched) > Double(days) * 86_400
    }
}

public struct ScanOptions: Sendable {
    public var roots: [URL]
    public var includeHidden = false
    /// Profundidade máxima abaixo de cada raiz. `nil` = sem limite.
    public var maxDepth: Int? = 6
    /// Lê `kMDItemLastUsedDate` e `kMDItemIsScreenCapture` no Spotlight.
    public var readSpotlightMetadata = true

    public init(roots: [URL], includeHidden: Bool = false, maxDepth: Int? = 6, readSpotlightMetadata: Bool = true) {
        self.roots = roots
        self.includeHidden = includeHidden
        self.maxDepth = maxDepth
        self.readSpotlightMetadata = readSpotlightMetadata
    }

    public static func defaultRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        ["Desktop", "Downloads", "Documents"].map { home.appending(path: $0, directoryHint: .isDirectory) }
    }
}

public struct KindTotal: Sendable, Equatable {
    public var count = 0
    public var bytes: Int64 = 0
}

public struct ScanReport: Sendable {
    public let records: [FileRecord]
    public let skipped: [URL]
    public let duration: TimeInterval
    public let finishedAt: Date

    public var totalBytes: Int64 { records.reduce(0) { $0 + $1.bytes } }

    /// O mesmo relatório sem os itens que já saíram do lugar.
    public func removing(_ urls: Set<URL>) -> ScanReport {
        ScanReport(records: records.filter { !urls.contains($0.url) },
                   skipped: skipped, duration: duration, finishedAt: finishedAt)
    }

    public var byKind: [FileKind: KindTotal] {
        records.reduce(into: [:]) { acc, r in
            acc[r.kind, default: KindTotal()].count += 1
            acc[r.kind, default: KindTotal()].bytes += r.bytes
        }
    }
}

public enum Scanner {
    /// Pastas que nunca percorremos: ler arquivos do iCloud pode disparar downloads,
    /// e dados de apps em sandbox ficam atrás do TCC.
    static let skippedDirectoryNames: Set<String> = [
        "Mobile Documents", "CloudStorage", "Containers", "Group Containers",
        ".Trash", "node_modules", ".git",
    ]

    /// `SF_DATALESS`: arquivo do iCloud/File Provider sem conteúdo local.
    private static let dataless: UInt32 = 0x4000_0000

    public static func scan(
        _ options: ScanOptions,
        progress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> ScanReport {
        try await Task.detached(priority: .utility) {
            try scanSync(options, progress: progress)
        }.value
    }

    static func scanSync(
        _ options: ScanOptions,
        progress: (@Sendable (Int) -> Void)?
    ) throws -> ScanReport {
        let start = Date()
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isRegularFileKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .creationDateKey, .contentModificationDateKey, .contentTypeKey,
        ]
        var records: [FileRecord] = []
        var skipped: [URL] = []

        for root in options.roots {
            var options_: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
            if !options.includeHidden { options_.insert(.skipsHiddenFiles) }

            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: options_,
                errorHandler: { url, _ in skipped.append(url); return true }
            ) else {
                skipped.append(root)
                continue
            }

            while let url = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                    skipped.append(url)
                    continue
                }
                if values.isSymbolicLink == true { continue }

                let isDir = values.isDirectory == true
                if isDir && values.isPackage != true {
                    if skippedDirectoryNames.contains(url.lastPathComponent) {
                        enumerator.skipDescendants()
                    } else if let max = options.maxDepth, enumerator.level >= max {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if isDataless(url) {
                    skipped.append(url)
                    continue
                }

                let bytes = isDir
                    ? directorySize(url)
                    : Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)

                let meta: (lastUsed: Date?, isScreenshot: Bool) =
                    options.readSpotlightMetadata ? spotlightMetadata(url) : (nil, false)
                records.append(FileRecord(
                    url: url,
                    bytes: bytes,
                    created: values.creationDate,
                    modified: values.contentModificationDate,
                    lastUsed: meta.lastUsed,
                    kind: FileKind.classify(type: values.contentType, isScreenshot: meta.isScreenshot)
                ))
                if records.count % 250 == 0 { progress?(records.count) }
            }
        }
        progress?(records.count)
        return ScanReport(
            records: records.sorted { $0.bytes > $1.bytes },
            skipped: skipped,
            duration: Date().timeIntervalSince(start),
            finishedAt: Date()
        )
    }

    static func isDataless(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return st.st_flags & dataless != 0
    }

    /// Tamanho de um pacote (.app, .photoslibrary…), que contamos como um item só.
    static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        while let child = e.nextObject() as? URL {
            let v = try? child.resourceValues(forKeys: Set(keys))
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func spotlightMetadata(_ url: URL) -> (lastUsed: Date?, isScreenshot: Bool) {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return (nil, false) }
        let lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        let isScreenshot = (MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool) ?? false
        return (lastUsed, isScreenshot)
    }
}
