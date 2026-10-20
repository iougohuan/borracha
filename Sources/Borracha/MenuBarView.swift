import BorrachaCore
import SwiftUI

/// Popover da barra de menu: quatro tiles que abrem a janela na seção certa,
/// o atalho da command bar e os botões de varrer e abrir.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @State private var question = ""
    @FocusState private var questionFocused: Bool
    /// A conversa acontece no próprio popover; a seta volta para o resumo.
    @State private var chatting: Bool
    @State private var confirmPlan: UUID?

    init(startInChat: Bool = false) {
        _chatting = State(initialValue: startInChat)
    }

    /// Tamanho único para o resumo e para o chat. A janela do popover não acompanha bem
    /// um conteúdo que muda de tamanho (aparecia uma borda branca e o conteúdo deslocava).
    static let size = CGSize(width: 400, height: 600)

    private func setChatting(_ value: Bool) {
        withAnimation(.snappy(duration: 0.3)) { chatting = value }
    }

    var body: some View {
        ZStack {
            if chatting {
                chat.transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                summary.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        // Fundo próprio e opaco: sem ele o popover herda o vidro claro do sistema
        // e fica cinza sobre fundos claros.
        .background(AmbientBackground())
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onAppear {
            model.refreshFullDiskAccess()
            model.assistant.prewarm()
            model.monitor.acquire()
        }
        .onDisappear { model.monitor.release() }
    }

    private var summary: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                summaryContent.padding(14)
            }
            Divider()
            summaryFooter
        }
    }

    private var summaryContent: some View {
        let dev = model.dev.report
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: MenuBarGlyph.image).renderingMode(.template).foregroundStyle(Theme.accentText)
                Text("Borracha").font(.headline)
                Spacer()
                if model.isBusy {
                    ProgressView().controlSize(.small)
                } else if let date = model.report?.finishedAt ?? model.dev.scannedAt {
                    Text("varrido \(date.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.fullDiskAccess != .granted {
                FullDiskAccessBanner(compact: true)
            }

            askField

            if let first = model.suggestions.first {
                VStack(alignment: .leading, spacing: 6) {
                    SuggestionCard(suggestion: first, compact: true)
                    if model.suggestions.count > 1 {
                        Button("Ver as \(model.suggestions.count) sugestões") {
                            WindowCoordinator.shared.showMain(section: .suggestions)
                        }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accentText)
                    }
                }
            }

            macStrip

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    tile(.dev, String(localized: "Dev"), dev?.safeBytes.formattedBytes ?? "—",
                         dev == nil ? String(localized: "ainda não varrido") : String(localized: "seguros para liberar"), tint: Theme.safe)
                    tile(.screenshots, String(localized: "Prints"),
                         model.report.map { "\($0.byKind[.screenshot]?.count ?? 0)" } ?? "—",
                         model.screenshots.isEmpty ? String(localized: "na sua pasta") : String(localized: "prontos para organizar"))
                }
                GridRow {
                    tile(.files, String(localized: "Arquivos parados"),
                         model.report == nil ? "—" : model.staleRecords.reduce(0) { $0 + $1.bytes }.formattedBytes,
                         String(localized: "\(model.staleDays)+ dias, para revisar"), tint: Theme.review)
                    tile(.dev, String(localized: "Processos"), dev.map { "\($0.items(in: .processes).count)" } ?? "—",
                         String(localized: "de dev e MCP rodando"), icon: "memorychip")
                }
            }


            HStack(spacing: 8) {
                Button {
                    model.scanAll()
                } label: {
                    Text("Varrer tudo").frame(maxWidth: .infinity)
                }
                .buttonStyle(.accent)
                .disabled(model.isBusy)
                .keyboardShortcut("r")

                Button {
                    WindowCoordinator.shared.showMain()
                } label: {
                    Text("Abrir janela").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill)
                .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryFooter: some View {
        HStack {
            Button {
                WindowCoordinator.shared.toggleCommandBar()
            } label: {
                HStack(spacing: 4) {
                    Text("Comandos")
                    KeyCap(model.hotKeyLabel)
                }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer()
            Button("Sair") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Conversa no popover

    private var chat: some View {
        let assistant = model.assistant
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    setChatting(false)
                } label: {
                    Label("Resumo", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                Text("Assistente").font(.headline)
                Spacer()
                Button {
                    assistant.newConversation()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(.plain)
                .help("Nova conversa")
                .disabled(assistant.messages.isEmpty)
                Button {
                    WindowCoordinator.shared.showMain(section: .assistant)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .help("Abrir na janela")
            }
            .padding(12)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if case .needsLogin = assistant.status {
                            Label("Entre no Claude Code: no Terminal, rode claude e faça /login.",
                                  systemImage: "person.badge.key")
                                .font(.callout)
                                .foregroundStyle(Theme.review)
                        }
                        ForEach(assistant.messages) { message in
                            ChatBubble(message: message, compact: true) { confirmPlan = message.id }
                                .id(message.id)
                        }
                        if assistant.isRunning && assistant.messages.last?.role == .user {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Pensando…").foregroundStyle(.secondary)
                            }
                            .id("running")
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: assistant.messages.last?.text) { scrollToEnd(proxy) }
                .onChange(of: assistant.messages.last?.steps.count) { scrollToEnd(proxy) }
                .onChange(of: assistant.messages.count) { scrollToEnd(proxy) }
                .onAppear { scrollToEnd(proxy) }
            }
            .frame(maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                TextField("Responder…", text: $question)
                    .textFieldStyle(.plain)
                    .focused($questionFocused)
                    .onSubmit { ask(question) }
                if assistant.isRunning {
                    Button(action: assistant.cancel) {
                        Image(systemName: "stop.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Parar")
                } else {
                    Button {
                        ask(question)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accentText)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Enviar")
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { questionFocused = true }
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
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation {
            if model.assistant.isRunning && model.assistant.messages.last?.role == .user {
                proxy.scrollTo("running", anchor: .bottom)
            } else if let id = model.assistant.messages.last?.id {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
    }

    /// Disco, memória e CPU em anéis (valores absolutos); abre a seção Mac.
    private var macStrip: some View {
        Button {
            WindowCoordinator.shared.showMain(section: .mac)
        } label: {
            MacRings()
                .padding(.vertical, 10)
                .background(Theme.card, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardStroke))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Chat

    /// O destaque do popover: perguntar direto ao Assistente.
    private var askField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.accentText)
                TextField("Pergunte ao Borracha…", text: $question)
                    .textFieldStyle(.plain)
                    .focused($questionFocused)
                    .onSubmit { ask(question) }
                Button {
                    ask(question)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accentText)
                .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Enviar pergunta")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .glass(cornerRadius: 12)
            .aiBeam(cornerRadius: 12, active: questionFocused)

            if model.assistant.messages.isEmpty {
                HStack(spacing: 6) {
                    suggestion(String(localized: "O que apagar com segurança?"))
                    suggestion(String(localized: "O que está usando memória?"))
                }
            } else {
                Button {
                    setChatting(true)
                } label: {
                    HStack(spacing: 6) {
                        if model.assistant.isRunning { ProgressView().controlSize(.mini) }
                        Text("Continuar conversa")
                        Image(systemName: "chevron.right")
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.accentText)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func suggestion(_ text: String) -> some View {
        Button {
            ask(text)
        } label: {
            Text(text)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .glass(cornerRadius: 999)
        }
        .buttonStyle(.plain)
    }

    private func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        question = ""
        setChatting(true)
        model.assistant.send(text)
    }

    private func tile(_ section: SidebarItem, _ label: String, _ value: String, _ caption: String,
                      icon: String? = nil, tint: Color = .secondary) -> some View {
        Button {
            WindowCoordinator.shared.showMain(section: section)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label(label, systemImage: icon ?? section.icon).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.bold)).monospacedDigit()
                Text(caption).font(.caption2).foregroundStyle(tint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .glass(cornerRadius: 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Acesso Total ao Disco desligado", systemImage: "lock.shield")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.review)
            if !compact {
                Text("Sem essa permissão o Borracha só vê parte dos arquivos. Ative em Ajustes do Sistema › Privacidade e Segurança › Acesso Total ao Disco e volte aqui.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Abrir Ajustes", action: model.openFullDiskAccessSettings)
                Button("Verificar de novo", action: model.refreshFullDiskAccess)
            }
            .buttonStyle(.pill)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 14, fill: Theme.review.opacity(0.10))
    }
}
