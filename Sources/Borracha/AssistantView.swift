import BorrachaCore
import SwiftUI

/// Chat com a IA da própria pessoa (modelo local no Mac ou Claude Code), com cartão de plano revisável.
struct AssistantView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var inputFocused: Bool
    @State private var confirmPlan: UUID?

    var body: some View {
        let assistant = model.assistant
        VStack(spacing: 0) {
            header
            Divider()
            switch assistant.status {
            case .notInstalled:
                setup(title: String(localized: "Instale o Claude Code para conversar"),
                      text: String(localized: "O Borracha usa o Claude Code que você instala e no qual você entra com a sua conta. Assim a conversa usa a sua assinatura e o Borracha nunca vê a sua senha. Se preferir, escolha uma IA que roda no seu Mac pelo menu no alto."),
                      command: "curl -fsSL https://claude.ai/install.sh | bash")
            case .localUnavailable(let hint):
                setup(title: String(localized: "Esta IA local ainda não está pronta"),
                      text: String(localized: "\(hint) Dá para escolher outra pelo menu no alto, ou usar o Claude."),
                      command: AssistantModel.command(in: hint))
            default:
                conversation
            }
            Divider()
            composer
        }
        .confirmationDialog("Aplicar o plano?", isPresented: .init(
            get: { confirmPlan != nil }, set: { if !$0 { confirmPlan = nil } }
        )) {
            Button("Aplicar") {
                if let id = confirmPlan { Task { await model.assistant.apply(id) } }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os itens marcados vão para o Lixo, são arquivados ou removidos (worktrees mantêm o branch). O que for reversível aparece no Histórico com desfazer.")
        }
        .onAppear {
            inputFocused = true
            model.assistant.prewarm()
        }
    }

    // MARK: Cabeçalho

    private var header: some View {
        @Bindable var assistant = model.assistant
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Assistente").font(.title2.weight(.bold))
                Text(assistant.provider.tier == .local
                     ? LocalizedStringKey("A IA roda no seu Mac: nada do que ela vê sai dele.")
                     : LocalizedStringKey("A IA vê nomes, caminhos e tamanhos da última varredura, nunca o conteúdo dos arquivos."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            providerMenu
            .help(assistant.provider.tier == .local
                  ? LocalizedStringKey("Modelo rodando neste Mac, sem internet.")
                  : LocalizedStringKey("Usa o Claude Code instalado neste Mac, com o login e os limites da sua assinatura."))
            Button("Nova conversa", systemImage: "square.and.pencil", action: model.assistant.newConversation)
                .disabled(model.assistant.messages.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var statusColor: Color {
        switch model.assistant.status {
        case .ready: Theme.safe
        case .needsLogin, .localUnavailable: Theme.review
        case .notInstalled: .secondary
        }
    }

    /// Escolha da IA: as que rodam no Mac (offline) e as da nuvem (assinatura).
    private var providerMenu: some View {
        let assistant = model.assistant
        return Menu {
            Section("No seu Mac · offline") {
                if assistant.localStatuses.isEmpty {
                    Text("Procurando…")
                }
                ForEach(assistant.localStatuses, id: \.runtime) { status in
                    if status.isReady {
                        ForEach(status.providers, id: \.self) { providerButton($0) }
                    } else {
                        Button("\(status.label) · indisponível") {}
                            .disabled(true)
                            .help(status.hint ?? "")
                    }
                }
            }
            Section("Na nuvem · sua assinatura") {
                providerButton(.claude(model: "sonnet"))
                providerButton(.claude(model: "opus"))
            }
            Divider()
            Button("Procurar IAs locais de novo", systemImage: "arrow.clockwise") {
                Task { await model.assistant.refreshLocal() }
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Image(systemName: assistant.provider.tier.icon).font(.caption)
                Text(assistant.provider.displayName)
            }
            .font(.caption)
        }
        .menuStyle(.button)
        .buttonStyle(.pill)
        .fixedSize()
    }

    @ViewBuilder
    private func providerButton(_ provider: AIProvider) -> some View {
        Button {
            model.assistant.choose(provider)
        } label: {
            if provider == model.assistant.provider {
                Label(provider.displayName, systemImage: "checkmark")
            } else {
                Text(provider.displayName)
            }
        }
    }

    // MARK: Conversa

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if case .needsLogin = model.assistant.status {
                        setupCard(title: String(localized: "Entre no Claude Code"),
                                  text: String(localized: "Abra o Terminal, rode o comando abaixo e entre com a sua conta. Depois volte e mande a mensagem de novo."),
                                  command: "claude auth login")
                    }
                    if model.assistant.messages.isEmpty {
                        emptyState
                    }
                    ForEach(model.assistant.messages) { message in
                        ChatBubble(message: message) { confirmPlan = message.id }.id(message.id)
                    }
                    if model.assistant.isRunning && model.assistant.messages.last?.role == .user {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Pensando…").foregroundStyle(.secondary)
                        }
                        .id("running")
                    }
                }
                .padding(24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: model.assistant.messages.last?.text) {
                withAnimation {
                    if model.assistant.isRunning {
                        proxy.scrollTo("running")
                    } else if let id = model.assistant.messages.last?.id {
                        proxy.scrollTo(id)
                    }
                }
            }
            .onChange(of: model.assistant.messages.count) {
                if let id = model.assistant.messages.last?.id { withAnimation { proxy.scrollTo(id) } }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pergunte sobre o seu Mac").font(.title3.weight(.semibold))
            if model.report == nil && model.dev.report == nil {
                Text("Dica: rode \"Varrer tudo\" antes, para a IA ter o que olhar.")
                    .foregroundStyle(.secondary)
            }
            FlowLayout(spacing: 8) {
                ForEach(AssistantModel.suggestions, id: \.self) { suggestion in
                    Button(suggestion) { model.assistant.send(suggestion) }
                        .buttonStyle(.pill)
                        .disabled(model.assistant.isRunning)
                }
            }
        }
        .padding(.vertical, 20)
    }

    // MARK: Entrada

    private var composer: some View {
        @Bindable var assistant = model.assistant
        return HStack(spacing: 10) {
            TextField("Pergunte ou peça um plano… ex.: “o que dá para apagar dos meus projetos?”",
                      text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($inputFocused)
                .onSubmit { model.assistant.send() }
                .disabled(model.assistant.status != .ready && !model.assistant.isNeedsLogin)
            if model.assistant.isRunning {
                Button("Parar", systemImage: "stop.circle.fill", action: model.assistant.cancel)
                    .labelStyle(.iconOnly)
                    .font(.title2)
            } else {
                Button("Enviar", systemImage: "arrow.up.circle.fill") { model.assistant.send() }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(Theme.accentText)
                    .disabled(model.assistant.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .glass(cornerRadius: 14)
        .aiBeam(cornerRadius: 14, active: inputFocused)
        .padding(16)
    }

    // MARK: Configuração

    private func setup(title: String, text: String, command: String?) -> some View {
        ScrollView {
            setupCard(title: title, text: text, command: command).padding(24).frame(maxWidth: 640)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func setupCard(title: String, text: String, command: String?) -> some View {
        Card(padding: 20) {
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary)
            if let command {
                HStack {
                    Text(command).font(.callout.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Copiar") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
                .padding(10)
                .background(Theme.card, in: .rect(cornerRadius: 8))
            }
        }
    }
}

/// Uma mensagem da conversa (usada na janela e no popover).
struct ChatBubble: View {
    let message: ChatMessage
    var compact = false
    let onApply: () -> Void

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: compact ? 30 : 80)
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.selectedRow, in: .rect(cornerRadius: 14))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if !message.text.isEmpty {
                    Text(LocalizedStringKey(message.text))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let title = message.planTitle {
                    PlanCard(message: message, title: title, compact: compact, onApply: onApply)
                }
            }
        case .steps:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(message.steps) { step in
                    HStack(spacing: 8) {
                        if step.done {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.safe)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                        Text(step.done ? step.label : step.label + "…")
                            .foregroundStyle(step.done ? .secondary : .primary)
                    }
                    .font(.callout)
                }
            }
            .padding(.vertical, 2)
        case .error:
            Label(message.text, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(Theme.care)
                .textSelection(.enabled)
        }
    }
}

/// O plano que a IA propôs: a pessoa desmarca o que não quer e aplica.
struct PlanCard: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    let title: String
    var compact = false
    let onApply: () -> Void

    var body: some View {
        let checked = message.plan.filter(\.checked)
        let bytes = checked.reduce(0) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.callout.weight(.semibold))
                Spacer()
                Text(message.plan.allSatisfy(\.isReversible) ? LocalizedStringKey("tudo reversível") : LocalizedStringKey("tem itens sem desfazer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            ForEach(message.plan) { line in
                Divider()
                HStack(spacing: 10) {
                    if message.planApplying || message.planApplied {
                        PlanLineStatus(status: line.status, checked: line.checked)
                    } else {
                        Toggle("", isOn: .init(
                            get: { line.checked },
                            set: { _ in model.assistant.toggle(line.id, in: message.id) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).lineLimit(1)
                        if case .failed(let error) = line.status {
                            Text(error).font(.caption).foregroundStyle(Theme.care).lineLimit(2)
                        } else if let reason = line.reason {
                            Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .opacity(!line.checked && (message.planApplying || message.planApplied) ? 0.45 : 1)
                    Spacer()
                    RiskBadge(safety: line.safety)
                    Text(line.bytes.formattedBytes).monospacedDigit().frame(width: 72, alignment: .trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            if message.skipped > 0 {
                Divider()
                Text("\(message.skipped) itens citados pela IA ficaram de fora (não encontrados ou marcados como Cuidado).")
                    .font(.caption).foregroundStyle(.secondary).padding(12)
            }
            Divider()
            // No popover não cabe tudo numa linha: o aviso vai para cima dos botões.
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
            layout {
                footerNote
                if !compact { Spacer() }
                if message.planApplying {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Aplicando \(progress.done + 1) de \(progress.total)…")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else if message.planApplied {
                    Button("Abrir Histórico") { WindowCoordinator.shared.showMain(section: .journal) }
                        .buttonStyle(.pill)
                        .controlSize(.small)
                } else {
                    HStack {
                        Button("Ver no Dev") {
                            model.dev.reviewSelection(message.plan.compactMap {
                                if case .dev(let item) = $0.target, $0.checked { return item }
                                return nil
                            })
                            WindowCoordinator.shared.showMain(section: .dev)
                        }
                        if compact { Spacer() }
                        Button("Aplicar · \(bytes.formattedBytes)", action: onApply)
                            .buttonStyle(.accent)
                            .disabled(checked.isEmpty)
                    }
                }
            }
            .padding(12)
        }
        .glass(cornerRadius: 12)
        .aiBeam(cornerRadius: 12, active: message.planApplying)
    }

    private var progress: (done: Int, total: Int) {
        let checked = message.plan.filter(\.checked)
        let finished = checked.filter { $0.status == .done || { if case .failed = $0.status { true } else { false } }($0) }
        return (min(finished.count, max(checked.count - 1, 0)), checked.count)
    }

    @ViewBuilder private var footerNote: some View {
        let failed = message.plan.filter { if case .failed = $0.status { true } else { false } }.count
        if message.planApplied {
            if failed > 0 {
                Label("Aplicado com \(failed) falha(s). Veja o motivo em cada linha.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.review)
            } else {
                Label("Aplicado. Dá para desfazer no Histórico.", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Theme.safe)
            }
        } else if message.planApplying {
            Text("Não feche o Borracha até terminar.").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Nada acontece até você aplicar.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Andamento de uma linha do plano: esperando, executando, feito ou falhou.
private struct PlanLineStatus: View {
    let status: PlanLine.Status
    let checked: Bool

    var body: some View {
        Group {
            if !checked {
                Image(systemName: "minus.circle").foregroundStyle(.tertiary)
            } else {
                switch status {
                case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
                case .running: ProgressView().controlSize(.mini)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.safe)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.care)
                }
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(label)
    }

    private var label: Text {
        if !checked { return Text("Desmarcado") }
        switch status {
        case .pending: return Text("Na fila")
        case .running: return Text("Executando")
        case .done: return Text("Feito")
        case .failed: return Text("Falhou")
        }
    }
}

/// Quebra os botões de sugestão em linhas.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
