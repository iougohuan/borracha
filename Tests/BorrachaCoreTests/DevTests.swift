import Foundation
import Testing
@testable import BorrachaCore

private func setDate(_ date: Date, _ urls: URL...) throws {
    for url in urls {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
}

private func git(_ args: [String], in dir: URL) async throws {
    let r = try await Shell.run(try Shell.require("git"),
                                ["-C", dir.path, "-c", "user.name=Teste", "-c", "user.email=t@t.dev"] + args)
    #expect(r.ok, "git \(args.joined(separator: " ")): \(r.stderr)")
}

@Suite struct ProjectProbeTests {
    @Test func findsRecreatableFoldersOnlyInsideRealProjects() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        try sb.file("code/web/package.json")
        try sb.file("code/web/node_modules/react/index.js", bytes: 50_000)
        try sb.file("code/web/node_modules/a/node_modules/b/index.js") // aninhado: não conta à parte
        try sb.file("code/solto/node_modules/x.js")                    // sem package.json
        try sb.file("code/rust/Cargo.toml")
        try sb.file("code/rust/target/debug/app", bytes: 20_000)
        try sb.file("code/py/.venv/pyvenv.cfg")
        try sb.file("Library/Caches/proj/package.json")
        try sb.file("Library/Caches/proj/node_modules/x.js")           // Library é ignorada

        let found = ProjectProbe.scan(home: sb.home)
        let titles = Set(found.items.map(\.title))
        #expect(titles == ["web · node_modules", "rust · Build Rust", "py · Ambiente Python"])
        #expect(found.items.first { $0.title == "web · node_modules" }!.bytes >= 50_000)
    }

    @Test func oldProjectsAreSafeAndActiveOnesNeedReview() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let old = Date.now.addingTimeInterval(-120 * 86_400)
        let manifest = try sb.file("code/velho/package.json")
        try sb.file("code/velho/node_modules/x.js")
        try setDate(old, manifest, manifest.deletingLastPathComponent())
        try sb.file("code/novo/package.json")
        try sb.file("code/novo/node_modules/x.js")

        let items = Dictionary(uniqueKeysWithValues: ProjectProbe.scan(home: sb.home).items.map { ($0.title, $0) })
        #expect(items["velho · node_modules"]?.safety == .safe)
        #expect(items["novo · node_modules"]?.safety == .review)
        #expect(items["velho · node_modules"]?.action.isReversible == true)
    }
}

@Suite struct WorktreeTests {
    @Test func parsesPorcelain() {
        let text = """
        worktree /r/app
        HEAD aaaa
        branch refs/heads/main

        worktree /r/app/.claude/worktrees/x
        HEAD bbbb
        branch refs/heads/claude/x

        worktree /r/gone
        HEAD cccc
        detached
        prunable gitdir file points to non-existent location

        """
        let entries = WorktreeProbe.parsePorcelain(text)
        #expect(entries.count == 3)
        #expect(entries[1].branch == "claude/x")
        #expect(WorktreeProbe.tool(for: entries[1].path) == "Claude Code")
        #expect(entries[2].isPrunable && entries[2].branch == nil)
    }

    @Test func mergedCleanWorktreeIsSafeAndRemovalIsUndoable() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let repo = sb.home.appending(path: "code/app")
        try sb.file("code/app/README.md")
        try await git(["init", "-q", "-b", "main"], in: repo)
        try await git(["add", "."], in: repo)
        try await git(["commit", "-q", "-m", "init"], in: repo)
        let wt = sb.home.appending(path: "code/app-feat")
        try await git(["worktree", "add", "-q", "-b", "feat", wt.path], in: repo)
        let dirty = sb.home.appending(path: "code/app-wip")
        try await git(["worktree", "add", "-q", "-b", "wip", dirty.path], in: repo)
        try sb.file("code/app-wip/rascunho.txt")

