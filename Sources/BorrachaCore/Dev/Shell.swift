import Foundation

public struct ShellResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public var ok: Bool { status == 0 }
}

/// Executa ferramentas de linha de comando (git, xcrun, docker, ps, lsof)
/// com timeout e um PATH previsível: um app aberto pelo Finder herda um PATH mínimo.
public enum Shell {
    public enum ShellError: Error, LocalizedError, Equatable {
        case notFound(String)
        case timedOut(String)

        public var errorDescription: String? {
            switch self {
            case .notFound(let t): String(localized: "Ferramenta não encontrada: \(t)")
            case .timedOut(let c): String(localized: "Demorou demais e foi interrompido: \(c)")
            }
        }
    }

    static var searchPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            "\(home)/.docker/bin", "\(home)/.orbstack/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
        ]
    }

    public static func which(_ tool: String) -> URL? {
        searchPaths
            .map { URL(filePath: $0).appending(path: tool) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func require(_ tool: String) throws -> URL {
        guard let url = which(tool) else { throw ShellError.notFound(tool) }
        return url
    }

    public static func run(
        _ executable: URL, _ arguments: [String],
        cwd: URL? = nil, timeout: TimeInterval = 30
    ) async throws -> ShellResult {
        try await Task.detached(priority: .utility) {
            try runSync(executable, arguments, cwd: cwd, timeout: timeout)
        }.value
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: T
        init(_ value: T) { _value = value }
        var value: T {
            get { lock.withLock { _value } }
            set { lock.withLock { _value = newValue } }
        }
    }

    static func runSync(
        _ executable: URL, _ arguments: [String],
        cwd: URL?, timeout: TimeInterval
    ) throws -> ShellResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let cwd { process.currentDirectoryURL = cwd }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":")
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "C"
        process.environment = env

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()

        let boxed = Box(process)
        let timedOut = Box(false)
        let killer = DispatchWorkItem {
            if boxed.value.isRunning {
                timedOut.value = true
                boxed.value.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        // Lê stderr em paralelo para um pipe cheio não travar o processo.
        let errData = Box(Data())
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            errData.value = err.fileHandleForReading.readDataToEndOfFile()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        killer.cancel()

        if timedOut.value {
            throw ShellError.timedOut(([executable.lastPathComponent] + arguments).joined(separator: " "))
        }
        return ShellResult(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData.value, as: UTF8.self)
        )
    }
}
