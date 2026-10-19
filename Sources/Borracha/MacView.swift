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

/// Anel pequeno com título, para a Visão geral e o popover.
struct MiniRing: View {
    let title: String
    let fraction: Double?
    let value: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(spacing: 6) {
            RingGauge(fraction: fraction ?? 0, tint: tint, lineWidth: 6) {
                Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }
            .frame(width: 54, height: 54)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct BarSegment: Identifiable {
    let id: String
    let label: String
    let bytes: Int64
    let color: Color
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
                            Circle().fill(segment.color).frame(width: 8, height: 8)
                            Text(segment.label).foregroundStyle(.secondary)
                            Text(segment.bytes.formattedBytes).monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.map { "\($0.label) \($0.bytes.formattedBytes)" }.joined(separator: ", "))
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
        case .normal: "Pressão normal"
        case .warning: "Pressão de atenção"
        case .critical: "Pressão crítica"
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
            MonoLabel("Disco")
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
                        statRow("Usado", disk.usedNotPurgeable.formattedBytes, MacPalette.used)
                        statRow("Purgável", disk.purgeable.formattedBytes, MacPalette.purgeable)
                        statRow("Livre", disk.available.formattedBytes, MacPalette.free)
                        Text("de \(disk.total.formattedBytes)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                SegmentedBar(segments: [
                    BarSegment(id: "used", label: "Usado", bytes: disk.usedNotPurgeable, color: MacPalette.used),
                    BarSegment(id: "purge", label: "Purgável", bytes: disk.purgeable, color: MacPalette.purgeable),
                    BarSegment(id: "free", label: "Livre", bytes: disk.available, color: MacPalette.free),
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
                MonoLabel("Memória")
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
                    BarSegment(id: "app", label: "Apps", bytes: memory.app, color: MacPalette.app),
                    BarSegment(id: "wired", label: "Fixa", bytes: memory.wired, color: MacPalette.wired),
                    BarSegment(id: "comp", label: "Comprimida", bytes: memory.compressed, color: MacPalette.compressed),
                    BarSegment(id: "cache", label: "Cache", bytes: memory.cached, color: MacPalette.cached),
                    BarSegment(id: "free", label: "Livre", bytes: memory.free, color: MacPalette.free),
                ])
                if memory.swapTotal > 0 {
                    let fraction = Double(memory.swapUsed) / Double(memory.swapTotal)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Swap (disco usado como memória)").font(.caption).foregroundStyle(.secondary)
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
        return Text(MacPalette.label(for: pressure))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
    }

    // MARK: CPU

    private func cpuCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            MonoLabel("Processador")
            HStack(spacing: 22) {
                RingGauge(fraction: monitor.cpu ?? 0, tint: MacPalette.level(monitor.cpu ?? 0), lineWidth: 12) {
                    Text(monitor.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                        .font(.title3.weight(.bold)).monospacedDigit()
                }
                .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Sparkline(values: monitor.cpuHistory, tint: Theme.accent).frame(height: 60)
                    Text("Uso nos últimos 2 minutos").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Bateria

    private func batteryCard(_ battery: BatteryStats) -> some View {
        Card(padding: 20) {
            HStack {
                MonoLabel("Bateria")
                Spacer()
                Label(battery.isCharging ? "Carregando" : battery.isPluggedIn ? "Na tomada" : "Na bateria",
                      systemImage: battery.isCharging ? "bolt.fill" : battery.isPluggedIn ? "powerplug.fill" : "battery.50")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(battery.level)%").font(.system(size: 30, weight: .bold)).monospacedDigit()
                if let minutes = battery.minutesRemaining {
                    Text(battery.isCharging ? "para carregar: \(Self.duration(minutes))" : "restantes: \(Self.duration(minutes))")
                        .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: Double(battery.level) / 100)
                .tint(battery.level <= 20 && !battery.isCharging ? Theme.care : Theme.safe)
            HStack(spacing: 20) {
                if let health = battery.healthPercent {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(health)%").font(.callout.weight(.semibold)).monospacedDigit()
                        Text("saúde da bateria").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let cycles = battery.cycleCount {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(cycles)").font(.callout.weight(.semibold)).monospacedDigit()
                        Text("ciclos de carga").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    // MARK: iCloud

    private func iCloudCard(_ monitor: MacMonitor) -> some View {
        Card(padding: 20) {
            HStack {
                MonoLabel("iCloud")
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
                        BarSegment(id: "local", label: "Baixado neste Mac", bytes: icloud.localBytes, color: MacPalette.used),
                        BarSegment(id: "cloud", label: "Só na nuvem", bytes: icloud.cloudOnlyBytes, color: Color.cyan.opacity(0.7)),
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
            MonoLabel("Quem mais usa memória")
            if monitor.topApps.isEmpty {
                loading
            } else {
                let largest = Double(max(monitor.topApps.first?.bytes ?? 1, 1))
                ForEach(monitor.topApps) { app in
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

    // MARK: Auxiliares

    private func statRow(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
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
