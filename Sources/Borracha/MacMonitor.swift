import BorrachaCore
import Foundation

/// Leituras ao vivo do Mac (disco, memória, CPU, bateria, iCloud). Só amostra enquanto
/// alguma tela que precisa delas está visível (janela Mac, Visão geral ou popover).
@MainActor
@Observable
final class MacMonitor {
    private(set) var disk: DiskStats?
    private(set) var memory: MemoryStats?
    private(set) var cpu: Double?
    private(set) var battery: BatteryStats?
    private(set) var icloud: ICloudStats?
    private(set) var isReadingICloud = false
    private(set) var topApps: [AppMemory] = []
    /// Últimos ~2 minutos (uma leitura a cada 2 s), do mais antigo para o mais novo.
    private(set) var cpuHistory: [Double] = []
    private(set) var memoryHistory: [Double] = []

    static let historyLength = 60

    @ObservationIgnored private let sampler = CPUSampler()
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored let machine = MacStats.machineDescription()
    @ObservationIgnored let cores = MacStats.cpuCores

    /// Núcleos ocupados agora (ex.: 5,4 de 12), o valor absoluto da CPU.
    var busyCores: Double? { cpu.map { $0 * Double(cores) } }

    /// Uma tela passou a precisar dos dados; a primeira liga a amostragem.
    func acquire() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.sampleFast()
                if tick % 5 == 0 { self.sampleSlow() }
                if tick % 3 == 0 { await self.refreshTopApps() }
                if tick == 0 { self.refreshICloud() }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func release() {
        viewers = max(viewers - 1, 0)
        if viewers == 0 {
            loop?.cancel()
            loop = nil
        }
    }

    private func sampleFast() {
        if let memory = MacStats.memory() {
            self.memory = memory
            memoryHistory = Array((memoryHistory + [memory.usedFraction]).suffix(Self.historyLength))
        }
        if let usage = sampler.sample() {
            cpu = usage
            cpuHistory = Array((cpuHistory + [usage]).suffix(Self.historyLength))
        }
    }

    private func sampleSlow() {
        disk = MacStats.disk()
        battery = MacStats.battery()
    }

    private func refreshTopApps() async {
        topApps = await MacStats.topMemoryApps(limit: 6)
    }

    /// Mede o iCloud Drive e as Fotos (pode levar alguns segundos em bibliotecas grandes).
    func refreshICloud() {
        guard !isReadingICloud else { return }
        isReadingICloud = true
        Task {
            icloud = await MacStats.iCloud()
            isReadingICloud = false
        }
    }
}
