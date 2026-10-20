import Foundation

/// DerivedData, Archives, DeviceSupport e caches de Previews.
enum XcodeProbe {
    static let staleDays = 30
    static let deviceSupportFolders = [
        "iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport",
        "visionOS DeviceSupport", "macOS DeviceSupport",
    ]

    static func scan(home: URL, now: Date = .now) -> ProbeResult {
        let dev = home.appending(path: "Library/Developer", directoryHint: .isDirectory)
        let xcode = dev.appending(path: "Xcode", directoryHint: .isDirectory)
        var items = derivedData(xcode.appending(path: "DerivedData"), home: home, now: now)
        items += archives(xcode.appending(path: "Archives"), home: home)
        for folder in deviceSupportFolders {
            items += deviceSupport(xcode.appending(path: folder), home: home)
        }
        for (path, title) in [
            (xcode.appending(path: "UserData/Previews"), String(localized: "Cache de SwiftUI Previews")),
            (dev.appending(path: "CoreSimulator/Caches"), String(localized: "Cache do CoreSimulator")),
        ] {
            let bytes = Scanner.directorySize(path)
            guard bytes > 0 else { continue }
            items.append(DevItem(
                id: "xc:\(path.path)", category: .xcode, title: title,
                detail: DevFormat.tilde(path, home: home), path: path, bytes: bytes,
                safety: .safe, reason: String(localized: "Cache recriado automaticamente pelo Xcode."),
                action: .trash(path)
            ))
        }
        return ProbeResult(items: items)
    }

    static func children(_ dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    /// Pastas de cache compartilhado dentro do DerivedData (não são projetos).
    static var derivedDataCaches: [String: String] {
        [
            "ModuleCache.noindex": String(localized: "Cache de módulos (DerivedData)"),
            "SDKExplicitPrecompiledModules": String(localized: "Módulos pré-compilados do SDK (DerivedData)"),
            "CompilationCache.noindex": String(localized: "Cache de compilação (DerivedData)"),
        ]
    }

    static func derivedData(_ dir: URL, home: URL, now: Date) -> [DevItem] {
        children(dir).compactMap { folder in
            let bytes = Scanner.directorySize(folder)
            guard bytes > 0 else { return nil }
            if let cacheTitle = derivedDataCaches[folder.lastPathComponent] {
                return DevItem(
                    id: "xc:\(folder.path)", category: .xcode, title: cacheTitle,
                    detail: DevFormat.tilde(folder, home: home), path: folder, bytes: bytes,
                    safety: .safe, reason: String(localized: "Recriado no próximo build."), action: .trash(folder)
                )
            }
            let info = NSDictionary(contentsOf: folder.appending(path: "info.plist"))
            let workspace = (info?["WorkspacePath"] as? String).map { URL(filePath: $0) }
            let lastAccess = (info?["LastAccessedDate"] as? Date) ?? DevFormat.modificationDate(folder)
            let name = workspace?.deletingPathExtension().lastPathComponent
                ?? String(folder.lastPathComponent.split(separator: "-").first ?? "")
            let days = DevFormat.daysAgo(lastAccess, now: now) ?? 0

            let safety: DevSafety
            let reason: String
            if let workspace, !FileManager.default.fileExists(atPath: workspace.path) {
                safety = .safe
                reason = String(localized: "O projeto não existe mais em \(DevFormat.tilde(workspace, home: home)).")
            } else if days > staleDays {
                safety = .safe
                reason = String(localized: "Sem build há \(days) dias; é recriado no próximo build.")
            } else {
                safety = .review
                reason = String(localized: "Projeto ativo; o próximo build vai demorar mais.")
            }
            return DevItem(
                id: "xc:\(folder.path)", category: .xcode, title: "DerivedData · \(name)",
                detail: DevFormat.tilde(folder, home: home), path: folder, bytes: bytes,
                lastActivity: lastAccess, safety: safety, reason: reason, action: .trash(folder)
            )
        }
    }

    static func archives(_ dir: URL, home: URL) -> [DevItem] {
        children(dir).flatMap(children).filter { $0.pathExtension == "xcarchive" }.map { archive in
            DevItem(
                id: "xc:\(archive.path)", category: .xcode,
                title: "Archive · \(archive.deletingPathExtension().lastPathComponent)",
                detail: DevFormat.tilde(archive, home: home), path: archive,
                bytes: Scanner.directorySize(archive),
                lastActivity: DevFormat.modificationDate(archive), safety: .review,
                reason: String(localized: "Guarda os símbolos para ler crashes desta versão publicada."),
                action: .trash(archive)
            )
        }
    }

    /// Mantém a versão mais recente de cada plataforma; as antigas são seguras.
    static func deviceSupport(_ dir: URL, home: URL) -> [DevItem] {
        let versions = children(dir).sorted {
            (DevFormat.modificationDate($0) ?? .distantPast) > (DevFormat.modificationDate($1) ?? .distantPast)
        }
        let platform = dir.lastPathComponent.replacingOccurrences(of: " DeviceSupport", with: "")
        return versions.enumerated().map { index, folder in
            DevItem(
                id: "xc:\(folder.path)", category: .xcode,
                title: "\(platform) DeviceSupport · \(folder.lastPathComponent)",
                detail: DevFormat.tilde(folder, home: home), path: folder,
                bytes: Scanner.directorySize(folder),
                lastActivity: DevFormat.modificationDate(folder),
                safety: index == 0 ? .review : .safe,
                reason: index == 0
                    ? String(localized: "Versão mais recente; o Xcode baixa de novo ao conectar um aparelho.")
                    : String(localized: "Versão antiga; o Xcode baixa de novo se você conectar um aparelho com ela."),
                action: .trash(folder)
            )
        }
    }
}

/// Simuladores indisponíveis, simuladores esquecidos e runtimes.
enum SimulatorProbe {
    static let staleDays = 90