        let found = ProjectProbe.scan(home: sb.home)
        #expect(found.repos.map(\.lastPathComponent) == ["app"])
        let result = await WorktreeProbe.scan(repos: found.repos, home: sb.home)
        let feat = try #require(result.items.first { $0.title == "app · feat" })
        let wip = try #require(result.items.first { $0.title == "app · wip" })
        #expect(feat.safety == .safe)

        // Dois worktrees cujas pastas sumiram viram um único item de prune (antes eram dois, com o mesmo id).
        for name in ["orfao1", "orfao2"] {
            let path = sb.home.appending(path: "code/\(name)")
            try await git(["worktree", "add", "-q", "-b", name, path.path], in: repo)
            try FileManager.default.removeItem(at: path)
        }
        let again = await WorktreeProbe.scan(repos: found.repos, home: sb.home)
        let prune = again.items.filter { $0.id.hasPrefix("wt-prune:") }
        #expect(prune.count == 1)
        #expect(prune.first?.title == "app · 2 registros órfãos")
        #expect(Set(again.items.map(\.id)).count == again.items.count)
        #expect(wip.action == .none)
        #expect(wip.safety == .care)
        #expect(wip.reason.contains("1 alteração não commitada"))

        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        guard case let .removeWorktree(r, p, ref, isBranch) = feat.action else {
            Issue.record("ação inesperada"); return
        }
        let entry = try await executor.removeWorktree(repo: r, path: p, ref: ref, isBranch: isBranch)
        #expect(!FileManager.default.fileExists(atPath: wt.path))

        try await executor.undo(entry)
        #expect(FileManager.default.fileExists(atPath: wt.appending(path: "README.md").path))
    }
}

@Suite struct ExecutorDevTests {
    @Test func onlyAllowedToolsRun() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        await #expect(throws: ActionExecutor.ExecutorError.toolNotAllowed("rm")) {
            try await executor.runCommand(tool: "rm", arguments: ["-rf", sb.home.path])
        }
        await #expect(throws: ActionExecutor.ExecutorError.protectedProcess(1)) {
            try await executor.terminate(pid: 1, name: "launchd")
        }
    }

    @Test func commandsAreJournaledButNotUndoable() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        let entry = try await executor.runCommand(tool: "git", arguments: ["--version"])
        #expect(entry.kind == .command && !entry.isUndoable)
        await #expect(throws: ActionExecutor.ExecutorError.notUndoable) { try await executor.undo(entry) }
    }

    @Test func oldJournalFilesStillLoad() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let url = sb.home.appending(path: "j.json")
        try Data("""
        [{"bytes":10,"date":"2026-10-19T10:00:00Z","destination":"file:///a/b","id":"0D9C7B5E-7F0A-4C2B-9A55-3D2B1E0F1A11","kind":"move","source":"file:///a/c"}]
        """.utf8).write(to: url)
        let entries = try await ActionJournal(fileURL: url).entries()
        #expect(entries.count == 1 && entries[0].gitRef == nil && entries[0].isUndoable)
    }
}

