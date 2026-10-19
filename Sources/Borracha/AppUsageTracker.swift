import AppKit
import BorrachaCore

/// Soma quanto tempo cada app fica em primeiro plano, por dia. Só o nome do app e os segundos: nada de
/// janelas, títulos ou conteúdo. Grava a cada minuto e quando o app muda.
@MainActor
final class AppUsageTracker {
    private let store: MemoryStore
    private var current: (name: String, since: Date)?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(store: MemoryStore) {
        self.store = store
    }

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.switchTo(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush(endingSession: true) }
        })
        switchTo(NSWorkspace.shared.frontmostApplication)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush(endingSession: false) }
        }
    }

    func stop() {
        flush(endingSession: true)
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
    }

    private func switchTo(_ app: NSRunningApplication?) {
        flush(endingSession: true)
        // Só apps de verdade (com Dock e janelas): processos de sistema e agentes não contam.
        guard let app, app.activationPolicy == .regular, let name = app.localizedName,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              app.bundleIdentifier != "com.apple.loginwindow" else { return }
        current = (name, .now)
    }

    /// Grava o tempo acumulado; `endingSession` encerra a sessão atual, senão ela continua.
    private func flush(endingSession: Bool) {
        guard let session = current else { return }
        let now = Date.now
        // Se o Mac dormiu ou travou, não conta horas que não aconteceram.
        let seconds = min(now.timeIntervalSince(session.since), 300)
        current = endingSession ? nil : (session.name, now)
        guard seconds >= 1 else { return }
        let store = self.store
        let day = MemoryStore.dayString(session.since)
        Task { try? await store.addAppUsage(app: session.name, seconds: seconds, day: day) }
    }
}
