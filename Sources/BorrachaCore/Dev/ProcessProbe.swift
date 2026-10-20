import Foundation

/// Servidores de dev, servidores MCP, LLMs locais e simuladores que ficaram
/// rodando e ocupando memória. Só processos do próprio usuário.
enum ProcessProbe {
    struct PSLine: Equatable, Sendable {
        var pid: Int32
        var ppid: Int32
        var rssBytes: Int64
        var elapsed: TimeInterval
        var args: String
    }

    static let minimumRSS: Int64 = 30_000_000

    /// `ps -xo pid=,ppid=,rss=,etime=,args=`
    static func parsePS(_ text: String) -> [PSLine] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]), let ppid = Int32(parts[1]),
                  let rss = Int64(parts[2]) else { return nil }
            return PSLine(pid: pid, ppid: ppid, rssBytes: rss * 1024,
                          elapsed: parseElapsed(String(parts[3])), args: String(parts[4]))
        }
    }

    /// `[[dd-]hh:]mm:ss`
    static func parseElapsed(_ text: String) -> TimeInterval {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") {
            days = Double(rest[..<dash]) ?? 0
            rest = rest[rest.index(after: dash)...]
        }
        let units = rest.split(separator: ":").compactMap { Double($0) }
        let seconds = units.reversed().enumerated().reduce(0.0) { acc, pair in
            acc + pair.element * pow(60, Double(pair.offset))
        }
        return days * 86_400 + seconds
    }

    /// `lsof -nP -iTCP -sTCP:LISTEN -Fpn` → portas por pid.
    static func parseListeningPorts(_ text: String) -> [Int32: [Int]] {
        var result: [Int32: [Int]] = [:]
        var pid: Int32?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("p") {
                pid = Int32(line.dropFirst())
            } else if line.hasPrefix("n"), let pid,
                      let port = line.split(separator: ":").last.flatMap({ Int($0) }) {
                if !(result[pid]?.contains(port) ?? false) { result[pid, default: []].append(port) }
            }
        }
        return result
    }

    /// Nome amigável do que o processo é, ou nil se não interessa.
    static func classify(_ args: String, hasPort: Bool) -> String? {
        let a = args.lowercased()
        let rules: [(String, [String])] = [
            (String(localized: "Simulador iOS"), ["simulator.app/contents/macos/simulator"]),
            (String(localized: "Servidor MCP"), ["@modelcontextprotocol", "mcp-server", "-mcp ", "/mcp/", "mcp_server", "server-mcp"]),
            (String(localized: "LLM local"), ["llama-server", "ollama runner", "ollama serve", "mlx_lm.server", "lm studio"]),
            ("Next.js dev", ["next-server", "next dev"]),
            ("Vite", ["/vite", "vite dev"]),
            ("Expo / Metro", ["expo start", "metro"]),
            ("Storybook", ["storybook"]),
            ("Webpack", ["webpack"]),
            ("Gradle daemon", ["gradledaemon"]),
            (String(localized: "Servidor Python"), ["uvicorn", "gunicorn", "flask run", "manage.py runserver", "jupyter", "gradio"]),
            (String(localized: "Servidor Ruby"), ["rails server", "puma"]),
            ("Docker (VM)", ["com.docker.virtualization"]),
        ]
        for (label, needles) in rules where needles.contains(where: a.contains) {
            return label
        }
        // Subcomando "mcp" (ex.: "codex mcp", "maestro … mcp --working-dir").
        if a.hasSuffix(" mcp") || a.contains(" mcp ") { return String(localized: "Servidor MCP") }
        if hasPort {
            let exe = URL(filePath: String(args.split(separator: " ").first ?? "")).lastPathComponent
            if ["node", "bun", "deno"].contains(exe) { return String(localized: "Servidor \(exe.capitalized)") }
            if a.contains("/users/") { return String(localized: "Servidor local") }
        }
        return nil
    }

    /// Nome legível de quem iniciou o processo (ex.: "Cursor", "Claude").
    static func appName(_ args: String) -> String {
        if let range = args.range(of: ".app/") {
            return URL(filePath: String(args[..<range.lowerBound])).lastPathComponent
        }
        return URL(filePath: String(args.split(separator: " ").first ?? "")).lastPathComponent
    }

    /// O script mais revelador (ex.: "vite", "server.js"); senão, o nome do executável.
    static func shortCommand(_ args: String) -> String {
        let tokens = args.split(separator: " ").map(String.init)
        let executable = URL(filePath: tokens.first ?? args).lastPathComponent
        let scriptExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "py", "rb"]
        let candidates = tokens.indices.dropFirst().filter { i in
            !["-classpath", "-cp"].contains(tokens[i - 1]) && !tokens[i].contains("*")
        }.map { tokens[$0] }
        // Java: a classe principal (ex.: maestro.cli.AppKt → maestro).
        if executable == "java", let main = candidates.first(where: {
            !$0.hasPrefix("-") && !$0.contains("/") && $0.split(separator: ".").count > 1
        }) {
            return String(main.split(separator: ".")[0])
        }
        let script = candidates.first { token in
            guard !token.hasPrefix("-"), token.contains("/") || token.contains(".") else { return false }
            let url = URL(filePath: token)
            return token.contains("/") && !url.lastPathComponent.isEmpty
                || scriptExtensions.contains(url.pathExtension)
        }
        guard let script else { return executable }
        let name = URL(filePath: script).lastPathComponent
        // index.js/main.py dizem pouco: usa a pasta do pacote (ex.: server-fs).
        if ["index.js", "index.mjs", "main.js", "main.py", "cli.js", "server.js"].contains(name) {
            let parts = URL(filePath: script).deletingLastPathComponent().pathComponents
                .filter { !["dist", "build", "lib", "bin", "src", "/"].contains($0) }
            if let package = parts.last { return package }
        }
        return name
    }

    static func build(ps: [PSLine], ports: [Int32: [Int]], ownPID: Int32) -> [DevItem] {
        let byPID = Dictionary(ps.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return ps.compactMap { p in
            guard p.pid != ownPID, !p.args.contains("Borracha.app") else { return nil }
            let listening = ports[p.pid] ?? []
            guard let label = classify(p.args, hasPort: !listening.isEmpty),
                  p.rssBytes >= minimumRSS || !listening.isEmpty else { return nil }

            var parts: [String] = []
            if !listening.isEmpty {
                let list = listening.sorted().map(String.init).joined(separator: ", ")
                parts.append(listening.count == 1 ? String(localized: "porta \(list)") : String(localized: "portas \(list)"))
            }
            parts.append(String(localized: "rodando há \(humanElapsed(p.elapsed))"))
            if let parent = byPID[p.ppid] { parts.append(String(localized: "iniciado por \(appName(parent.args))")) }

            let fromAI = byPID[p.ppid].map { ["claude", "cursor", "codex", "windsurf", "code"]
                .contains(where: appName($0.args).lowercased().contains) } ?? false
            return DevItem(
                id: "proc:\(p.pid)", category: .processes,
                title: "\(label) · \(shortCommand(p.args))",
                detail: parts.joined(separator: " · "),
                memoryBytes: p.rssBytes,
                lastActivity: Date(timeIntervalSinceNow: -p.elapsed),
                safety: .review,
                reason: fromAI
                    ? String(localized: "Iniciado por um app de IA ou editor aberto; encerrar pode quebrar a sessão dele.")
                    : String(localized: "Encerrar libera a memória; ele volta quando você rodar de novo."),
                action: .terminate(pid: p.pid)
            )
        }
        .sorted { ($0.memoryBytes ?? 0) > ($1.memoryBytes ?? 0) }
    }

    static func humanElapsed(_ t: TimeInterval) -> String {
        switch t {
        case ..<3600: "\(Int(t / 60)) min"
        case ..<86_400: "\(Int(t / 3600)) h"
        default: "\(Int(t / 86_400)) d"
        }
    }

    static func scan() async -> ProbeResult {
        guard let ps = try? await Shell.run(URL(filePath: "/bin/ps"), ["-xo", "pid=,ppid=,rss=,etime=,args="]),
              ps.ok else { return ProbeResult(notes: [String(localized: "Não foi possível listar os processos.")]) }
        let lsof = try? await Shell.run(URL(filePath: "/usr/sbin/lsof"), ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"])
        return ProbeResult(items: build(
            ps: parsePS(ps.stdout),
            ports: parseListeningPorts(lsof?.stdout ?? ""),
            ownPID: getpid()
        ))
    }
}