    struct Device: Equatable, Sendable {
        var udid: String
        var name: String
        var runtime: String
        var isAvailable: Bool
        var state: String
        var dataPath: URL?
        var lastBooted: Date?
    }

    struct Runtime: Equatable, Sendable {
        var id: String
        var identifier: String
        var name: String
        var bytes: Int64
        var deletable: Bool
        var lastUsed: Date?
    }

    static func parseDevices(_ json: Data) -> [Device] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let byRuntime = root["devices"] as? [String: [[String: Any]]] else { return [] }
        let iso = ISO8601DateFormatter()
        return byRuntime.flatMap { runtime, devices in
            devices.compactMap { d -> Device? in
                guard let udid = d["udid"] as? String else { return nil }
                return Device(
                    udid: udid, name: d["name"] as? String ?? udid, runtime: runtime,
                    isAvailable: d["isAvailable"] as? Bool ?? true,
                    state: d["state"] as? String ?? "",
                    dataPath: (d["dataPath"] as? String).map { URL(filePath: $0) },
                    lastBooted: (d["lastBootedAt"] as? String).flatMap(iso.date(from:))
                )
            }
        }
    }

    static func parseRuntimes(_ json: Data) -> [Runtime] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: [String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return root.map { id, r in
            let platform = (r["platformIdentifier"] as? String ?? "")
                .replacingOccurrences(of: "com.apple.platform.", with: "")
                .replacingOccurrences(of: "iphonesimulator", with: "iOS")
                .replacingOccurrences(of: "watchsimulator", with: "watchOS")
                .replacingOccurrences(of: "appletvsimulator", with: "tvOS")
                .replacingOccurrences(of: "xrsimulator", with: "visionOS")
            return Runtime(
                id: id,
                identifier: r["runtimeIdentifier"] as? String ?? "",
                name: "\(platform) \(r["version"] as? String ?? "")".trimmingCharacters(in: .whitespaces),
                bytes: (r["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                deletable: r["deletable"] as? Bool ?? false,
                lastUsed: (r["lastUsedAt"] as? String).flatMap(iso.date(from:))
            )
        }
    }

    static func scan(home: URL, now: Date = .now) async -> ProbeResult {
        guard let xcrun = Shell.which("xcrun"),
              let list = try? await Shell.run(xcrun, ["simctl", "list", "devices", "--json"], timeout: 30),
              list.ok else {
            return ProbeResult(notes: [String(localized: "Simuladores: o Xcode (simctl) não respondeu.")])
        }
        let devices = parseDevices(Data(list.stdout.utf8))
        var items: [DevItem] = []

        // Pasta do aparelho = pai do dataPath (…/Devices/<udid>/data).
        func size(_ d: Device) -> Int64 {
            d.dataPath.map { Scanner.directorySize($0.deletingLastPathComponent()) } ?? 0
        }

        let unavailable = devices.filter { !$0.isAvailable }
        if !unavailable.isEmpty {
            items.append(DevItem(
                id: "sim:unavailable", category: .simulators,
                title: String(localized: "\(unavailable.count) simuladores indisponíveis"),
                detail: String(localized: "De runtimes que não estão mais instalados."),
                bytes: unavailable.reduce(0) { $0 + size($1) },
                safety: .safe, reason: String(localized: "Não podem mais ser abertos."),
                action: .command(tool: "xcrun", arguments: ["simctl", "delete", "unavailable"])
            ))
        }

        for d in devices where d.isAvailable && d.state == "Shutdown" {
            let days = DevFormat.daysAgo(d.lastBooted, now: now)
            guard days.map({ $0 > staleDays }) ?? true else { continue }
            let bytes = size(d)
            guard bytes > 50_000_000 else { continue }
            items.append(DevItem(
                id: "sim:\(d.udid)", category: .simulators,
                title: "\(d.name) · \(runtimeName(d.runtime))",
                detail: d.udid, path: d.dataPath, bytes: bytes, lastActivity: d.lastBooted,
                safety: .review,
                reason: days.map { String(localized: "Não é aberto há \($0) dias; apaga apps e dados de teste dele.") }
                    ?? String(localized: "Nunca foi aberto; apaga apps e dados de teste dele."),
                action: .command(tool: "xcrun", arguments: ["simctl", "delete", d.udid])
            ))
        }

        if let rt = try? await Shell.run(xcrun, ["simctl", "runtime", "list", "-j"], timeout: 30), rt.ok {
            let usedRuntimes = Set(devices.filter(\.isAvailable).map(\.runtime))
            for r in parseRuntimes(Data(rt.stdout.utf8)) where r.deletable && r.bytes > 0 {
                let inUse = usedRuntimes.contains(r.identifier)
                items.append(DevItem(
                    id: "sim-rt:\(r.id)", category: .simulators, title: String(localized: "Runtime \(r.name)"),
                    detail: r.identifier, bytes: r.bytes, lastActivity: r.lastUsed, safety: .review,
                    reason: inUse
                        ? String(localized: "Há simuladores usando este runtime; eles ficam indisponíveis.")
                        : String(localized: "Nenhum simulador usa este runtime; o Xcode baixa de novo se precisar."),
                    action: .command(tool: "xcrun", arguments: ["simctl", "runtime", "delete", r.id])
                ))
            }
        }
        return ProbeResult(items: items)
    }

    static func runtimeName(_ identifier: String) -> String {
        identifier
            .replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
            .replacingOccurrences(of: "-", with: " ")
    }
}
