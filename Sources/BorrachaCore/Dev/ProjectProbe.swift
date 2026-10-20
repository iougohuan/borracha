import Foundation

/// Procura pastas recriáveis dentro de projetos (node_modules, .venv, target…)
/// e, de quebra, os repositórios git que o `WorktreeProbe` vai examinar.
enum ProjectProbe {
    struct Rule: Sendable {
        let category: DevCategory
        let label: @Sendable () -> String
        /// Arquivos que precisam existir na pasta-pai (projeto).
        var parentMarkers: [String] = []
        /// Arquivo que precisa existir dentro da própria pasta.
        var innerMarker: String?
    }

    static let rules: [String: Rule] = [
        "node_modules": Rule(category: .dependencies, label: { "node_modules" }, parentMarkers: ["package.json"]),
        ".venv": Rule(category: .dependencies, label: { String(localized: "Ambiente Python") }, innerMarker: "pyvenv.cfg"),
        "venv": Rule(category: .dependencies, label: { String(localized: "Ambiente Python") }, innerMarker: "pyvenv.cfg"),
        "Pods": Rule(category: .dependencies, label: { "CocoaPods" }, parentMarkers: ["Podfile"]),
        "target": Rule(category: .buildOutputs, label: { String(localized: "Build Rust") }, parentMarkers: ["Cargo.toml"]),
        ".build": Rule(category: .buildOutputs, label: { String(localized: "Build SwiftPM") }, parentMarkers: ["Package.swift"]),
        ".next": Rule(category: .buildOutputs, label: { String(localized: "Build Next.js") }, parentMarkers: ["package.json"]),
        ".nuxt": Rule(category: .buildOutputs, label: { String(localized: "Build Nuxt") }, parentMarkers: ["package.json"]),
        ".turbo": Rule(category: .buildOutputs, label: { String(localized: "Cache Turborepo") }, parentMarkers: ["package.json"]),
        ".svelte-kit": Rule(category: .buildOutputs, label: { String(localized: "Build SvelteKit") }, parentMarkers: ["package.json"]),
        ".parcel-cache": Rule(category: .buildOutputs, label: { String(localized: "Cache Parcel") }, parentMarkers: ["package.json"]),
        "build": Rule(category: .buildOutputs, label: { String(localized: "Build Gradle") },
                      parentMarkers: ["build.gradle", "build.gradle.kts"]),
        ".gradle": Rule(category: .buildOutputs, label: { String(localized: "Cache Gradle do projeto") },
                        parentMarkers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
    ]

    /// Pastas da home que não são lugar de projeto.
    static let skippedHomeFolders: Set<String> = [
        "Library", "Applications", "Movies", "Music", "Pictures", "Public",
    ]

    static let staleDays = 30

    struct Found: Sendable {
        var items: [DevItem] = []
        var repos: [URL] = []
    }

    static func scan(home: URL, maxDepth: Int = 6, now: Date = .now) -> Found {
        var hits: [(url: URL, rule: Rule)] = []
        var repos: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let e = FileManager.default.enumerator(
            at: home, includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants], errorHandler: { _, _ in true }
        ) else { return Found() }

        while let url = e.nextObject() as? URL {
            let v = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            guard v?.isDirectory == true, v?.isSymbolicLink != true else {
                // Um `.git` arquivo marca um worktree ligado: quem lista é o repo principal.
                continue
            }
            if e.level == 1 && (skippedHomeFolders.contains(name) || name.hasPrefix(".")) {
                e.skipDescendants()
                continue
            }
            if name == ".git" {
                repos.append(url.deletingLastPathComponent())
                e.skipDescendants()
                continue
            }
            if let rule = rules[name], matches(rule, dir: url) {
                hits.append((url, rule))
                e.skipDescendants()
                continue
            }
            if name.hasPrefix(".") || e.level >= maxDepth {
                e.skipDescendants()
            }
        }

        let items = hits.map { hit in
            let project = hit.url.deletingLastPathComponent()
            let activity = lastActivity(project: project, home: home)
            let days = DevFormat.daysAgo(activity, now: now)
            let stale = (days ?? 0) > staleDays
            return DevItem(
                id: "proj:\(hit.url.path)",
                category: hit.rule.category,
                title: "\(project.lastPathComponent) · \(hit.rule.label())",
                detail: DevFormat.tilde(hit.url, home: home),
                path: hit.url,
                bytes: Scanner.directorySize(hit.url),
                lastActivity: activity,
                safety: stale ? .safe : .review,
                reason: stale
                    ? String(localized: "Projeto parado há \(days ?? 0) dias; é recriado ao instalar ou compilar de novo.")
                    : String(localized: "Projeto em uso; apagar obriga a reinstalar ou recompilar."),
                action: .trash(hit.url)
            )
        }
        return Found(items: items, repos: repos)
    }

    static func matches(_ rule: Rule, dir: URL) -> Bool {
        let fm = FileManager.default
        if let inner = rule.innerMarker, !fm.fileExists(atPath: dir.appending(path: inner).path) {
            return false
        }
        if !rule.parentMarkers.isEmpty {
            let parent = dir.deletingLastPathComponent()
            return rule.parentMarkers.contains { fm.fileExists(atPath: parent.appending(path: $0).path) }
        }
        return true
    }

    /// Última mexida no projeto: arquivos de manifesto, lockfiles e o índice do git
    /// (que muda a cada commit, checkout ou add), subindo até 4 níveis atrás do repo.
    static func lastActivity(project: URL, home: URL) -> Date? {
        let files = [
            "", "package.json", "package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lockb",
            "Cargo.toml", "Package.swift", "Podfile", "pyproject.toml", "requirements.txt",
            "build.gradle", "build.gradle.kts",
        ]
        var dates = files.compactMap { DevFormat.modificationDate(project.appending(path: $0)) }
        var dir = project
        for _ in 0..<5 {
            for f in [".git/index", ".git/HEAD"] {
                if let d = DevFormat.modificationDate(dir.appending(path: f)) { dates.append(d) }
            }
            dir = dir.deletingLastPathComponent()
            if dir.path.count <= home.path.count { break }
        }
        return dates.max()
    }
}
