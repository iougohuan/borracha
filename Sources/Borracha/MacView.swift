import BorrachaCore
import SwiftUI

// MARK: - Componentes visuais

/// Anel de progresso com conteúdo no centro.
struct RingGauge<Center: View>: View {
    let fraction: Double
    var tint: Color = Theme.accent
    var lineWidth: CGFloat = 14
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0.003), 1))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: fraction)
            center
        }
    }
}

/// Anel pequeno em valor absoluto: o número no centro, o título com ícone e o total embaixo.
struct MiniRing: View {
    let icon: String
    let title: String
    let fraction: Double?
    let value: String
    let unit: String
    let detail: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(spacing: 6) {
            RingGauge(fraction: fraction ?? 0, tint: tint, lineWidth: 6) {
                VStack(spacing: 0) {
                    Text(value).font(.system(size: 15, weight: .bold)).monospacedDigit()
                    Text(unit).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 68, height: 68)
            VStack(spacing: 1) {
                Label(title, systemImage: icon).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Text(detail).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value) \(unit), \(detail)")
    }
}

/// Disco, memória e CPU em anéis, sempre em valores absolutos (GB e núcleos).
struct MacRings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let monitor = model.monitor
        let disk = monitor.disk?.available.compactParts
        let memory = monitor.memory?.used.compactParts
        HStack(spacing: 4) {
            MiniRing(icon: "internaldrive", title: String(localized: "Disco"), fraction: monitor.disk?.usedFraction,
                     value: disk?.value ?? "—", unit: disk.map { String(localized: "\($0.unit) livres") } ?? "",
                     detail: monitor.disk.map { String(localized: "de \($0.total.formattedBytes)") } ?? "",
                     tint: MacPalette.level(monitor.disk?.usedFraction ?? 0))
            MiniRing(icon: "memorychip", title: String(localized: "Memória"), fraction: monitor.memory?.usedFraction,
                     value: memory?.value ?? "—", unit: memory.map { String(localized: "\($0.unit) em uso") } ?? "",
                     detail: monitor.memory.map { String(localized: "de \($0.total.formattedBytes)") } ?? "",
                     tint: monitor.memory.map { MacPalette.color(for: $0.pressure) } ?? Theme.accent)
            MiniRing(icon: "cpu", title: "CPU", fraction: monitor.cpu,
                     value: monitor.busyCores.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—",
                     unit: String(localized: "núcleos"), detail: String(localized: "de \(monitor.cores)"),
                     tint: MacPalette.level(monitor.cpu ?? 0))
        }
    }
}

extension Int64 {
    /// "42,7" e "GB" separados, para o centro dos anéis.
    var compactParts: (value: String, unit: String) {
        let v = Double(self)
        let (n, unit): (Double, String) = v >= 1e12 ? (v / 1e12, "TB") : v >= 1e9 ? (v / 1e9, "GB")
            : v >= 1e6 ? (v / 1e6, "MB") : (v / 1e3, "kB")
        let digits = (unit == "GB" || unit == "TB") && n < 100 ? 1 : 0
        return (n.formatted(.number.precision(.fractionLength(digits))), unit)
    }
}

/// Título de um grupo: ícone + rótulo em mono versal.
struct GroupLabel: View {
    let icon: String
    let text: String

    init(_ text: LocalizedStringResource, icon: String) {
        self.text = String(localized: text)
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accentText)
            MonoLabel(text)
        }
    }
}

/// Ícone real do app (ou um símbolo, para processos sem .app).
@MainActor
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]
    private static var misses = Set<String>()

    static func icon(for name: String) -> NSImage? {
        if let hit = cache[name] { return hit }
        if misses.contains(name) { return nil }
        var image = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.icon
        if image == nil {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications"] {
                let path = "\(folder)/\(name).app"
                if FileManager.default.fileExists(atPath: path) { image = NSWorkspace.shared.icon(forFile: path); break }
            }
        }
        if let image { cache[name] = image } else { misses.insert(name) }
        return image
    }

    static func symbol(for name: String) -> String {
        switch name {
        case "Claude Code": "terminal"
        case "Node.js": "chevron.left.forwardslash.chevron.right"
        case "Máquina virtual", "Docker": "shippingbox"
        case "kernel_task", "WindowServer": "gearshape.2"
        default: "app.dashed"
        }
    }
}

struct AppIcon: View {
    let name: String

