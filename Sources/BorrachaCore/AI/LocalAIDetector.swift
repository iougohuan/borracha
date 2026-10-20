import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct LocalModel: Sendable, Equatable, Hashable {
    public let name: String
    /// Tamanho em disco, quando o servidor informa.
    public let bytes: Int64?
}

/// O que há de IA local neste Mac e em que estado.
public struct LocalAIStatus: Sendable, Equatable {
    public enum Runtime: String, Sendable { case ollama, lmStudio, appleIntelligence }

    public enum State: Sendable, Equatable {
        case ready
        /// Instalado, mas o servidor não está de pé.
        case notRunning(String)
        case notInstalled(String)
        /// O servidor está de pé, mas sem modelo.
        case noModels(String)
        case unavailable(String)
    }

    public let runtime: Runtime
    public let state: State
    public let models: [LocalModel]

    public var isReady: Bool { state == .ready }

    public var label: String {
        switch runtime {
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .appleIntelligence: "Apple Intelligence"
        }
    }

    /// O que a pessoa precisa fazer, ou nil se já está pronto.
    public var hint: String? {
        switch state {
        case .ready: nil
        case .notRunning(let text), .notInstalled(let text), .noModels(let text), .unavailable(let text): text
        }
    }

    /// Provedores prontos para escolher.
    public var providers: [AIProvider] {
        guard isReady else { return [] }
        switch runtime {
        case .ollama: return models.map { .ollama(model: $0.name) }
        case .lmStudio: return models.map { .lmStudio(model: $0.name) }
        case .appleIntelligence: return [.appleIntelligence]
        }
    }
}

/// Procura IA local: Ollama e LM Studio (servidores em localhost) e Apple Intelligence (no sistema).
/// Só fala com o próprio Mac (127.0.0.1); nada vai para a internet.
public enum LocalAIDetector {
    public static let ollamaURL = URL(string: "http://127.0.0.1:11434")!
    public static let lmStudioURL = URL(string: "http://127.0.0.1:1234")!

    public static func detect(session: URLSession = .shared, ollama: URL = ollamaURL,
                              lmStudio: URL = lmStudioURL) async -> [LocalAIStatus] {
        async let o = detectOllama(base: ollama, session: session)
        async let l = detectLMStudio(base: lmStudio, session: session)
        return [await o, await l, detectAppleIntelligence()]
    }

    // MARK: Ollama

    static func detectOllama(base: URL, session: URLSession) async -> LocalAIStatus {
        guard let json = await getJSON(base.appending(path: "api/tags"), session: session) else {
            let installed = Shell.which("ollama") != nil || FileManager.default.fileExists(atPath: "/Applications/Ollama.app")
            return LocalAIStatus(runtime: .ollama, state: installed
                ? .notRunning(String(localized: "O Ollama está instalado, mas parado. Abra o app Ollama ou rode `ollama serve`."))
                : .notInstalled(String(localized: "Instale o Ollama (ollama.com) para usar modelos no seu Mac.")), models: [])
        }
        let models = ((json as? [String: Any])?["models"] as? [[String: Any]] ?? []).compactMap { item -> LocalModel? in
            guard let name = item["name"] as? String ?? item["model"] as? String else { return nil }
            return LocalModel(name: name, bytes: (item["size"] as? NSNumber)?.int64Value)
        }
        guard !models.isEmpty else {
            return LocalAIStatus(runtime: .ollama, state: .noModels(String(localized: "O Ollama está rodando, mas sem modelo. Baixe um: `ollama pull qwen2.5:3b`.")), models: [])
        }
        return LocalAIStatus(runtime: .ollama, state: .ready, models: models)
    }

    // MARK: LM Studio

    static func detectLMStudio(base: URL, session: URLSession) async -> LocalAIStatus {
        guard let json = await getJSON(base.appending(path: "v1/models"), session: session) else {
            let installed = FileManager.default.fileExists(atPath: "/Applications/LM Studio.app")
            return LocalAIStatus(runtime: .lmStudio, state: installed
                ? .notRunning(String(localized: "Abra o LM Studio e ligue o servidor local (aba Developer)."))
                : .notInstalled(String(localized: "Instale o LM Studio (lmstudio.ai) para usar modelos no seu Mac.")), models: [])
        }
        let models = ((json as? [String: Any])?["data"] as? [[String: Any]] ?? []).compactMap { item -> LocalModel? in
            // Modelos de embeddings não servem para conversar.
            guard let id = item["id"] as? String, !id.lowercased().contains("embed") else { return nil }
            return LocalModel(name: id, bytes: nil)
        }
        guard !models.isEmpty else {
            return LocalAIStatus(runtime: .lmStudio, state: .noModels(String(localized: "O servidor do LM Studio está ligado, mas sem modelo carregado.")), models: [])
        }
        return LocalAIStatus(runtime: .lmStudio, state: .ready, models: models)
    }

    // MARK: Apple Intelligence

    static func detectAppleIntelligence() -> LocalAIStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return LocalAIStatus(runtime: .appleIntelligence, state: .ready, models: [LocalModel(name: "Apple Intelligence", bytes: nil)])
            case .unavailable(let reason):
                let text: String = switch reason {
                case .deviceNotEligible: String(localized: "Este Mac não é compatível com o Apple Intelligence.")
                case .appleIntelligenceNotEnabled: String(localized: "Ligue o Apple Intelligence em Ajustes do Sistema.")
                case .modelNotReady: String(localized: "O modelo do Apple Intelligence ainda está sendo baixado.")
                @unknown default: String(localized: "O Apple Intelligence não está disponível agora.")
                }
                return LocalAIStatus(runtime: .appleIntelligence, state: .unavailable(text), models: [])
            }
        }
        #endif
        return LocalAIStatus(runtime: .appleIntelligence, state: .unavailable(String(localized: "O Apple Intelligence precisa do macOS 26 ou mais novo.")), models: [])
    }

    // MARK: HTTP

    private static func getJSON(_ url: URL, session: URLSession) async -> Any? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
