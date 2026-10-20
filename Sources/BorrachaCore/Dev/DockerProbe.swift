import Foundation

/// O que o `docker system df` diz que dá para recuperar.
enum DockerProbe {
    struct Usage: Equatable, Sendable {
        var type: String
        var total: Int
        var active: Int
        var reclaimable: Int64
    }

    /// Linhas de `docker system df --format '{{json .}}'`.
    static func parse(_ text: String) -> [Usage] {
        text.split(separator: "\n").compactMap { line in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["Type"] as? String else { return nil }
            return Usage(
                type: type,
                total: Int("\(obj["TotalCount"] ?? 0)") ?? 0,
                active: Int("\(obj["Active"] ?? 0)") ?? 0,
                reclaimable: parseSize("\(obj["Reclaimable"] ?? "0B")")
            )
        }
    }

    /// "2.1GB (50%)", "512.3MB", "1.2kB", "0B": unidades decimais, como o Docker usa.
    static func parseSize(_ text: String) -> Int64 {
        let token = text.split(separator: " ").first.map(String.init) ?? text
        let digits = token.prefix { $0.isNumber || $0 == "." }
        let unit = token.dropFirst(digits.count).uppercased()
        guard let value = Double(digits) else { return 0 }
        let factor: Double = switch unit {
        case "KB": 1e3
        case "MB": 1e6
        case "GB": 1e9
        case "TB": 1e12
        default: 1
        }
        return Int64(value * factor)
    }

    static func scan() async -> ProbeResult {
        guard let docker = Shell.which("docker") else { return ProbeResult() }
        guard let df = try? await Shell.run(docker, ["system", "df", "--format", "{{json .}}"], timeout: 15),
              df.ok else {
            return ProbeResult(notes: [String(localized: "Docker está instalado mas parado. Abra o Docker para ver o que dá para limpar.")])
        }
        let items: [DevItem] = parse(df.stdout).compactMap { u in
            guard u.reclaimable > 0 else { return nil }
            let (title, args, safety, reason): (String, [String], DevSafety, String) = switch u.type {
            case "Images":
                (String(localized: "Imagens sem uso"), ["image", "prune", "-a", "-f"], .review,
                 String(localized: "\(u.total - u.active) de \(u.total) imagens sem container; são baixadas de novo se precisar."))
            case "Containers":
                (String(localized: "Containers parados"), ["container", "prune", "-f"], .review,
                 String(localized: "Containers parados perdem o que não está em volume."))
            case "Local Volumes":
                (String(localized: "Volumes sem container"), ["volume", "prune", "-f"], .review,
                 String(localized: "Cuidado: volumes guardam dados, como bancos de dados locais."))
            case "Build Cache":
                (String(localized: "Cache de build"), ["builder", "prune", "-f"], .safe,
                 String(localized: "Recriado no próximo docker build."))
            default:
                (u.type, [], .review, "")
            }
            guard !args.isEmpty else { return nil }
            return DevItem(
                id: "docker:\(u.type)", category: .docker, title: title, detail: "docker \(args.joined(separator: " "))",
                bytes: u.reclaimable, safety: safety, reason: reason,
                action: .command(tool: "docker", arguments: args)
            )
        }
        var result = ProbeResult(items: items)
        if !items.isEmpty {
            result.notes.append(String(localized: "O disco virtual do Docker só encolhe depois que o próprio Docker compacta a imagem."))
        }
        return result
    }
}

/// Caches globais de gerenciadores de pacote e de apps de desenvolvimento/IA.
/// Nunca inclui histórico, sessões ou configurações (ex.: nada em ~/.claude).
enum ToolCachesProbe {
    struct Entry: Sendable {
        let path: String
        let title: String
        var safety: DevSafety = .safe
        var reason = String(localized: "Cache recriado automaticamente quando a ferramenta precisa.")
    }

    static var closeAppFirst: String { String(localized: "Cache interno do app. Feche o app antes de limpar.") }

    static var entries: [Entry] {
        [
        Entry(path: ".npm/_cacache", title: "npm"),
        Entry(path: "Library/Caches/Yarn", title: "Yarn"),
        Entry(path: ".yarn/berry/cache", title: "Yarn Berry"),
        Entry(path: "Library/pnpm/store", title: "pnpm store", safety: .review,
              reason: String(localized: "Os node_modules continuam funcionando, mas o próximo install baixa tudo de novo.")),
        Entry(path: ".bun/install/cache", title: "Bun"),
        Entry(path: "Library/Caches/pip", title: "pip"),
        Entry(path: "Library/Caches/Homebrew", title: "Homebrew"),
        Entry(path: "Library/Caches/CocoaPods", title: "CocoaPods"),
        Entry(path: "Library/Caches/org.swift.swiftpm", title: "SwiftPM"),
        Entry(path: ".cargo/registry/cache", title: "Cargo"),
        Entry(path: ".gradle/caches", title: "Gradle", safety: .review,
              reason: String(localized: "O próximo build Android baixa as dependências de novo.")),
        Entry(path: "Library/Caches/ms-playwright", title: String(localized: "Playwright (navegadores)"), safety: .review,
              reason: String(localized: "Os testes do Playwright precisam reinstalar os navegadores.")),
        Entry(path: "Library/Caches/node-gyp", title: "node-gyp"),
        Entry(path: "Library/Application Support/Cursor/Cache", title: "Cursor · cache", safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Cursor/CachedData", title: String(localized: "Cursor · dados em cache"), safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Cursor/CachedExtensionVSIXs", title: String(localized: "Cursor · downloads de extensões")),
        Entry(path: "Library/Application Support/Code/Cache", title: "VS Code · cache", safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Code/CachedData", title: String(localized: "VS Code · dados em cache"), safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Code/CachedExtensionVSIXs", title: String(localized: "VS Code · downloads de extensões")),
        Entry(path: "Library/Application Support/Windsurf/Cache", title: "Windsurf · cache", safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Claude/Cache", title: "Claude (app) · cache", safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Application Support/Claude/Code Cache", title: String(localized: "Claude (app) · cache de código"), safety: .review, reason: closeAppFirst),
        Entry(path: "Library/Caches/com.openai.chat", title: "ChatGPT · cache", safety: .review, reason: closeAppFirst),
        ]
    }

    static let minimumBytes: Int64 = 5_000_000

    static func scan(home: URL) -> ProbeResult {
        let items: [DevItem] = entries.compactMap { e in
            let url = home.appending(path: e.path, directoryHint: .isDirectory)
            let bytes = Scanner.directorySize(url)
            guard bytes >= minimumBytes else { return nil }
            return DevItem(
                id: "cache:\(url.path)", category: .toolCaches, title: e.title,
                detail: DevFormat.tilde(url, home: home), path: url, bytes: bytes,
                lastActivity: DevFormat.modificationDate(url),
                safety: e.safety, reason: e.reason, action: .trash(url)
            )
        }
        return ProbeResult(items: items)
    }
}