    var body: some View {
        Group {
            if let image = AppIconCache.icon(for: name) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: AppIconCache.symbol(for: name))
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

struct BarSegment: Identifiable {
    let id: String
    let label: String
    let bytes: Int64
    let color: Color
    let icon: String
}

/// Barra empilhada com legenda embaixo.
struct SegmentedBar: View {
    let segments: [BarSegment]
    var height: CGFloat = 12
    var showsLegend = true

    var body: some View {
        let total = max(Double(segments.reduce(0) { $0 + $1.bytes }), 1)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: max(geo.size.width * Double(segment.bytes) / total - 2, segment.bytes > 0 ? 3 : 0))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: height)
            .clipShape(.capsule)
            .background(Color.primary.opacity(0.06), in: .capsule)
            .animation(.easeOut(duration: 0.6), value: segments.map(\.bytes))

            if showsLegend {
                FlowLayout(spacing: 14) {
                    ForEach(segments) { segment in
                        HStack(spacing: 6) {
                            Image(systemName: segment.icon)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(segment.color == MacPalette.free ? Color.secondary : segment.color)
                                .frame(width: 14)
                            Text(LocalizedStringKey(segment.label)).foregroundStyle(.secondary)
                            Text(segment.bytes.formattedBytes).monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.map { "\(String(localized: String.LocalizationValue($0.label))) \($0.bytes.formattedBytes)" }.joined(separator: ", "))
    }
}

/// Gráfico de linha dos últimos minutos (valores de 0 a 1).
struct Sparkline: View {
    let values: [Double]
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let points = Self.points(values, in: geo.size)
            ZStack {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points.last!.x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(MacMonitor.historyLength - 1)
        let startX = size.width - step * CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            CGPoint(x: startX + step * CGFloat(index), y: size.height * (1 - min(max(value, 0), 1)))
        }
    }
}

enum MacPalette {
    static let app = Theme.accent
    static let wired = Color.purple
    static let compressed = Theme.review
    static let cached = Color.gray.opacity(0.65)
    static let free = Color.primary.opacity(0.12)
    static let used = Theme.accent
    static let purgeable = Theme.review.opacity(0.85)

    /// Verde até 70%, âmbar até 85% e vermelho acima disso.
    static func level(_ fraction: Double) -> Color {
        fraction > 0.85 ? Theme.care : fraction > 0.70 ? Theme.review : Theme.safe
    }

    static func color(for pressure: MemoryStats.Pressure) -> Color {
        switch pressure {
        case .normal: Theme.safe
        case .warning: Theme.review
        case .critical: Theme.care
        }
    }

    static func label(for pressure: MemoryStats.Pressure) -> String {
        switch pressure {
        case .normal: String(localized: "Pressão normal")
        case .warning: String(localized: "Pressão de atenção")
        case .critical: String(localized: "Pressão crítica")
        }
    }
}

// MARK: - Tela

struct MacView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let monitor = model.monitor
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(monitor)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16, alignment: .top)], spacing: 16) {
                    diskCard(monitor)
                    memoryCard(monitor)
                    cpuCard(monitor)
                    if let battery = monitor.battery { batteryCard(battery) }
                    iCloudCard(monitor)
                    appsCard(monitor)
                }
            }
            .padding(28)
        }
        .onAppear { monitor.acquire() }
        .onDisappear { monitor.release() }
    }

    private func header(_ monitor: MacMonitor) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Mac").font(.largeTitle.weight(.bold))
            Text([monitor.machine, "macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)"]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Disco

    private func diskCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            GroupLabel("Disco", icon: "internaldrive")
            if let disk = monitor.disk {
                HStack(spacing: 22) {
                    RingGauge(fraction: disk.usedFraction, tint: MacPalette.level(disk.usedFraction), lineWidth: 16) {
                        VStack(spacing: 0) {
                            Text(disk.available.formattedBytes).font(.title3.weight(.bold)).monospacedDigit()
                            Text("livres").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 140, height: 140)
                    VStack(alignment: .leading, spacing: 8) {
                        statRow("Usado", disk.usedNotPurgeable.formattedBytes, MacPalette.used, icon: "internaldrive.fill")
                        statRow("Purgável", disk.purgeable.formattedBytes, MacPalette.purgeable, icon: "arrow.triangle.2.circlepath")
                        statRow("Livre", disk.available.formattedBytes, Color.secondary, icon: "tray")
                        Text("de \(disk.total.formattedBytes)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                SegmentedBar(segments: [
                    BarSegment(id: "used", label: "Usado", bytes: disk.usedNotPurgeable, color: MacPalette.used, icon: "internaldrive.fill"),
                    BarSegment(id: "purge", label: "Purgável", bytes: disk.purgeable, color: MacPalette.purgeable, icon: "arrow.triangle.2.circlepath"),
                    BarSegment(id: "free", label: "Livre", bytes: disk.available, color: MacPalette.free, icon: "tray"),
                ], showsLegend: false)
                Text("Purgável é espaço que o macOS libera sozinho se precisar (caches e arquivos do iCloud já na nuvem).")
                    .font(.caption).foregroundStyle(.secondary)
                if let dev = model.dev.report, dev.reclaimableBytes > 0 {
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("O Borracha pode liberar até \(dev.reclaimableBytes.formattedBytes)")
                                .font(.callout.weight(.semibold))
                            Text("\(dev.safeBytes.formattedBytes) são seguros").font(.caption).foregroundStyle(Theme.safe)
                        }
                        Spacer()
                        Button("Ver o que liberar") { model.section = .dev }
                            .buttonStyle(PillButtonStyle())
                    }
                }
            } else {
                loading
            }
        }
    }

    // MARK: Memória

    private func memoryCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            HStack {
                GroupLabel("Memória", icon: "memorychip")
                Spacer()
                if let memory = monitor.memory {
                    pressureBadge(memory.pressure)
                }
            }
            if let memory = monitor.memory {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(memory.used.formattedBytes).font(.system(size: 30, weight: .bold)).monospacedDigit()
                    Text("de \(memory.total.formattedBytes) em uso").foregroundStyle(.secondary)
                }
                SegmentedBar(segments: [
                    BarSegment(id: "app", label: "Apps", bytes: memory.app, color: MacPalette.app, icon: "macwindow"),
                    BarSegment(id: "wired", label: "Fixa", bytes: memory.wired, color: MacPalette.wired, icon: "lock.fill"),
                    BarSegment(id: "comp", label: "Comprimida", bytes: memory.compressed, color: MacPalette.compressed, icon: "rectangle.compress.vertical"),
                    BarSegment(id: "cache", label: "Cache", bytes: memory.cached, color: MacPalette.cached, icon: "doc.on.doc.fill"),
                    BarSegment(id: "free", label: "Livre", bytes: memory.free, color: MacPalette.free, icon: "tray"),
                ])
                if memory.swapTotal > 0 {
                    let fraction = Double(memory.swapUsed) / Double(memory.swapTotal)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Swap (disco usado como memória)", systemImage: "arrow.up.arrow.down")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(memory.swapUsed.formattedBytes) de \(memory.swapTotal.formattedBytes)")
                                .font(.caption).monospacedDigit()
                        }
                        ProgressView(value: min(fraction, 1)).tint(MacPalette.level(fraction))
                    }
                }
                if memory.pressure != .normal || memory.swapUsed > 4_000_000_000 {
                    Label("O Mac está apertado de memória e usando o disco como apoio. Feche os apps mais pesados abaixo para voltar a ficar fluido.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(MacPalette.color(for: memory.pressure == .normal ? .warning : memory.pressure))
                }
                Sparkline(values: monitor.memoryHistory, tint: MacPalette.color(for: memory.pressure))
                    .frame(height: 46)
                Text("Uso da memória nos últimos 2 minutos").font(.caption2).foregroundStyle(.secondary)
            } else {
                loading
            }
        }
    }

    private func pressureBadge(_ pressure: MemoryStats.Pressure) -> some View {
        let color = MacPalette.color(for: pressure)
        return Label(MacPalette.label(for: pressure), systemImage: pressure == .normal ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
    }

    // MARK: CPU

    private func cpuCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            GroupLabel("Processador", icon: "cpu")
            HStack(spacing: 22) {
                RingGauge(fraction: monitor.cpu ?? 0, tint: MacPalette.level(monitor.cpu ?? 0), lineWidth: 12) {
                    VStack(spacing: 0) {
                        Text(monitor.busyCores.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                            .font(.title3.weight(.bold)).monospacedDigit()
                        Text("de \(monitor.cores) núcleos").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Núcleos ocupados nos últimos 2 minutos", systemImage: "chart.xyaxis.line")
                        .font(.caption2).foregroundStyle(.secondary)
                    Sparkline(values: monitor.cpuHistory, tint: Theme.accent).frame(height: 60)
                }
            }
        }
    }

    // MARK: Bateria

    private func batteryCard(_ battery: BatteryStats) -> some View {
        Card(padding: 20) {
            HStack {
                GroupLabel("Bateria", icon: Self.batterySymbol(battery))
                Spacer()
                Label(battery.isCharging ? LocalizedStringKey("Carregando") : battery.isPluggedIn ? LocalizedStringKey("Na tomada") : LocalizedStringKey("Na bateria"),
                      systemImage: battery.isCharging ? "bolt.fill" : battery.isPluggedIn ? "powerplug.fill" : "battery.50")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Valores absolutos em mAh; sem leitura (Macs sem esse dado), cai para o nível de carga.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let current = battery.currentMah {
                    Text("\(current.formatted()) mAh").font(.system(size: 30, weight: .bold)).monospacedDigit()
                    if let max = battery.maxMah { Text("de \(max.formatted()) mAh").foregroundStyle(.secondary) }
                } else {
                    Text("\(battery.level)%").font(.system(size: 30, weight: .bold)).monospacedDigit()
                }
            }
            ProgressView(value: Double(battery.level) / 100)
                .tint(battery.level <= 20 && !battery.isCharging ? Theme.care : Theme.safe)
            FlowLayout(spacing: 18) {
                if let minutes = battery.minutesRemaining {
                    batteryFact(icon: "clock", value: Self.duration(minutes),
                                label: battery.isCharging ? LocalizedStringKey("para carregar") : LocalizedStringKey("restantes"))
                }
                if let max = battery.maxMah, let design = battery.designMah {
                    batteryFact(icon: "heart.fill", value: String(localized: "\(max.formatted()) de \(design.formatted()) mAh"),
                                label: "capacidade máxima hoje, e a de fábrica")
                }
                if let cycles = battery.cycleCount {
                    batteryFact(icon: "arrow.triangle.2.circlepath", value: "\(cycles)", label: "ciclos de carga")
                }
            }
        }
    }

    private func batteryFact(icon: String, value: String, label: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.accentText).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    static func batterySymbol(_ battery: BatteryStats) -> String {
        if battery.isCharging { return "battery.100.bolt" }
        switch battery.level {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    // MARK: iCloud

    private func iCloudCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            HStack {
                GroupLabel("iCloud", icon: monitor.icloud?.driveEnabled == false ? "icloud.slash" : "icloud")
                Spacer()
                if monitor.isReadingICloud { ProgressView().controlSize(.small) }
                else { Button("Medir de novo", systemImage: "arrow.clockwise") { monitor.refreshICloud() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Medir de novo") }
            }
            if let icloud = monitor.icloud {
                if !icloud.accountSignedIn {
                    Text("Nenhuma conta iCloud conectada neste Mac").font(.callout.weight(.semibold))
                    Text("Entre com o seu Apple ID nos Ajustes do Sistema para sincronizar arquivos e fotos.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !icloud.driveEnabled {
                    Label("iCloud Drive desligado neste Mac", systemImage: "icloud.slash")
                        .font(.callout.weight(.semibold))
                    Text("Nenhum arquivo desta pasta pessoal é sincronizado pelo iCloud Drive, então ele não ocupa nem libera espaço aqui.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !icloud.readable {
                    Label("Sem permissão para ler o iCloud Drive", systemImage: "lock.shield")
                        .font(.callout.weight(.semibold))
                    Text("Ative o Acesso Total ao Disco para o Borracha medir o iCloud Drive.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(icloud.totalBytes.formattedBytes).font(.system(size: 30, weight: .bold)).monospacedDigit()
                        Text("no iCloud Drive").foregroundStyle(.secondary)
                    }
                    SegmentedBar(segments: [
                        BarSegment(id: "local", label: "Baixado neste Mac", bytes: icloud.localBytes, color: MacPalette.used, icon: "arrow.down.circle.fill"),
                        BarSegment(id: "cloud", label: "Só na nuvem", bytes: icloud.cloudOnlyBytes, color: Color.cyan.opacity(0.7), icon: "icloud.fill"),
                    ])
                    Text("\(icloud.localFiles) arquivos no disco · \(icloud.cloudOnlyFiles) só na nuvem (não ocupam espaço)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let photos = icloud.photosLibraryBytes {
                    Divider()
                    HStack {
                        Label("Biblioteca de Fotos neste Mac", systemImage: "photo.on.rectangle")
                            .font(.callout)
                        Spacer()
                        Text(photos.formattedBytes).monospacedDigit()
                    }
                }
                if !icloud.driveEnabled || !icloud.accountSignedIn {
                    Button("Abrir ajustes do iCloud") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")!)
                    }
                    .buttonStyle(PillButtonStyle())
                }
                Text("O total do seu plano (5 GB, 200 GB…) só aparece nos Ajustes do Sistema: a Apple não deixa outros apps lerem isso.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                loading
            }
        }
    }

    // MARK: Apps

    private func appsCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            GroupLabel("Quem mais usa memória", icon: "square.stack.3d.up")
            if monitor.topApps.isEmpty {
                loading
            } else {
                let largest = Double(max(monitor.topApps.first?.bytes ?? 1, 1))
                ForEach(monitor.topApps) { app in
                    HStack(spacing: 10) {
                        AppIcon(name: app.name)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(app.name).lineLimit(1)
                                if app.processes > 1 {
                                    Text("\(app.processes) processos").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(app.bytes.formattedBytes).monospacedDigit()
                            }
                            .font(.callout)
                            GeometryReader { geo in
                                Capsule().fill(Theme.accent.opacity(0.75))
                                    .frame(width: max(4, geo.size.width * Double(app.bytes) / largest))
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
        }
    }

    // MARK: Auxiliares

    private func statRow(_ label: LocalizedStringKey, _ value: String, _ color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color).frame(width: 16)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.callout)
        .frame(maxWidth: 220)
    }

    private var loading: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Lendo…").foregroundStyle(.secondary)
        }
    }
}