@Suite struct ParserTests {
    @Test func dockerSizes() {
        #expect(DockerProbe.parseSize("2.1GB (50%)") == 2_100_000_000)
        #expect(DockerProbe.parseSize("512.5MB") == 512_500_000)
        #expect(DockerProbe.parseSize("0B") == 0)
        let usage = DockerProbe.parse("""
        {"Active":"1","Reclaimable":"3.5GB (80%)","Size":"4.2GB","TotalCount":"7","Type":"Images"}
        {"Active":"0","Reclaimable":"1.2GB","Size":"1.2GB","TotalCount":"40","Type":"Build Cache"}
        """)
        #expect(usage == [
            .init(type: "Images", total: 7, active: 1, reclaimable: 3_500_000_000),
            .init(type: "Build Cache", total: 40, active: 0, reclaimable: 1_200_000_000),
        ])
    }

    @Test func processesAndPorts() {
        let ps = ProcessProbe.parsePS("""
          100     1  204800 02-03:04:05 /Applications/Cursor.app/Contents/MacOS/Cursor
          200   100  153600    12:30 node /Users/eu/app/node_modules/.bin/vite --port 5173
          300   100   10240    00:05 /bin/zsh -l
          400   100   81920  1:00:00 node /Users/eu/.npm/_npx/x/node_modules/@modelcontextprotocol/server-fs/dist/index.js
        """)
        #expect(ps.count == 4)
        let twoDaysThreeHoursFourMinutesFiveSeconds: TimeInterval = 183_845
        #expect(ps[0].elapsed == twoDaysThreeHoursFourMinutesFiveSeconds)
        let ports = ProcessProbe.parseListeningPorts("p200\nn*:5173\nn[::1]:5173\np999\nn127.0.0.1:8080\n")
        #expect(ports == [200: [5173], 999: [8080]])

        let items = ProcessProbe.build(ps: ps, ports: ports, ownPID: 0)
        #expect(items.map(\.title) == ["Vite · vite", "Servidor MCP · server-fs"])
        #expect(ProcessProbe.shortCommand("node --enable-source-maps (v16.4.0)") == "node")
        #expect(ProcessProbe.shortCommand("/usr/local/bin/codex mcp -c features.code_mode_host=true") == "codex")
        let maestro = "java -classpath /Users/eu/.maestro/lib/* maestro.cli.AppKt mcp --working-dir /Users/eu/app"
        #expect(ProcessProbe.shortCommand(maestro) == "maestro")
        #expect(ProcessProbe.classify(maestro, hasPort: true) == "Servidor MCP")
        #expect(items[0].detail.contains("porta 5173") && items[0].detail.contains("iniciado por Cursor"))
        #expect(items[0].reason.contains("app de IA ou editor"))
    }

    @Test func simulatorsAndRuntimes() {
        let devices = SimulatorProbe.parseDevices(Data("""
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-0":[
          {"udid":"A","name":"iPhone 15","isAvailable":false,"state":"Shutdown","dataPath":"/x/A/data"},
          {"udid":"B","name":"iPhone 15 Pro","isAvailable":true,"state":"Booted","lastBootedAt":"2026-10-01T10:00:00Z"}]}}
        """.utf8))
        #expect(devices.count == 2)
        #expect(devices.first { $0.udid == "B" }?.lastBooted != nil)
        let runtimes = SimulatorProbe.parseRuntimes(Data("""
        {"R1":{"identifier":"R1","runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-17-0",
               "platformIdentifier":"com.apple.platform.iphonesimulator","version":"17.0",
               "sizeBytes":7000000000,"deletable":true}}
        """.utf8))
        let expected = SimulatorProbe.Runtime(
            id: "R1", identifier: "com.apple.CoreSimulator.SimRuntime.iOS-17-0",
            name: "iOS 17.0", bytes: 7_000_000_000, deletable: true, lastUsed: nil
        )
        #expect(runtimes == [expected])
    }

    @Test func orphanDerivedDataIsSafe() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let dd = sb.home.appending(path: "Library/Developer/Xcode/DerivedData")
        try sb.file("Library/Developer/Xcode/DerivedData/Sumiu-abc/Build/x.o", bytes: 10_000)
        let plist: NSDictionary = ["WorkspacePath": sb.home.appending(path: "code/Sumiu.xcodeproj").path,
                                   "LastAccessedDate": Date()]
        try plist.write(to: dd.appending(path: "Sumiu-abc/info.plist"))

        let items = XcodeProbe.derivedData(dd, home: sb.home, now: .now)
        #expect(items.count == 1)
        #expect(items[0].title == "DerivedData · Sumiu")
        #expect(items[0].safety == .safe)
        #expect(items[0].reason.contains("não existe mais"))
    }
}

