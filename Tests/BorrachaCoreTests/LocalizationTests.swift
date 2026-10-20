import Foundation
import Testing

/// Confere o catálogo de traduções (`Resources/Localizable.xcstrings`): português é a chave, inglês é a tradução.
@Suite struct LocalizationTests {
    private var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func catalog() throws -> [String: String] {
        let data = try Data(contentsOf: root.appending(path: "Resources/Localizable.xcstrings"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["sourceLanguage"] as? String == "pt-BR")
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        var english: [String: String] = [:]
        for (key, entry) in strings {
            let unit = ((entry["localizations"] as? [String: Any])?["en"] as? [String: Any])?["stringUnit"] as? [String: Any]
            #expect(unit?["state"] as? String == "translated", "sem tradução em inglês: \(key)")
            english[key] = unit?["value"] as? String ?? ""
        }
        return english
    }

    /// `%@`, `%lld`, `%lf` (ignora `%%`), sem a posição, para comparar a chave com a tradução.
    private func specifiers(_ text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(lld|lf|@|d|f|ld|u)"#)
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).map { String(text[Range($0.range(at: 1), in: text)!]) }.sorted()
    }

    @Test func everyEntryHasAnEnglishTranslationWithTheSamePlaceholders() throws {
        let entries = try catalog()
        #expect(entries.count > 100)
        for (key, value) in entries {
            #expect(!value.isEmpty, "tradução vazia: \(key)")
            #expect(specifiers(key) == specifiers(value), "especificadores diferentes: \(key) → \(value)")
        }
    }

    @Test func localizedStringsUsedInCodeExistInTheCatalog() throws {
        let keys = Set(try catalog().keys)
        let regexes = keys.map { key -> (String, NSRegularExpression) in
            var escaped = NSRegularExpression.escapedPattern(for: key)
            escaped = escaped.replacingOccurrences(of: "%lld", with: "%(?:@|lld|lf)")
                .replacingOccurrences(of: "%@", with: "%(?:@|lld|lf)")
                .replacingOccurrences(of: "%lf", with: "%(?:@|lld|lf)")
            return (key, try! NSRegularExpression(pattern: "^" + escaped + "$"))
        }
        let literal = try! NSRegularExpression(pattern: #"String\(localized:\s*"((?:[^"\\]|\\.)*)""#)
        let enumerator = try #require(FileManager.default.enumerator(at: root.appending(path: "Sources"), includingPropertiesForKeys: nil))
        var missing: [String] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                var raw = String(text[Range(match.range(at: 1), in: text)!])
                // interpolação `\(...)` (com parênteses aninhados) vira um marcador
                while let start = raw.range(of: "\\(") {
                    var depth = 1, index = start.upperBound
                    while index < raw.endIndex, depth > 0 {
                        if raw[index] == "(" { depth += 1 } else if raw[index] == ")" { depth -= 1 }
                        index = raw.index(after: index)
                    }
                    raw.replaceSubrange(start.lowerBound..<index, with: "%@")
                }
                raw = raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
                let hit = regexes.contains { _, regex in
                    regex.firstMatch(in: raw.replacingOccurrences(of: "%@", with: "%@"), range: NSRange(raw.startIndex..., in: raw)) != nil
                }
                if !hit { missing.append("\(file.lastPathComponent): \(raw)") }
            }
        }
        #expect(missing.isEmpty, "String(localized:) sem entrada no catálogo: \(missing)")
    }
}
