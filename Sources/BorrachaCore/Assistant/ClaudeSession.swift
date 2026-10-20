import Foundation

/// Uma conversa com o Claude Code num processo só, que fica aberto entre as mensagens
/// (`--input-format stream-json`). Evita pagar a inicialização a cada pergunta e permite
/// pré-aquecer antes de a pessoa digitar. Os eventos de todas as mensagens saem em `events`;
/// cada resposta termina com `.finished`.
public final class ClaudeSession: @unchecked Sendable {
    public let events: AsyncStream<ChatEvent>

    private let options: ClaudeCLI.Options
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    private var reader: Task<Void, Never>?
    private var started = false
    private var turnOpen = false

    public init(options: ClaudeCLI.Options) {
        self.options = options
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    deinit { stop() }

    public var isAlive: Bool {
        lock.withLock { started } && process.isRunning
    }

    /// Abre o processo. Pode ser chamado antes da primeira mensagem (pré-aquecimento).
    public func start() throws {
        try lock.withLock {
            guard !started else { return }
            process.executableURL = options.executable
            process.arguments = ClaudeCLI.arguments(message: nil, options: options)
            process.currentDirectoryURL = options.workingDirectory
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = Shell.searchPaths.joined(separator: ":")
            process.environment = env
            let output = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            started = true

            reader = Task.detached { [weak self] in
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        for event in ClaudeCLI.parse(line: line) { self?.forward(event) }
                    }
                } catch {}
                self?.processEnded(stderr: errors)
            }
        }
    }

    /// Manda uma mensagem. A resposta chega em `events`, terminando com `.finished`.
    public func send(_ text: String) throws {
        try start()
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": [["type": "text", "text": text]]],
        ]
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        lock.withLock { turnOpen = true }
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    /// Encerra o processo (Parar, nova conversa, sair do app).
    public func stop() {
        input.fileHandleForWriting.closeFile()
        if process.isRunning { process.terminate() }
        reader?.cancel()
    }

    private func forward(_ event: ChatEvent) {
        if case .finished = event { lock.withLock { turnOpen = false } }
        continuation.yield(event)
    }

    private func processEnded(stderr: Pipe) {
        let wasInTurn = lock.withLock { turnOpen }
        if wasInTurn {
            let detail = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            forward(.finished(sessionID: nil, isError: true,
                              message: detail.isEmpty ? String(localized: "O Claude Code encerrou sem responder.") : detail))
        }
        continuation.finish()
    }
}
