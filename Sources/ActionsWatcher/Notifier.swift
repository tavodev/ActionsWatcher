import ActionsWatcherCore
import Foundation
import UserNotifications

/// Turns monitoring events into the few macOS alerts worth an interruption.
enum Notifier {
    enum Action { static let error = "show-error", claude = "fix-claude", github = "open-github" }
    private enum Category { static let failure = "failure", link = "link" }

    static func registerActions() {
        let show = UNNotificationAction(identifier: Action.error, title: "Ver error", options: .foreground)
        let claude = UNNotificationAction(identifier: Action.claude, title: "Arreglar con Claude", options: .foreground)
        let github = UNNotificationAction(identifier: Action.github, title: "Abrir en GitHub", options: .foreground)
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: Category.failure, actions: [show, claude], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.link, actions: [github], intentIdentifiers: [])
        ])
    }

    @MainActor
    static func send(_ events: [MonitorEvent], preferences: MonitorStore) async {
        let messages = events.compactMap { content(for: $0, preferences) }
        // Waking up after a busy night should not produce a pile of banners.
        guard messages.count <= 3 else {
            let summary = UNMutableNotificationContent()
            summary.title = "\(messages.count) novedades en tus repositorios"
            summary.body = messages.prefix(4).map(\.content.title).joined(separator: "\n")
            summary.sound = .default
            await add(summary, id: "summary/\(messages[0].id)")
            return
        }
        for message in messages { await add(message.content, id: message.id) }
    }

    @MainActor
    private static func add(_ content: UNNotificationContent, id: String) async {
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    @MainActor
    private static func content(for event: MonitorEvent, _ preferences: MonitorStore) -> (id: String, content: UNMutableNotificationContent)? {
        let content = UNMutableNotificationContent()
        content.sound = .default
        switch event {
        case .failure(let item, let diagnosis):
            guard preferences.notifyFailures else { return nil }
            let run = item.record.run
            content.title = item.cause == .timeout ? "Se agotó el tiempo: \(run.workflowName)" : "Falló \(run.workflowName)"
            content.subtitle = "\(item.record.repository) · \(run.headBranch ?? "sin rama")"
            content.body = preferences.notifyCause ? diagnosis?.headline ?? run.title : run.title
            content.categoryIdentifier = Category.failure
            content.userInfo = ["key": item.key, "url": run.htmlURL.absoluteString]
            return (item.key, content)
        case .billing(let item):
            guard preferences.notifyFailures else { return nil }
            content.title = "GitHub bloqueó tus Actions"
            content.body = "Los jobs no inician por un problema de pagos o por el límite de gasto."
            content.categoryIdentifier = Category.link
            content.userInfo = ["url": billingURL.absoluteString]
            return (item.key, content)
        case .yourTurn(let train):
            guard preferences.notifyTurns else { return nil }
            content.title = train.turnTitle
            content.subtitle = train.repository
            content.body = train.pull.title
            content.categoryIdentifier = Category.link
            content.userInfo = ["url": train.turnURL.absoluteString]
            return (train.key, content)
        case .live(let record, let title):
            guard preferences.notifyTurns else { return nil }
            content.title = "Ya está en producción"
            content.subtitle = record.repository
            content.body = title
            content.categoryIdentifier = Category.link
            content.userInfo = ["key": record.key, "url": record.run.htmlURL.absoluteString]
            return (record.key, content)
        case .success(let record):
            guard preferences.notifySuccesses else { return nil }
            content.title = "\(record.run.workflowName) terminó bien"
            content.subtitle = "\(record.repository) · \(record.run.headBranch ?? "sin rama")"
            content.body = record.run.title
            content.sound = nil
            content.userInfo = ["key": record.key, "url": record.run.htmlURL.absoluteString]
            return (record.key, content)
        }
    }
}

let billingURL = URL(string: "https://github.com/settings/billing")!

extension ReleaseTrain {
    var turnTitle: String {
        switch phase {
        case .readyToMerge: "Te toca hacer merge"
        case .conflicts: "Hay conflictos por resolver"
        case .readyToDeploy: "Te toca desplegar a producción"
        case .waiting: pull.isDraft ? "En borrador" : "Esperando validaciones"
        case .validating: "Validando"
        case .deploying: isRelease ? "Desplegando a producción" : "Actualizando staging"
        case .live: "En producción"
        case .broken: "Se detuvo por un fallo"
        }
    }
    var turnURL: URL { phase == .readyToDeploy ? deployURL ?? pull.htmlURL : pull.htmlURL }
}
