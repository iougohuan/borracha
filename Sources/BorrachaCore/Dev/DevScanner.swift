import Foundation

/// Roda todos os probes do modo dev em paralelo.
public enum DevScanner {
    public static func scan(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> DevReport {
        let start = Date()
        async let projects = Task.detached(priority: .utility) { ProjectProbe.scan(home: home) }.value
        async let xcode = Task.detached(priority: .utility) { XcodeProbe.scan(home: home) }.value
        async let caches = Task.detached(priority: .utility) { ToolCachesProbe.scan(home: home) }.value
        async let simulators = SimulatorProbe.scan(home: home)
        async let docker = DockerProbe.scan()
        async let processes = ProcessProbe.scan()

        let found = await projects
        let worktrees = await WorktreeProbe.scan(repos: found.repos, home: home)
        let results = await [worktrees, xcode, simulators, docker, caches, processes]

        // Ids repetidos quebram listas e dicionários da interface: fica o primeiro.
        var seen = Set<String>()
        let items = (found.items + results.flatMap(\.items)).filter { seen.insert($0.id).inserted }
        return DevReport(
            items: items.sorted { $0.bytes > $1.bytes },
            notes: results.flatMap(\.notes),
            duration: Date().timeIntervalSince(start)
        )
    }
}
