import Foundation

/// Worktrees ligados (Claude Code, Cursor, Codex ou criados à mão) que já
/// cumpriram seu papel: branch mergeado ou parado e sem alterações pendentes.
enum WorktreeProbe {
    struct Entry: Equatable, Sendable {
        var path: URL
        var head: String = ""
        var branch: String?
        var isPrunable = false
        var isLocked = false
    }

    static let staleDays = 14

    static func parsePorcelain(_ text: String) -> [Entry] {
        var entries: [Entry] = []
        var current: Entry?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") {
                if let current { entries.append(current) }
                current = Entry(path: URL(filePath: String(line.dropFirst("worktree ".count))))
            } else if line.hasPrefix("HEAD ") {
                current?.head = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch ") {
                current?.branch = String(line.dropFirst("branch ".count))
                    .replacingOccurrences(of: "refs/heads/", with: "")
            } else if line.hasPrefix("prunable") {
                current?.isPrunable = true
            } else if line.hasPrefix("locked") {
                current?.isLocked = true
            }
        }
        if let current { entries.append(current) }
        return entries
    }

    static func tool(for path: URL) -> String? {
        let p = path.path
        if p.contains("/.claude/worktrees/") { return "Claude Code" }
        if p.contains("/.cursor/") { return "Cursor" }
        if p.contains("/.codex/") { return "Codex" }
        if p.contains("/.conductor/") { return "Conductor" }
        return nil
    }

    static func scan(repos: [URL], home: URL, now: Date = .now) async -> ProbeResult {
        guard let git = Shell.which("git") else { return ProbeResult(notes: [String(localized: "git não encontrado.")]) }
        var result = ProbeResult()
        for repo in repos {
            guard let list = try? await Shell.run(git, ["-C", repo.path, "worktree", "list", "--porcelain"]),
                  list.ok else { continue }
            let entries = parsePorcelain(list.stdout)
            guard let main = entries.first else { continue }
            let mainName = main.branch ?? "HEAD"

            // Um único `git worktree prune` limpa todos os órfãos do repositório: um item só.
            let orphans = entries.dropFirst().filter(\.isPrunable).count
            if orphans > 0 {
                result.items.append(DevItem(
                    id: "wt-prune:\(repo.path)", category: .worktrees,
                    title: "\(repo.lastPathComponent) · \(orphans == 1 ? String(localized: "1 registro órfão") : String(localized: "\(orphans) registros órfãos"))",
                    detail: String(localized: "A pasta do worktree sumiu, mas o git ainda lembra dele."),
                    safety: .safe, reason: String(localized: "Só limpa a referência; nenhum arquivo é apagado."),
                    action: .command(tool: "git", arguments: ["-C", repo.path, "worktree", "prune"])
                ))
            }
            for wt in entries.dropFirst() where !wt.isPrunable {
                if let item = await item(for: wt, repo: repo, main: main, mainName: mainName,
                                         git: git, home: home, now: now) {
                    result.items.append(item)
                }
            }
        }
        return result
    }

    static func item(for wt: Entry, repo: URL, main: Entry, mainName: String,
                     git: URL, home: URL, now: Date) async -> DevItem? {
        let repoName = repo.lastPathComponent
        let label = wt.branch ?? String(wt.head.prefix(8))
        let toolSuffix = tool(for: wt.path).map { " · \($0)" } ?? ""

        let status = try? await Shell.run(git, ["-C", wt.path.path, "status", "--porcelain"])
        let changes = status?.stdout.split(separator: "\n").count ?? 0
        let log = try? await Shell.run(git, ["-C", wt.path.path, "log", "-1", "--format=%ct"])
        let lastCommit = log.flatMap { TimeInterval($0.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .map(Date.init(timeIntervalSince1970:))
        let merged = (try? await Shell.run(
            git, ["-C", repo.path, "merge-base", "--is-ancestor", wt.head, main.head]
        ))?.ok ?? false
        let days = DevFormat.daysAgo(lastCommit, now: now) ?? 0
        // Arquivos que o git ignora e que não se recriam (ex.: .env) somem junto com o worktree.
        let loose = await WorktreeBackup.inventory(of: wt.path)

        var safety: DevSafety
        var reason: String
        var action = DevAction.removeWorktree(repo: repo, path: wt.path,
                                              ref: wt.branch ?? wt.head, isBranch: wt.branch != nil)
        if wt.isLocked {
            safety = .care
            reason = String(localized: "Worktree travado (git worktree lock).")
            action = .none
        } else if changes > 0 {
            safety = .care
            reason = changes == 1
                ? String(localized: "1 alteração não commitada. Faça commit ou descarte antes de remover.")
                : String(localized: "\(changes) alterações não commitadas. Faça commit ou descarte antes de remover.")
            action = .none
        } else if !loose.isEmpty && !loose.fitsBackup {
            safety = .care
            reason = String(localized: "Tem arquivos fora do git grandes demais para guardar (\(loose.summary)). Copie o que importa antes de remover.")
            action = .none
        } else if merged {
            safety = .safe
            reason = String(localized: "Tudo já está em \(mainName). O branch é mantido.")
        } else if days > staleDays {
            safety = .safe
            reason = String(localized: "Sem commits há \(days) dias e sem alterações pendentes. O branch é mantido.")
        } else {
            safety = .review
            reason = String(localized: "Branch ativo (último commit há \(days) dias). O branch é mantido.")
        }

        if !loose.isEmpty, action.isActionable {
            reason += String(localized: " Guarda uma cópia de \(loose.summary) e devolve no desfazer.")
        }

        return DevItem(
            id: "wt:\(wt.path.path)", category: .worktrees,
            title: "\(repoName) · \(label)\(toolSuffix)",
            detail: DevFormat.tilde(wt.path, home: home),
            path: wt.path, bytes: Scanner.directorySize(wt.path),
            lastActivity: lastCommit, safety: safety, reason: reason, action: action
        )
    }
}
