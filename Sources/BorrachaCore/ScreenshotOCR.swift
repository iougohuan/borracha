import Foundation
import Vision

/// Texto reconhecido em um print. As linhas vêm na ordem de leitura do Vision
/// (de cima para baixo).
public struct OCRResult: Codable, Sendable, Equatable {
    public let lines: [String]

    public init(lines: [String]) {
        self.lines = lines
    }

    public var text: String { lines.joined(separator: "\n") }
}

/// Algo que lê texto de uma imagem. Existe para os testes trocarem o Vision por um falso.
public protocol TextRecognizer: Sendable {
    func recognize(_ url: URL) throws -> OCRResult
}

/// OCR local com Apple Vision. O conteúdo da imagem nunca sai do Mac.
public struct VisionTextRecognizer: TextRecognizer {
    public var languages = ["pt-BR", "en-US"]

    public init() {}

    public func recognize(_ url: URL) throws -> OCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true

        try VNImageRequestHandler(url: url).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return OCRResult(lines: lines)
    }
}

/// Cache do OCR em `~/Library/Application Support/Borracha/ocr-cache.json`,
/// chaveado por caminho + data de modificação: se o arquivo mudar, lê de novo.
public actor OCRCache {
    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "ocr-cache.json")
    }

    private let fileURL: URL
    private var store: [String: OCRResult]?
    private var dirty = false

    public init(fileURL: URL = OCRCache.defaultURL) {
        self.fileURL = fileURL
    }

    static func key(for url: URL, modified: Date?) -> String {
        "\(url.standardizedFileURL.path)|\(Int64((modified ?? .distantPast).timeIntervalSince1970))"
    }

    public func result(for url: URL, modified: Date?) -> OCRResult? {
        load()[Self.key(for: url, modified: modified)]
    }

    public func store(_ result: OCRResult, for url: URL, modified: Date?) {
        var all = load()
        all[Self.key(for: url, modified: modified)] = result
        store = all
        dirty = true
    }

    /// Grava em disco o que mudou desde a última vez.
    public func flush() throws {
        guard dirty, let store else { return }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(store).write(to: fileURL, options: .atomic)
        dirty = false
    }

    private func load() -> [String: OCRResult] {
        if let store { return store }
        let loaded = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([String: OCRResult].self, from: $0) } ?? [:]
        store = loaded
        return loaded
    }
}

/// Junta o reconhecedor e o cache: só roda o OCR em prints novos ou alterados.
public struct ScreenshotReader: Sendable {
    public let recognizer: any TextRecognizer
    public let cache: OCRCache

    public init(recognizer: any TextRecognizer = VisionTextRecognizer(), cache: OCRCache = OCRCache()) {
        self.recognizer = recognizer
        self.cache = cache
    }

    public func read(_ record: FileRecord) async throws -> OCRResult {
        if let cached = await cache.result(for: record.url, modified: record.modified) {
            return cached
        }
        let recognizer = recognizer
        let url = record.url
        let result = try await Task.detached(priority: .utility) {
            try recognizer.recognize(url)
        }.value
        await cache.store(result, for: record.url, modified: record.modified)
        return result
    }

    /// Lê vários prints; os que falharem ficam de fora (o print segue sem nome sugerido por OCR).
    public func read(
        _ records: [FileRecord],
        progress: (@Sendable (Int) -> Void)? = nil
    ) async -> [URL: OCRResult] {
        var results: [URL: OCRResult] = [:]
        for (i, record) in records.enumerated() {
            if Task.isCancelled { break }
            if let r = try? await read(record) { results[record.url] = r }
            progress?(i + 1)
        }
        try? await cache.flush()
        return results
    }
}
