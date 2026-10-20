import AppKit
import BorrachaCore
import SwiftUI

/// O que o Borracha aprendeu com você: tudo local, legível e sob o seu controle.
struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false

    var body: some View {
        let memory = model.memory
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !memory.isAvailable {
                    unavailable
                } else {
                    if !memory.noticeAcknowledged { MemoryNotice() }
                    statusCard
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 16, alignment: .top)], spacing: 16) {
                        sourcesCard
                        foldersCard
                        rulesCard
                        autoRulesCard
                        activityCard
                        appsCard
                    }
                    actionsRow
                }
            }
            .padding(28)
        }
        .task {
            // Atualiza enquanto a tela está aberta.
            while !Task.isCancelled {
                await model.memory.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog("Esquecer tudo o que o Borracha aprendeu?", isPresented: $confirmForget) {
            Button("Esquecer tudo", role: .destructive) { model.memory.forgetAll() }
        } message: {
            Text("Apaga eventos, regras e o uso de apps. As preferências (fontes e pastas) ficam. Não dá para desfazer.")
        }
    }

    // MARK: Cabeçalho

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Memória").font(.largeTitle.weight(.bold))
            Text("O que o Borracha aprendeu com você. Fica só neste Mac, em metadados: nunca o conteúdo nem o nome dos arquivos.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var unavailable: some View {
        Card(padding: 20) {
            Label("Não foi possível abrir o banco da memória", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold)).foregroundStyle(Theme.care)
            Text("O Borracha segue funcionando, só não aprende. Veja se a pasta ~/Library/Application Support/Borracha pode ser gravada.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Status

    private var statusCard: some View {
        let memory = model.memory
        let eventsText = memory.totalEvents == 1 ? String(localized: "1 evento") : String(localized: "\(memory.totalEvents) eventos")
        let rulesText = memory.rules.count == 1 ? String(localized: "1 regra") : String(localized: "\(memory.rules.count) regras")
        return Card(padding: 20) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: memory.isLearning ? "brain.head.profile" : "pause.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(memory.isLearning ? Theme.safe : Theme.review)
                VStack(alignment: .leading, spacing: 3) {
                    Text(memory.isPaused ? LocalizedStringKey("Aprendizado pausado")
                         : memory.isLearning ? LocalizedStringKey("Aprendendo com você")
                         : LocalizedStringKey("Todas as fontes estão desligadas"))
                        .font(.title3.weight(.semibold))
                    Text("\(eventsText) · \(rulesText) · \(memory.databaseBytes.formattedBytes) no disco")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(memory.isPaused ? LocalizedStringKey("Retomar") : LocalizedStringKey("Pausar tudo")) { memory.setPaused(!memory.isPaused) }
                    .buttonStyle(.pill)
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.caption2)
                Text("Nada sai do Mac. Os eventos expiram em \(MemoryStore.eventRetentionDays) dias; o que foi aprendido fica até você apagar.")
                Spacer()
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([MemoryStore.defaultURL]) }
                    .buttonStyle(.link)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Fontes

    private var sourcesCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            GroupLabel("Fontes", icon: "switch.2")
            ForEach(MemorySource.allCases, id: \.self) { source in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: source.icon).frame(width: 22).foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.label).font(.callout.weight(.semibold))
                        Text(source.detail).font(.caption).foregroundStyle(.secondary)
                        Text(Self.countText(for: source, memory: memory))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Toggle(source.label, isOn: .init(
                        get: { memory.enabled[source] ?? true },
                        set: { memory.setEnabled(source, $0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }
        }
    }

    private var foldersCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            HStack {
                GroupLabel("Pastas observadas", icon: "folder.badge.gearshape")
                Spacer()
                Button("Adicionar pasta…", systemImage: "plus") { addFolder() }
                    .buttonStyle(.pill).controlSize(.small)
            }
            Text("O Borracha vê onde você salva e para onde move arquivos nestas pastas.")
                .font(.caption).foregroundStyle(.secondary)
            if memory.watched.isEmpty {
                Text("Nenhuma pasta. Sem pastas, só o Lixo e as suas escolhas no Borracha são aprendidos.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(memory.watched, id: \.self) { folder in
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(Theme.accentText).frame(width: 20)
                    Text(folder.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                        .font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Parar de observar", systemImage: "minus.circle") { memory.removeWatchedFolder(folder) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Parar de observar esta pasta")
                }
            }
        }
    }

    private static func countText(for source: MemorySource, memory: MemoryModel) -> String {
        if source == .apps {
            let count = memory.topApps.count
            return count == 1 ? String(localized: "1 app registrado") : String(localized: "\(count) apps registrados")
        }
        let count = memory.counts[source] ?? 0
        return count == 1 ? String(localized: "1 evento") : String(localized: "\(count) eventos")
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Observar")
        panel.message = String(localized: "Escolha uma pasta para o Borracha observar")
        if panel.runModal() == .OK, let url = panel.url { model.memory.addWatchedFolder(url) }
    }

    // MARK: O que aprendi

    private var rulesCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            GroupLabel("O que aprendi", icon: "lightbulb")
            if memory.rules.isEmpty {
                Text("Ainda nada. Uma regra aparece depois que um padrão se repete \(MemoryStore.minimumEvidence) vezes, o que costuma levar alguns dias de uso.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(memory.rules) { rule in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: Self.icon(forRule: rule.kind)).frame(width: 22).foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.displayText).font(.callout).fixedSize(horizontal: false, vertical: true)
                            .opacity(rule.enabled ? 1 : 0.45)
                        Text("visto \(rule.evidence) vezes · confiança \(Self.confidence(rule.confidence))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Usar esta regra", isOn: .init(get: { rule.enabled }, set: { memory.setRuleEnabled(rule, $0) }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    Button("Apagar regra", systemImage: "trash") { memory.deleteRule(rule) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// O que o Borracha faz sozinho porque a pessoa pediu ("Sempre fazer isso").
    private var autoRulesCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            GroupLabel("Faz sozinho", icon: "bolt")
            if memory.autoRules.isEmpty && memory.mutedTopics.isEmpty {
                Text("Nada automático. Quando o Borracha sugerir algo que você sempre faz, o botão \"Sempre fazer isso\" liga uma regra aqui. Tudo que ele fizer sozinho aparece no Histórico, com Desfazer.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(memory.autoRules) { rule in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bolt").frame(width: 22).foregroundStyle(Theme.accentText)
                    Text(rule.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        .opacity(rule.enabled ? 1 : 0.45)
                    Spacer()
                    Toggle("Ligada", isOn: .init(get: { rule.enabled }, set: { memory.setAutoRule(rule.id, enabled: $0) }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    Button("Apagar regra", systemImage: "trash") { memory.deleteAutoRule(rule.id) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            ForEach(memory.mutedTopics.sorted(), id: \.self) { topic in
                HStack(spacing: 12) {
                    Image(systemName: "eye.slash").frame(width: 22).foregroundStyle(.secondary)
                    Text("Nunca sugerir: \(topic)").font(.callout)
                    Spacer()
                    Button("Voltar a sugerir") { memory.unmute(topic) }.buttonStyle(.pill).controlSize(.small)
                }
            }
        }
    }

    static func icon(forRule kind: String) -> String {
        switch kind {
        case "salva": "folder.badge.plus"
        case "apaga": "trash"
        case "ignora": "eye.slash"
        case "hábito": "calendar"
        default: "lightbulb"
        }
    }

    static func confidence(_ value: Double) -> String {
        value >= 0.7 ? String(localized: "alta") : value >= 0.4 ? String(localized: "média") : String(localized: "baixa")
    }

    // MARK: Atividade

    private var activityCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            GroupLabel("Atividade recente", icon: "clock.arrow.circlepath")
            if memory.events.isEmpty {
                Text("Nada registrado ainda. Salve, mova ou apague um arquivo nas pastas observadas e ele aparece aqui, só com o tipo e a pasta.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(memory.events) { event in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: event.source.icon).frame(width: 18).foregroundStyle(.secondary)
                    Text(event.summary).font(.callout).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(event.date.formatted(.relative(presentation: .named)))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Apps

    private var appsCard: some View {
        let memory = model.memory
        return Card(padding: 20) {
            GroupLabel("Apps que você mais usa", icon: "app.badge.checkmark")
            Text("Tempo em primeiro plano nos últimos 14 dias.").font(.caption).foregroundStyle(.secondary)
            if memory.topApps.isEmpty {
                Text("Ainda sem dados.").font(.callout).foregroundStyle(.secondary)
            }
            let largest = max(memory.topApps.first?.seconds ?? 1, 1)
            ForEach(memory.topApps, id: \.app) { usage in
                HStack(spacing: 10) {
                    AppIcon(name: usage.app)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(usage.app).lineLimit(1)
                            Spacer()
                            Text(Self.duration(usage.seconds)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        GeometryReader { geo in
                            Capsule().fill(Theme.accent.opacity(0.75))
                                .frame(width: max(4, geo.size.width * usage.seconds / largest))
                        }
                        .frame(height: 5)
                    }
                }
            }
        }
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? String(localized: "\(minutes / 60) h \(minutes % 60) min") : String(localized: "\(max(minutes, 1)) min")
    }

    // MARK: Exportar, importar, esquecer

    private var actionsRow: some View {
        HStack(spacing: 10) {
            Button("Exportar…", systemImage: "square.and.arrow.up") { export() }.buttonStyle(.pill)
            Button("Importar…", systemImage: "square.and.arrow.down") { importFile() }.buttonStyle(.pill)
            Spacer()
            Button("Esquecer tudo", systemImage: "trash") { confirmForget = true }
                .buttonStyle(.pill).foregroundStyle(Theme.care)
        }
    }

    private func export() {
        Task {
            guard let data = await model.memory.exportData() else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "memoria-borracha.json"
            panel.allowedContentTypes = [.json]
            if panel.runModal() == .OK, let url = panel.url { try? data.write(to: url) }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = String(localized: "Escolha uma exportação da memória do Borracha")
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            model.memory.importData(data)
        }
    }
}

/// O aviso da primeira vez: o aprendizado vem ligado, e a pessoa decide ficar ou desligar.
struct MemoryNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(padding: 20) {
            Label("O Borracha aprende com o que você faz", systemImage: "brain.head.profile")
                .font(.headline).foregroundStyle(Theme.accentText)
            Text("Para sugerir melhor, ele observa onde você salva e move arquivos, o que manda para o Lixo, o que aceita ou desfaz nas sugestões e quanto tempo cada app fica aberto. Guarda só tipo de arquivo, pasta e site de origem, nunca o conteúdo nem o nome. Tudo fica neste Mac, sem rede, e você pode ver, pausar, exportar ou apagar a qualquer hora na tela Memória.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Entendi") { model.memory.acknowledgeNotice() }.buttonStyle(.accent)
                Button("Desligar o aprendizado") { model.memory.turnOff() }.buttonStyle(.pill)
                if model.section != .memory {
                    Spacer()
                    Button("Ver o que guarda") { model.section = .memory }.buttonStyle(.link)
                }
            }
        }
    }
}

extension MemoryEvent {
    /// Uma frase curta e legível do que aconteceu, sem nomes de arquivo.
    var summary: String {
        let type = ext.isEmpty ? String(localized: "arquivo") : String(localized: "arquivo .\(ext)")
        let from = folder.isEmpty ? "" : String(localized: " de \(folder)")
        switch kind {
        case "created":
            return String(localized: "Novo \(type) em \(folder)")
                + (origin.isEmpty ? "" : String(localized: ", baixado de \(origin)"))
                + (sizeBand.isEmpty ? "" : " (\(sizeBand))")
        case "moved":
            return String(localized: "\(type.capitalizedFirst) movido\(from) para \(toFolder)")
        case "trashed":
            return String(localized: "\(type.capitalizedFirst) foi para o Lixo\(from)")
        case "left":
            return String(localized: "\(type.capitalizedFirst) saiu de \(folder)")
        case "accepted":
            return String(localized: "Você aceitou: \(detail)") + (ext.isEmpty ? "" : " (.\(ext))")
        case "undone":
            return String(localized: "Você desfez: \(detail)") + (ext.isEmpty ? "" : " (.\(ext))")
        case "ignored":
            return String(localized: "Você ignorou uma sugestão sobre \(detail)")
        default:
            return kind
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
