import Darwin
import Foundation
import IOKit
import IOKit.ps

public struct DiskStats: Sendable, Equatable {
    public let total: Int64
    /// Livre de verdade, sem contar o que o macOS libera sozinho.
    public let available: Int64
    /// Livre contando o espaço "purgável" (caches e arquivos do iCloud que o macOS apaga se precisar).
    public let availableWithPurgeable: Int64

    public var used: Int64 { max(total - available, 0) }
    public var purgeable: Int64 { max(availableWithPurgeable - available, 0) }
    /// Usado sem o purgável: é o que realmente ocupa o disco.
    public var usedNotPurgeable: Int64 { max(total - availableWithPurgeable, 0) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public struct MemoryStats: Sendable, Equatable {
    public enum Pressure: String, Sendable { case normal, warning, critical }

    public let total: Int64
    /// Apps (memória que pertence a processos).
    public let app: Int64
    /// Fixa (kernel e drivers; não sai da memória).
    public let wired: Int64
    /// Comprimida (o macOS espreme para não usar o disco).
    public let compressed: Int64
    /// Cache de arquivos (volta a ser livre na hora que alguém precisar).
    public let cached: Int64
    public let free: Int64
    public let swapUsed: Int64
    public let swapTotal: Int64
    public let pressure: Pressure

    public var used: Int64 { app + wired + compressed }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public struct BatteryStats: Sendable, Equatable {
    public let level: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    /// Minutos até esvaziar (na bateria) ou encher (carregando); nil se o macOS ainda calcula.
    public let minutesRemaining: Int?
    public let cycleCount: Int?
    /// Capacidade máxima atual em % da original.
    public let healthPercent: Int?
    /// Carga atual, capacidade máxima de hoje e capacidade de fábrica, em mAh.
    public let currentMah: Int?
    public let maxMah: Int?
    public let designMah: Int?
}

public struct ICloudStats: Sendable, Equatable {
    /// Há uma conta iCloud conectada neste Mac.
    public let accountSignedIn: Bool
    /// O iCloud Drive está ligado nos Ajustes (sem ele a pasta nem existe).
    public let driveEnabled: Bool
    /// A pasta do iCloud Drive existe neste Mac.
    public let exists: Bool
    /// O Borracha conseguiu ler a pasta (sem Acesso Total ao Disco pode não conseguir).
    public let readable: Bool
    public let localBytes: Int64
    public let localFiles: Int
    /// Arquivos que estão só na nuvem (não ocupam disco).
    public let cloudOnlyBytes: Int64
    public let cloudOnlyFiles: Int
    public let scannedAt: Date
    /// Tamanho da biblioteca de Fotos neste Mac (com "Otimizar espaço" ligado, o resto fica na nuvem).
    public let photosLibraryBytes: Int64?

    public var totalBytes: Int64 { localBytes + cloudOnlyBytes }
}

public struct AppMemory: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let bytes: Int64
    public let processes: Int
}

public enum MacStats {
    // MARK: Disco

    public static func disk(at url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskStats? {
        guard let v = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]), let total = v.volumeTotalCapacity, let available = v.volumeAvailableCapacity else { return nil }
        return DiskStats(total: Int64(total), available: Int64(available),
                         availableWithPurgeable: v.volumeAvailableCapacityForImportantUsage ?? Int64(available))
    }

    // MARK: Memória

    public static func memory() -> MemoryStats? {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var stats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Int64(sysctlInt("hw.pagesize") ?? 16_384)
        let total = Int64(sysctlInt("hw.memsize") ?? 0)
        guard total > 0 else { return nil }

        // Mesmas contas do Monitor de Atividade.
        let purgeable = Int64(stats.purgeable_count)
        let app = max(Int64(stats.internal_page_count) - purgeable, 0) * page
        let wired = Int64(stats.wire_count) * page
        let compressed = Int64(stats.compressor_page_count) * page
        let cached = (Int64(stats.external_page_count) + purgeable) * page
        let free = Int64(stats.free_count) * page

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let hasSwap = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0

        let pressure: MemoryStats.Pressure = switch sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1 {
        case 4...: .critical
        case 2...: .warning
        default: .normal
        }
        return MemoryStats(total: total, app: app, wired: wired, compressed: compressed, cached: cached, free: free,
                           swapUsed: hasSwap ? Int64(swap.xsu_used) : 0,
                           swapTotal: hasSwap ? Int64(swap.xsu_total) : 0,
                           pressure: pressure)
    }

    /// Soma da memória residente por app (os processos auxiliares entram no app dono).
    public static func topMemoryApps(limit: Int = 8) async -> [AppMemory] {
        guard let r = try? await Shell.run(URL(filePath: "/bin/ps"), ["-axo", "rss=,comm="]), r.ok else { return [] }
        return aggregate(psOutput: r.stdout, limit: limit)
    }

    static func aggregate(psOutput: String, limit: Int) -> [AppMemory] {
        var byApp: [String: (bytes: Int64, count: Int)] = [:]
        for line in psOutput.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let rssKB = Int64(parts[0]) else { continue }
            let name = appName(forExecutable: String(parts[1]))
            byApp[name, default: (0, 0)].bytes += rssKB * 1024
            byApp[name, default: (0, 0)].count += 1
        }
        return byApp.map { AppMemory(name: $0.key, bytes: $0.value.bytes, processes: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(limit).map { $0 }
    }

    /// "/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper" → "Google Chrome".
    static func appName(forExecutable path: String) -> String {
        let components = path.split(separator: "/").map(String.init)
        let name: String
        if let app = components.first(where: { $0.hasSuffix(".app") }) {
            name = String(app.dropLast(4))
        } else {
            name = components.last ?? path
        }
        return friendlyNames[name] ?? name
    }

    /// Executáveis sem .app que aparecem com nome pouco útil.
    static var friendlyNames: [String: String] {
        [
            "com.apple.Virtualization.VirtualMachine": String(localized: "Máquina virtual"),
            "claude": "Claude Code",
            "node": "Node.js",
            "com.docker.virtualization": "Docker",
        ]
    }

    // MARK: Bateria

    public static func battery() -> BatteryStats? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let minutesKey = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let minutes = (d[minutesKey] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            let r = batteryRegistry()
            return BatteryStats(level: level, isCharging: charging, isPluggedIn: plugged, minutesRemaining: minutes,
                                cycleCount: r.cycles, healthPercent: r.health,
                                currentMah: r.current, maxMah: r.max, designMah: r.design)
        }
        return nil
    }

    private static func batteryRegistry() -> (cycles: Int?, health: Int?, current: Int?, max: Int?, design: Int?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return (nil, nil, nil, nil, nil) }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return (nil, nil, nil, nil, nil) }
        let cycles = dict["CycleCount"] as? Int
        let raw = dict["AppleRawMaxCapacity"] as? Int
        let design = dict["DesignCapacity"] as? Int
        var health: Int?
        if let raw, let design, design > 0 {
            health = min(Int((Double(raw) / Double(design) * 100).rounded()), 100)
        }
        return (cycles, health, dict["AppleRawCurrentCapacity"] as? Int, raw, design)
    }

    /// Núcleos do processador (para mostrar a CPU em "núcleos ativos" em vez de %).
    public static var cpuCores: Int { sysctlInt("hw.ncpu") ?? 1 }

    // MARK: iCloud

    /// Mede o iCloud Drive local: o que está baixado no disco e o que existe só na nuvem.
    public static func iCloud(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> ICloudStats {
        await Task.detached(priority: .utility) { iCloudSync(home: home) }.value
    }

    /// `SF_DATALESS`: arquivo do iCloud sem conteúdo no disco.
    private static let dataless: UInt32 = 0x4000_0000

    /// Conta e serviços do iCloud, lidos de `MobileMeAccounts` (o mesmo lugar dos Ajustes do Sistema).
    static func iCloudAccount() -> (signedIn: Bool, driveEnabled: Bool) {
        guard let accounts = UserDefaults(suiteName: "MobileMeAccounts")?.array(forKey: "Accounts") as? [[String: Any]],
              let account = accounts.first else { return (false, false) }
        let services = account["Services"] as? [[String: Any]] ?? []
        let drive = services.first { $0["Name"] as? String == "MOBILE_DOCUMENTS" }?["Enabled"] as? Bool ?? false
        return (true, drive)
    }

    static func iCloudSync(home: URL) -> ICloudStats {
        let account = iCloudAccount()
        let photos = home.appending(path: "Pictures/Photos Library.photoslibrary", directoryHint: .isDirectory)
        let photosSize = FileManager.default.fileExists(atPath: photos.path) ? Scanner.directorySize(photos) : 0
        let photosBytes: Int64? = photosSize > 0 ? photosSize : nil // 0 = sem permissão ou vazia

        func result(exists: Bool, readable: Bool = true, local: Int64 = 0, localFiles: Int = 0,
                    cloud: Int64 = 0, cloudFiles: Int = 0) -> ICloudStats {
            ICloudStats(accountSignedIn: account.signedIn, driveEnabled: account.driveEnabled, exists: exists,
                        readable: readable, localBytes: local, localFiles: localFiles, cloudOnlyBytes: cloud,
                        cloudOnlyFiles: cloudFiles, scannedAt: .now, photosLibraryBytes: photosBytes)
        }
        let root = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: root.path) else { return result(exists: false) }
        var failed = false
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [],
            errorHandler: { _, _ in failed = true; return true }
        ) else { return result(exists: true, readable: false) }

        var local: Int64 = 0, cloud: Int64 = 0, localFiles = 0, cloudFiles = 0
        while let url = e.nextObject() as? URL {
            if Task.isCancelled { break }
            var st = stat()
            guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            if st.st_flags & dataless != 0 {
                cloud += Int64(st.st_size)
                cloudFiles += 1
            } else {
                local += Int64(st.st_blocks) * 512
                localFiles += 1
            }
        }
        return result(exists: true, readable: !failed || localFiles + cloudFiles > 0,
                      local: local, localFiles: localFiles, cloud: cloud, cloudFiles: cloudFiles)
    }

    // MARK: sysctl

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        if sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<Int64>.size { return Int(value) }
        var small: Int32 = 0
        var smallSize = MemoryLayout<Int32>.size
        if sysctlbyname(name, &small, &smallSize, nil, 0) == 0 { return Int(small) }
        return nil
    }

    /// Nome do modelo (ex.: "MacBook Pro") e do chip, para o cabeçalho da tela Mac.
    public static func machineDescription() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chip = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &chip, &size, nil, 0)
        let memory = Int64(sysctlInt("hw.memsize") ?? 0)
        let cores = sysctlInt("hw.ncpu") ?? 0
        let chipName = String(decoding: chip.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return [chipName.isEmpty ? nil : chipName,
                cores > 0 ? String(localized: "\(cores) núcleos") : nil,
                memory > 0 ? ByteCountFormatter.string(fromByteCount: memory, countStyle: .memory) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Uso de CPU entre duas leituras (0 a 1).
public final class CPUSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var previous: (busy: UInt64, total: UInt64)?

    public init() {}

    /// A primeira chamada só guarda a referência e devolve nil.
    public func sample() -> Double? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice
        let total = busy + idle
        return lock.withLock {
            defer { previous = (busy, total) }
            guard let previous, total > previous.total else { return nil }
            let db = Double(busy &- previous.busy), dt = Double(total &- previous.total)
            return min(max(db / dt, 0), 1)
        }
    }
}
