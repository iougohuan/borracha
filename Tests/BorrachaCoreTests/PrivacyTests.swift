import Foundation
import Testing

/// Garantias de privacidade lidas direto do código-fonte: o app não fala com a internet.
@Suite struct PrivacyTests {
    private var sources: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources")
    }

    private func swiftFiles() throws -> [URL] {
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    @Test func onlyLocalhostIsEverContacted() throws {
        var offenders: [String] = []
        for file in try swiftFiles() {
            for (number, line) in try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let text = line.trimmingCharacters(in: .whitespaces)
                guard !text.hasPrefix("//"), text.contains("http://") || text.contains("https://") else { continue }
                let allowed = text.contains("http://127.0.0.1:")
                    // Comando de instalação do Claude Code exibido num cartão para a pessoa copiar; o app não o executa.
                    || (file.lastPathComponent == "AssistantView.swift" && text.contains("https://claude.ai/install.sh"))
                if !allowed { offenders.append("\(file.lastPathComponent):\(number + 1): \(text)") }
            }
        }
        #expect(offenders.isEmpty, "endereços de rede fora de 127.0.0.1: \(offenders)")
    }

    @Test func networkAPIsStayInTheLocalAIFiles() throws {
        let allowed: Set<String> = ["LocalAIDetector.swift", "LocalSession.swift"]
        for file in try swiftFiles() where !allowed.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for api in ["URLSession", "URLRequest", "NWConnection", "WKWebView"] {
                #expect(!text.contains(api), "\(file.lastPathComponent) usa \(api): rede só na IA local")
            }
        }
    }
}
