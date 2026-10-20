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

    /// Os literais de `String(localized: "…")`, com cada interpolação (e as aspas dentro dela) trocada por `%@`.
    static func localizedLiterals(in text: String) -> [String] {
        var result: [String] = []
        let chars = Array(text)
        let marker = Array("String(localized: \"")
        var i = 0
        while i + marker.count < chars.count {
            guard Array(chars[i..<(i + marker.count)]) == marker else { i += 1; continue }
            var j = i + marker.count
            var out = ""
            var closed = false
            while j < chars.count {
                let c = chars[j]
                if c == "\\", j + 1 < chars.count {
                    if chars[j + 1] == "(" {
                        var depth = 1
                        j += 2
                        while j < chars.count, depth > 0 {
                            if chars[j] == "\"" { // string dentro da interpolação
                                j += 1
                                while j < chars.count, chars[j] != "\"" { if chars[j] == "\\" { j += 1 }; j += 1 }
                            } else if chars[j] == "(" { depth += 1 } else if chars[j] == ")" { depth -= 1 }
                            j += 1
                        }
                        out += "%@"
                        continue
                    }
                    out += chars[j + 1] == "n" ? "\n" : String(chars[j + 1])
                    j += 2
                    continue
                }
                if c == "\"" { closed = true; break }
                out.append(c)
                j += 1
            }
            if closed { result.append(out) }
            i = j
        }
        return result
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
        let enumerator = try #require(FileManager.default.enumerator(at: root.appending(path: "Sources"), includingPropertiesForKeys: nil))
        var missing: [String] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for raw in Self.localizedLiterals(in: text) {
                let hit = regexes.contains { _, regex in
                    regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) != nil
                }
                if !hit { missing.append("\(file.lastPathComponent): \(raw)") }
            }
        }
        #expect(missing.isEmpty, "String(localized:) sem entrada no catálogo: \(missing)")
    }
}