/// Diagnóstico manual nos dados reais (só leitura): BORRACHA_REAL_SCAN=1 swift test --filter RealScan
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_SCAN"] != nil))
struct RealScan {
    @Test func printDevReport() async {
        let report = await DevScanner.scan()
        print("== \(report.items.count) itens · \(report.reclaimableBytes.formatted(.byteCount(style: .file))) · seguro \(report.safeBytes.formatted(.byteCount(style: .file))) · \(String(format: "%.1f", report.duration)) s")
        for note in report.notes { print("nota:", note) }
        for category in DevCategory.allCases {
            let items = report.items(in: category)
            guard !items.isEmpty else { continue }
            print("\n## \(category.label) (\(items.count))")
            for i in items.prefix(8) {
                let size = (i.memoryBytes ?? i.bytes).formatted(.byteCount(style: .file))
                print("  [\(i.safety == .safe ? "seguro " : "revisar")] \(size.padding(toLength: 9, withPad: " ", startingAt: 0)) \(i.title) — \(i.reason)")
            }
        }
    }
}


@Suite struct WorktreeBackupTests {
    /// Repositório com um worktree `feat` já criado, e `.env`, `node_modules` e `.big` ignorados.
    func makeRepo(_ sb: Sandbox) async throws -> (repo: URL, worktree: URL) {
        let repo = sb.home.appending(path: "code/app")
        try sb.file("code/app/.gitignore", bytes: 0)
        try Data(".env\n.env.*\nnode_modules/\n.big\n".utf8).write(to: repo.appending(path: ".gitignore"))
        try sb.file("code/app/README.md")
        try await git(["init", "-q", "-b", "main"], in: repo)
        try await git(["add", "."], in: repo)
        try await git(["commit", "-q", "-m", "init"], in: repo)
        let wt = sb.home.appending(path: "code/app-feat")
        try await git(["worktree", "add", "-q", "-b", "feat", wt.path], in: repo)
        return (repo, wt)
    }

    @Test func inventoryKeepsSecretsAndSkipsRegenerableFolders() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (_, wt) = try await makeRepo(sb)
        try Data("SEGREDO=1".utf8).write(to: wt.appending(path: ".env"))
        try Data("A=1".utf8).write(to: wt.appending(path: ".env.local"))
        try FileManager.default.createDirectory(at: wt.appending(path: "node_modules/x"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: wt.appending(path: "node_modules/x/a.js"))

        let inventory = await WorktreeBackup.inventory(of: wt)
        #expect(Set(inventory.entries) == [".env", ".env.local"])
        #expect(inventory.fitsBackup)
        #expect(inventory.summary == ".env, .env.local")
    }

    @Test func removeKeepsADotEnvCopyAndUndoBringsItBack() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (repo, wt) = try await makeRepo(sb)
        try Data("SEGREDO=1".utf8).write(to: wt.appending(path: ".env"))
        try FileManager.default.createDirectory(at: wt.appending(path: "node_modules"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: wt.appending(path: "node_modules/a.js"))

        let backups = sb.home.appending(path: "backups")
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")),
                                      backupRoot: backups)
        let entry = try await executor.removeWorktree(repo: repo, path: wt, ref: "feat", isBranch: true)

        #expect(!FileManager.default.fileExists(atPath: wt.path))
        let backup = try #require(entry.backupPath)
        #expect(try String(contentsOf: backup.appending(path: ".env"), encoding: .utf8) == "SEGREDO=1")
        #expect(!FileManager.default.fileExists(atPath: backup.appending(path: "node_modules").path))
        #expect(entry.detail?.contains("guardou .env") == true)

