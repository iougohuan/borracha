import Foundation

/// Mantém o índice em dia: lê só o que é novo ou mudou, e tira o que sumiu.
public struct SearchIndexer: Sendable {
    public struct Result: Sendable, Equatable {
        public var indexed = 0
        public var withContent = 0
        public var removed = 0
    }

    public let index: SearchIndex
    public let reader: ContentReader
    /// Máximo de arquivos com leitura de conteúdo por rodada (OCR e PDF são lentos). O resto entra só com o nome.
    public let contentBudget: Int

    public init(index: SearchIndex, reader: ContentReader = ContentReader(), contentBudget: Int = 400) {
        self.index = index
        self.reader = reader
        self.contentBudget = contentBudget
    }

    /// Tipos cujo texto vale a leitura. Fotos soltas ficam só com o nome: OCR de todas é lento e raramente útil.
    static func readsContent(_ record: FileRecord) -> Bool {
        guard ContentReader.canRead(record.url) else { return false }
        switch record.kind {
        case .document, .screenshot, .other: return true
        default: return false
        }
    }

    public func run(records: [FileRecord], roots: [URL],
                    home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Result {
        let index = index, reader = reader, budget = contentBudget
        return try await Task.detached(priority: .utility) {
            var result = Result()
            let pending = records
                .filter { index.needsUpdate(path: $0.url.path, modified: $0.modified) }
                .sorted { ($0.lastTouched ?? .distantPast) > ($1.lastTouched ?? .distantPast) }
            var reads = 0
            for (i, record) in pending.enumerated() {
                try Task.checkCancellation()
                var content: String?
                if reads < budget, Self.readsContent(record), record.bytes < 80_000_000 {
                    content = reader.read(record)?.text
                    reads += 1
                }
                let name = record.url.lastPathComponent
                let label = ContentClassifier.classify(name: name, snippet: content)
                // Documentos pessoais e financeiros: o índice guarda o nome e o tema, nunca o texto.
                if label?.isSensitive == true { content = nil }
                let text = [name, label?.category.rawValue, content.map { String($0.prefix(400)) }]
                    .compactMap { $0 }.joined(separator: ". ")
                try index.upsert(IndexedDocument(
                    path: record.url.path, name: name,
                    folder: DevFormat.tilde(record.url.deletingLastPathComponent(), home: home),
                    ext: record.url.pathExtension.lowercased(), kind: record.kind, bytes: record.bytes,
                    modified: record.modified, label: label?.category.rawValue, content: content,
                    vector: LocalEmbedder.vector(for: text)))
                result.indexed += 1
                if content != nil { result.withContent += 1 }
                if i % 25 == 0 { progress?(i + 1, pending.count) }
            }
            result.removed = try index.prune(keeping: Set(records.map(\.url.path)), under: roots.map(\.path))
            progress?(pending.count, pending.count)
            return result
        }.value
    }
}
