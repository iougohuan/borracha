import Foundation
import PDFKit

/// Um trecho curto do conteúdo de um arquivo, lido no próprio Mac. Não é guardado em disco
/// (o OCR de imagens tem cache próprio) e não vai para IA na nuvem.
public struct ContentSnippet: Sendable, Equatable {
    public enum Source: String, Sendable { case pdf, text, image }
    public let text: String
    public let source: Source
}

public struct ContentReader: Sendable {
    public static let maxCharacters = 2_000
    public let recognizer: any TextRecognizer

    public init(recognizer: any TextRecognizer = VisionTextRecognizer()) {
        self.recognizer = recognizer
    }

    private static let textExtensions: Set<String> = ["txt", "md", "markdown", "csv", "tsv", "json", "log", "rtf", "xml", "html"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp"]

    /// Dá para tirar texto deste arquivo (PDF, texto simples ou imagem)?
    public static func canRead(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "pdf" || textExtensions.contains(ext) || imageExtensions.contains(ext)
    }

    public func read(_ record: FileRecord) -> ContentSnippet? {
        let ext = record.url.pathExtension.lowercased()
        let text: String?
        let source: ContentSnippet.Source
        if ext == "pdf" {
            text = Self.pdfText(record.url); source = .pdf
        } else if Self.textExtensions.contains(ext) {
            text = Self.plainText(record.url); source = .text
        } else if Self.imageExtensions.contains(ext) {
            text = (try? recognizer.recognize(record.url))?.text; source = .image
        } else {
            return nil
        }
        guard let text else { return nil }
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return ContentSnippet(text: String(clean.prefix(Self.maxCharacters)), source: source)
    }

    /// As três primeiras páginas bastam para saber o que é o documento.
    static func pdfText(_ url: URL) -> String? {
        guard let document = PDFDocument(url: url) else { return nil }
        var text = ""
        for index in 0..<min(document.pageCount, 3) {
            text += (document.page(at: index)?.string ?? "") + "\n"
            if text.count >= maxCharacters { break }
        }
        return text
    }

    static func plainText(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8_192) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