        try await executor.undo(entry)
        #expect(try String(contentsOf: wt.appending(path: ".env"), encoding: .utf8) == "SEGREDO=1")
        #expect(FileManager.default.fileExists(atPath: wt.appending(path: "README.md").path))
        #expect(!FileManager.default.fileExists(atPath: wt.appending(path: "node_modules").path)) // reinstala
        #expect(!FileManager.default.fileExists(atPath: backup.path)) // cópia some depois de devolvida
    }

    @Test func removeWithoutLooseFilesNeedsNoBackup() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (repo, wt) = try await makeRepo(sb)
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")),
                                      backupRoot: sb.home.appending(path: "backups"))
        let entry = try await executor.removeWorktree(repo: repo, path: wt, ref: "feat", isBranch: true)
        #expect(entry.backupPath == nil)
    }

    @Test func tooLargeLooseFilesBlockTheRemovalAndTheProbeSaysCare() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (repo, wt) = try await makeRepo(sb)
        try Data(repeating: 0x41, count: Int(WorktreeBackup.maxBytes) + 4_000_000).write(to: wt.appending(path: ".big"))

        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")),
                                      backupRoot: sb.home.appending(path: "backups"))
        await #expect(throws: ActionExecutor.ExecutorError.self) {
            try await executor.removeWorktree(repo: repo, path: wt, ref: "feat", isBranch: true)
        }
        #expect(FileManager.default.fileExists(atPath: wt.appending(path: ".big").path)) // nada foi removido

        let found = ProjectProbe.scan(home: sb.home)
        let result = await WorktreeProbe.scan(repos: found.repos, home: sb.home)
        let item = try #require(result.items.first { $0.title == "app · feat" })
        #expect(item.safety == .care)
        #expect(item.action == .none)
        #expect(item.reason.contains("grandes demais"))
    }

    @Test func probeMentionsWhatItWillKeep() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (_, wt) = try await makeRepo(sb)
        try Data("SEGREDO=1".utf8).write(to: wt.appending(path: ".env"))
        let found = ProjectProbe.scan(home: sb.home)
        let result = await WorktreeProbe.scan(repos: found.repos, home: sb.home)
        let item = try #require(result.items.first { $0.title == "app · feat" })
        #expect(item.safety == .safe)
        #expect(item.reason.contains("Guarda uma cópia de .env"))
    }
}

/// Números reais deste Mac: BORRACHA_REAL_SCAN=1 swift test --filter RealMacStats
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_SCAN"] != nil))
struct RealMacStats {
    @Test func printStats() async {
        func gb(_ b: Int64) -> String { b.formatted(.byteCount(style: .file)) }
        print("== Mac:", MacStats.machineDescription())
        if let d = MacStats.disk() {
            print("disco: total \(gb(d.total)) · usado \(gb(d.used)) · livre \(gb(d.available)) · purgável \(gb(d.purgeable)) · livre com purgável \(gb(d.availableWithPurgeable))")
        }
        if let m = MacStats.memory() {
            print("memória: total \(gb(m.total)) · apps \(gb(m.app)) · fixa \(gb(m.wired)) · comprimida \(gb(m.compressed)) · cache \(gb(m.cached)) · livre \(gb(m.free)) · swap \(gb(m.swapUsed))/\(gb(m.swapTotal)) · pressão \(m.pressure.rawValue)")
        }
        let cpu = CPUSampler(); _ = cpu.sample(); try? await Task.sleep(for: .seconds(1))
        print("cpu: \(Int((cpu.sample() ?? 0) * 100))%")
        print("bateria:", MacStats.battery().map { "\($0.level)% · carregando \($0.isCharging) · ciclos \($0.cycleCount ?? -1) · saúde \($0.healthPercent ?? -1)% · min \($0.minutesRemaining ?? -1)" } ?? "sem bateria")
        let icloud = await MacStats.iCloud()
        print("iCloud: conta \(icloud.accountSignedIn) · drive ligado \(icloud.driveEnabled) · fotos \(icloud.photosLibraryBytes.map(gb) ?? "sem biblioteca") · existe \(icloud.exists) · legível \(icloud.readable) · local \(gb(icloud.localBytes)) (\(icloud.localFiles)) · só na nuvem \(gb(icloud.cloudOnlyBytes)) (\(icloud.cloudOnlyFiles))")
        for app in await MacStats.topMemoryApps(limit: 5) { print("  app:", app.name, gb(app.bytes), "\(app.processes) proc") }
    }
}

/// IA local de verdade neste Mac: BORRACHA_REAL_SCAN=1 swift test --filter RealLocalAI
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_SCAN"] != nil))
struct RealLocalAI {
    @Test func printDetection() async {
        for status in await LocalAIDetector.detect() {
            print("IA local:", status.label, "→", status.state, "· modelos:", status.models.map(\.name))
        }
    }
}
