import ActionsWatcherCore
import AppKit
import Combine
import Network
import ServiceManagement
import UserNotifications

/// `repositories` is only the last step of the first setup. Later they are chosen in Settings.
enum AppScreen { case dashboard, repositories, onboarding }
enum DashboardTab: String, CaseIterable { case now = "Ahora", history = "Historial" }
enum RunFilter: String, CaseIterable { case all = "Todas", active = "En curso", failed = "Fallidas" }
/// The theme of the app. Automatic follows the Mac.
enum AppTheme: String, CaseIterable {
    case automatic, light, dark
    var title: String {
        switch self {
        case .automatic: "Automático"
        case .light: "Claro"
        case .dark: "Oscuro"
        }
    }
    var appearance: NSAppearance? {
        switch self {
        case .automatic: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
enum SettingsPane: Int { case general, repositories, notifications, claude }

/// What was just hidden, so it can be brought back.
struct Dismissal: Equatable { let key: String; let message: String }

/// Something moving on its own: a change on its way or a run that belongs to none.
enum ActiveItem: Identifiable {
    case train(ReleaseTrain), run(RunRecord)
    var id: String {
        switch self {
        case .train(let train): train.key
        case .run(let record): record.id
        }
    }
}

/// Interface state. The engine decides what is broken, whose turn it is and what deserves an alert.
@MainActor
final class MonitorStore: ObservableObject {
    @Published var screen: AppScreen = .onboarding
    @Published var tab: DashboardTab = .now
    @Published var user: String?
    @Published private(set) var records: [RunRecord] = []
    @Published private(set) var attention: [AttentionItem] = []
    @Published private(set) var trains: [ReleaseTrain] = []
    @Published private(set) var dismissedFailures: [AttentionItem] = []
    @Published private(set) var dismissedTrains: [ReleaseTrain] = []
    @Published private(set) var lastDismissal: Dismissal?
    @Published private(set) var diagnoses: [String: RunDiagnosis] = [:]
    @Published private(set) var connection: MonitorConnection = .connected
    @Published var repositories: [Repository] = []
    @Published var selectedRepositories: Set<String> = []
    @Published var selectedRun: RunRecord?
    @Published var jobs: [WorkflowJob] = []
    @Published var jobsLoading = false
    @Published var jobsError: String?
    @Published private(set) var diagnosisLoading = false
    @Published var isConnecting = false
    @Published var isRefreshing = false
    @Published var isLoadingRepositories = false
    @Published var canLoadMoreRepositories = false
    @Published var errorMessage: String?
    @Published private(set) var repositoryErrors: [String: String] = [:]
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var nextRetry: Date?
    @Published private(set) var allowance: ActionsAllowance?
    /// The token works, but it cannot read the account's billing.
    @Published private(set) var allowanceDenied = false
    @Published var isDemo = false
    /// Not tied to the account, so it is saved in the demo too and survives signing out.
    @Published var theme = AppTheme.automatic { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published var isPanelVisible = false
    @Published var filter: RunFilter = .all
    @Published var search = ""
    @Published var wantsSearchFocus = false
    @Published var refreshInterval = 30
    @Published var notifyFailures = true
    @Published var notifyTurns = true
    @Published var notifySuccesses = false
    @Published var notifyCause = true
    @Published var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Published var launchAtLogin = false
    @Published private(set) var clonePaths: [String: String] = [:]

    static let repositoryLimit = 10
    /// The app delegate owns the Settings window.
    var openSettings: (SettingsPane) -> Void = { _ in }

    private let defaults: UserDefaults
    private var engine: MonitorEngine?
    private var pollTask: Task<Void, Never>?
    private let network = NWPathMonitor()
    private var wasOffline = false
    private var sessionID = UUID()
    private var jobsRequestID = UUID()
    private var repositoryPage = 0
    private var pendingRefresh: Bool?
    private var isSuspended = false
    private var undoTask: Task<Void, Never>?
    private var ledgerTask: Task<Void, Never>?
    private var allowanceCheck: Date?

    init(demo: Bool = false) {
        defaults = .standard
        theme = defaults.string(forKey: "theme").flatMap(AppTheme.init) ?? .automatic
        if demo { enterDemo(); return }
        selectedRepositories = Set(defaults.stringArray(forKey: "repositories") ?? [])
        let savedInterval = defaults.integer(forKey: "refreshInterval")
        refreshInterval = [15, 30, 60, 120].contains(savedInterval) ? savedInterval : 30
        notifyFailures = defaults.object(forKey: "notifyFailures") as? Bool ?? true
        notifyTurns = defaults.object(forKey: "notifyTurns") as? Bool ?? true
        // A new key on purpose: every success was announced before, and now silence is the default.
        notifySuccesses = defaults.bool(forKey: "notifyEverySuccess")
        notifyCause = defaults.object(forKey: "notifyCause") as? Bool ?? true
        clonePaths = defaults.dictionary(forKey: "clonePaths") as? [String: String] ?? [:]
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var isConnected: Bool { user != nil }
    var needsSignIn: Bool { if case .signedOut = connection { true } else { false } }
    var connectionMessage: String? {
        switch connection {
        case .connected: nil
        case .offline(let message), .signedOut(let message): message
        }
    }
    var hasSyncTrouble: Bool { connection != .connected || !repositoryErrors.isEmpty }
    var activeCount: Int { records.filter { $0.run.state.isActive && $0.run.role != .automation }.count }
    /// Failures that nobody is already retrying.
    var urgentCount: Int { attention.filter { !$0.isRetrying }.count }
    var turns: [ReleaseTrain] { trains.filter(\.isYourTurn) }
    /// The one button that stands out: the first failure nobody is retrying, or the first turn.
    var mostUrgentKey: String? { attention.first { !$0.isRetrying }?.key ?? turns.first?.key }
    /// A broken change is already in the attention list, unless the owner dismissed it.
    private var trainsOnTheWay: [ReleaseTrain] {
        trains.filter { !$0.isYourTurn && $0.phase != .broken && $0.phase != .live
            && ($0.isRelease || $0.phase == .validating || $0.phase == .deploying) }
    }
    var liveTrains: [ReleaseTrain] { trains.filter { $0.phase == .live } }
    var activeItems: [ActiveItem] {
        let moving = trainsOnTheWay
        let shown = Set(moving.flatMap { train in train.runIDs.map { "\(train.repository)/\($0)" } })
        return moving.map(ActiveItem.train) + records.filter {
            $0.run.state.isActive && $0.run.role != .automation && !shown.contains($0.id)
        }.map(ActiveItem.run)
    }
    /// The release that a failed run is holding back.
    func releaseBlocked(by record: RunRecord) -> ReleaseTrain? {
        trains.first { $0.isRelease && $0.phase == .broken && $0.repository == record.repository && $0.runIDs.contains(record.run.id) }
    }
    var summary: MonitorSummary { summary(turns: turns.count) }
    /// The menu bar only counts releases, and the panel counts every change that waits.
    func summary(turns: Int) -> MonitorSummary {
        MonitorSummary(connection: connection, urgent: urgentCount, turns: turns, unreadable: repositoryErrors.count,
            retrying: attention.count - urgentCount, running: activeCount, dismissed: dismissedFailures.count, hasRuns: !records.isEmpty)
    }
    func shortName(_ repository: String) -> String { RepositoryLabel.short(repository, among: selectedRepositories) }
    var visibleRecords: [RunRecord] {
        RunOrdering.sorted(records.filter { record in
            let matchesFilter = filter == .all || (filter == .active && record.run.state.isActive) ||
                (filter == .failed && record.run.state == .failure)
            let matchesSearch = search.isEmpty || "\(record.repository) \(record.run.title) \(record.run.headBranch ?? "") \(record.run.workflowName)"
                .localizedCaseInsensitiveContains(search)
            return matchesFilter && matchesSearch
        })
    }

    // MARK: - Session

    /// Monitoring starts from what was saved. It does not wait for the network or for GitHub to answer.
    func restoreSession() async {
        guard !isDemo else { return }
        await updateNotificationStatus()
        guard let mode = defaults.string(forKey: "connectionMode") else { return }
        let login = defaults.string(forKey: "login")
        user = login ?? "GitHub"
        screen = selectedRepositories.isEmpty ? .repositories : .dashboard
        start(makeEngine(mode: mode, login: login))
        await refresh(force: true)
    }

    func connect(token: String?, useCLI: Bool) async {
        guard !isConnecting else { return }
        isConnecting = true; errorMessage = nil
        let id = UUID(); sessionID = id
        defer { if sessionID == id { isConnecting = false } }
        do {
            let credential = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard useCLI || !credential.isEmpty else { throw GitHubError.unauthorized }
            // Validate a pasted token before storing it.
            if !useCLI { _ = try await GitHubClient(token: credential).user() }
            guard sessionID == id else { return }
            if !useCLI { try CredentialStore.save(credential) }
            let mode = useCLI ? "cli" : "token"
            let candidate = makeEngine(mode: mode, login: nil)
            let account = try await candidate.signIn()
            guard sessionID == id else { return }
            repositories = account.repositories; repositoryPage = 1
            canLoadMoreRepositories = account.repositories.count == 100
            user = account.login
            defaults.set(mode, forKey: "connectionMode"); defaults.set(account.login, forKey: "login")
            screen = selectedRepositories.isEmpty ? .repositories : .dashboard
            start(candidate)
            await refresh(force: true)
        } catch {
            guard sessionID == id else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func makeEngine(mode: String, login: String?) -> MonitorEngine {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ActionsWatcher", isDirectory: true)
        return MonitorEngine(login: login, storage: FileLedgerStorage(url: folder.appendingPathComponent("ledger.json"))) { login in
            if mode == "cli" { return try await CredentialStore.githubCLIToken(login: login) }
            guard let token = try await Task.detached(operation: { try CredentialStore.load() }).value else { throw GitHubError.unauthorized }
            return token
        }
    }

    private func start(_ engine: MonitorEngine) {
        self.engine = engine; isDemo = false
        if network.queue == nil {
            network.pathUpdateHandler = { [weak self] path in
                let online = path.status == .satisfied
                Task { @MainActor in self?.networkChanged(online: online) }
            }
            network.start(queue: .global(qos: .utility))
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.pollInterval else { return }
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                await self?.refresh()
            }
        }
    }

    /// Follows running work closely and rests when nothing is happening.
    private var pollInterval: Int { activeCount > 0 ? min(10, refreshInterval) : refreshInterval }

    private func networkChanged(online: Bool) {
        if online && wasOffline { Task { await refresh(force: true) } }
        wasOffline = !online
    }

    // MARK: - Refresh

    func refresh(force: Bool = false) async {
        guard !isDemo, !isSuspended, let engine else { return }
        // Changes made during a refresh are applied right after it.
        guard !isRefreshing else { pendingRefresh = (pendingRefresh ?? false) || force; return }
        let id = sessionID
        isRefreshing = true
        defer { if sessionID == id { isRefreshing = false } }
        var next: Bool? = force
        while let force = next {
            pendingRefresh = nil
            let snapshot = await engine.cycle(repositories: selectedRepositories, force: force, interval: TimeInterval(refreshInterval))
            guard sessionID == id else { return }
            apply(snapshot)
            next = pendingRefresh
        }
        if sessionID == id, connection == .connected { Task { await refreshAllowance(force: force) } }
    }

    /// Billing changes slowly, so it is read far less often than the runs. A failure keeps the last known value.
    private func refreshAllowance(force: Bool) async {
        guard let engine, allowanceCheck.map({ Date.now.timeIntervalSince($0) >= (force ? 60 : 600) }) ?? true else { return }
        let id = sessionID
        allowanceCheck = .now
        do {
            let latest = try await engine.api().allowance(now: .now)
            guard sessionID == id else { return }
            allowance = latest; allowanceDenied = false
        } catch GitHubError.forbidden {
            guard sessionID == id else { return }
            allowance = nil; allowanceDenied = true
        } catch {}
    }

    private func apply(_ snapshot: MonitorSnapshot) {
        // A repository removed during the refresh must not come back.
        records = snapshot.records.filter { selectedRepositories.contains($0.repository) }
        attention = snapshot.attention.filter { selectedRepositories.contains($0.record.repository) }
        trains = snapshot.trains.filter { selectedRepositories.contains($0.repository) }
        dismissedFailures = snapshot.dismissedFailures.filter { selectedRepositories.contains($0.record.repository) }
        dismissedTrains = snapshot.dismissedTrains.filter { selectedRepositories.contains($0.repository) }
        repositoryErrors = snapshot.repositoryErrors; diagnoses = snapshot.diagnoses.merging(diagnoses) { new, _ in new }
            .filter { key, _ in snapshot.records.contains { $0.key == key } }
        connection = snapshot.connection; lastUpdated = snapshot.lastUpdated; nextRetry = snapshot.nextRetry
        if let login = snapshot.login, login != user { user = login; defaults.set(login, forKey: "login") }
        if !snapshot.events.isEmpty { Task { await Notifier.send(snapshot.events, preferences: self) } }
        if let selectedRun, isPanelVisible, let updated = records.first(where: { $0.id == selectedRun.id }) {
            let changed = updated.key != selectedRun.key || updated.run.status != selectedRun.run.status
            self.selectedRun = updated
            if changed || updated.run.state.isActive { Task { await loadJobs(updated) } }
        }
    }

    func dismiss(_ item: AttentionItem) {
        attention.removeAll { $0.key == item.key }; dismissedFailures.insert(item, at: 0)
        if selectedRun?.key == item.record.key { closeRun() }
        didDismiss(Dismissal(key: item.key, message: item.cause == .billing ? "Aviso descartado" : "Fallo de \(item.record.run.workflowName) descartado"))
    }

    func dismiss(_ train: ReleaseTrain) {
        trains.removeAll { $0.key == train.key }; dismissedTrains.insert(train, at: 0)
        didDismiss(Dismissal(key: train.key, message: "Oculto hasta que avance"))
    }

    private func didDismiss(_ dismissal: Dismissal) {
        lastDismissal = dismissal
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.lastDismissal = nil
        }
        updateLedger { _ = await $0.dismiss(dismissal.key) }
    }

    func restore(_ key: String) {
        if lastDismissal?.key == key { undoTask?.cancel(); lastDismissal = nil }
        if let index = dismissedFailures.firstIndex(where: { $0.key == key }) { attention.insert(dismissedFailures.remove(at: index), at: 0) }
        if let index = dismissedTrains.firstIndex(where: { $0.key == key }) { trains.insert(dismissedTrains.remove(at: index), at: 0) }
        updateLedger { _ = await $0.restore(key) }
    }

    /// One after another, so an undo never overtakes its dismissal.
    private func updateLedger(_ change: @escaping @Sendable (MonitorEngine) async -> Void) {
        guard !isDemo, let engine else { return }
        let previous = ledgerTask
        ledgerTask = Task { await previous?.value; await change(engine) }
    }

    func setSuspended(_ value: Bool) { isSuspended = value }

    // MARK: - Run detail

    func selectRun(_ record: RunRecord) {
        selectedRun = record; jobs = []; jobsError = nil
        Task { await loadJobs(record) }
    }

    func selectRun(_ run: WorkflowRun, repository: String) {
        if let record = records.first(where: { $0.run.id == run.id && $0.repository == repository }) { selectRun(record) }
        else { open(run.htmlURL) }
    }

    func open(_ url: URL) {
        if isDemo { explainDemo() } else { openGitHub(url) }
    }

    private func explainDemo() { errorMessage = "Estos son datos de ejemplo. Conecta tu cuenta para usar esta acción." }

    /// Opens what a notification talks about. Returns false when it is no longer available.
    func open(key: String) -> Bool {
        guard let record = record(forKey: key) else { return false }
        selectRun(record); return true
    }

    func record(forKey key: String) -> RunRecord? {
        (attention + dismissedFailures).first { $0.key == key }?.record ?? records.first { $0.key == key }
    }

    func closeRun() { jobsRequestID = UUID(); selectedRun = nil; jobs = []; jobsLoading = false; jobsError = nil; diagnosisLoading = false }

    func loadJobs(_ record: RunRecord) async {
        let requestID = UUID(); jobsRequestID = requestID
        jobsLoading = true; jobsError = nil
        defer { if jobsRequestID == requestID { jobsLoading = false; diagnosisLoading = false } }
        if isDemo { jobs = record.run.state == .failure ? DemoContent.failedJobs : DemoContent.jobs; return }
        guard let engine else { return }
        do {
            let result = try await engine.api().jobs(repository: record.repository, runID: record.run.id, attempt: record.run.attempt)
            guard jobsRequestID == requestID, selectedRun?.id == record.id else { return }
            jobs = result
            guard record.run.state == .failure || record.run.state == .cancelled, diagnoses[record.key] == nil else { return }
            jobsLoading = false; diagnosisLoading = true
            let diagnosis = try await engine.diagnosis(for: record)
            guard jobsRequestID == requestID else { return }
            diagnoses[record.key] = diagnosis
        } catch {
            guard jobsRequestID == requestID, selectedRun?.id == record.id else { return }
            jobsError = error.localizedDescription
        }
    }

    // MARK: - Claude Code

    func fixWithClaude(_ record: RunRecord) async {
        guard !isDemo else { explainDemo(); return }
        guard let diagnosis = await diagnosis(for: record) else { return }
        guard let url = ClaudeHandoff.url(record: record, diagnosis: diagnosis, clonePath: clonePaths[record.repository]),
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            copy(ClaudeHandoff.prompt(record: record, diagnosis: diagnosis))
            errorMessage = "No encontramos Claude Code en esta Mac. Copiamos el contexto para que lo pegues donde quieras."
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Returns whether the context reached the clipboard.
    func copyContext(_ record: RunRecord) async -> Bool {
        guard let diagnosis = await diagnosis(for: record) else { return false }
        return copy(ClaudeHandoff.prompt(record: record, diagnosis: diagnosis))
    }

    private func diagnosis(for record: RunRecord) async -> RunDiagnosis? {
        if let known = diagnoses[record.key] { return known }
        do { return try await engine?.diagnosis(for: record) }
        catch { errorMessage = error.localizedDescription; return nil }
    }

    @discardableResult func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    func setClonePath(_ path: String?, for repository: String) {
        clonePaths[repository] = path
        if !isDemo { defaults.set(clonePaths, forKey: "clonePaths") }
    }

    // MARK: - Repositories

    func loadRepositoriesIfNeeded() async {
        if repositoryPage == 0 { await loadMoreRepositories() }
    }

    func loadMoreRepositories() async {
        guard !isDemo, !isLoadingRepositories, let engine else { return }
        let id = sessionID
        isLoadingRepositories = true
        defer { if sessionID == id { isLoadingRepositories = false } }
        do {
            let page = try await engine.api().repositories(page: repositoryPage + 1)
            guard sessionID == id else { return }
            repositoryPage += 1
            let existing = Set(repositories.map(\.id))
            repositories += page.filter { !existing.contains($0.id) }
            canLoadMoreRepositories = page.count == 100
        } catch { if sessionID == id { errorMessage = error.localizedDescription } }
    }

    func addRepository(_ input: String) async -> Bool {
        guard let name = RepositoryLocator.parse(input) else {
            errorMessage = "Usa el formato propietario/repositorio o una URL de github.com."; return false
        }
        if selectedRepositories.contains(name) { return true }
        guard selectedRepositories.count < Self.repositoryLimit else { errorMessage = "Puedes seguir hasta \(Self.repositoryLimit) repositorios a la vez."; return false }
        if isDemo {
            if !repositories.contains(where: { $0.fullName == name }) {
                repositories.append(Repository(id: Int.random(in: 1000...9999), fullName: name))
            }
            toggleRepository(name); return true
        }
        guard let engine else { return false }
        let id = sessionID
        do {
            let repo = try await engine.api().repository(name)
            guard sessionID == id else { return false }
            if !repositories.contains(where: { $0.id == repo.id }) { repositories.insert(repo, at: 0) }
            if !selectedRepositories.contains(repo.fullName) { toggleRepository(repo.fullName) }
            errorMessage = nil; return true
        } catch { if sessionID == id { errorMessage = error.localizedDescription }; return false }
    }

    func toggleRepository(_ name: String) {
        if selectedRepositories.contains(name) {
            selectedRepositories.remove(name)
            records.removeAll { $0.repository == name }; repositoryErrors.removeValue(forKey: name)
            attention.removeAll { $0.record.repository == name }; trains.removeAll { $0.repository == name }
            dismissedFailures.removeAll { $0.record.repository == name }; dismissedTrains.removeAll { $0.repository == name }
            if selectedRun?.repository == name { closeRun() }
        } else if selectedRepositories.count < Self.repositoryLimit { selectedRepositories.insert(name) }
        else { errorMessage = "Puedes seguir hasta \(Self.repositoryLimit) repositorios a la vez." }
        persistSettings()
        if !isDemo { Task { await refresh(force: true) } }
    }

    // MARK: - Preferences

    func persistSettings() {
        guard !isDemo else { return }
        defaults.set(selectedRepositories.sorted(), forKey: "repositories")
        defaults.set(refreshInterval, forKey: "refreshInterval")
        defaults.set(notifyFailures, forKey: "notifyFailures")
        defaults.set(notifyTurns, forKey: "notifyTurns")
        defaults.set(notifySuccesses, forKey: "notifyEverySuccess")
        defaults.set(notifyCause, forKey: "notifyCause")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isDemo else { launchAtLogin = enabled; return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if enabled && !launchAtLogin { errorMessage = "Autoriza ActionsWatcher en Ajustes del Sistema → General → Ítems de inicio." }
        } catch { errorMessage = "No pudimos cambiar el inicio automático: \(error.localizedDescription)" }
    }

    func requestNotifications() async {
        guard !isDemo else { notificationStatus = .authorized; return }
        do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        catch { errorMessage = error.localizedDescription }
        await updateNotificationStatus()
    }

    /// Asks for permission, or opens System Settings when macOS no longer lets the app ask.
    func enableNotifications() {
        if notificationStatus == .denied {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        } else { Task { await requestNotifications() } }
    }

    func updateNotificationStatus() async {
        guard !isDemo else { return }
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func signOut() {
        if isDemo { exitDemo(); return }
        do { try CredentialStore.delete() }
        catch { errorMessage = error.localizedDescription; return }
        if let engine { Task { await engine.reset() } }
        resetSession()
        for key in ["connectionMode", "login", "repositories"] { defaults.removeObject(forKey: key) }
    }

    private func resetSession() {
        sessionID = UUID(); jobsRequestID = UUID(); pollTask?.cancel(); pollTask = nil; engine = nil
        undoTask?.cancel(); lastDismissal = nil; dismissedFailures = []; dismissedTrains = []
        user = nil; records = []; attention = []; trains = []; diagnoses = [:]; connection = .connected
        repositories = []; selectedRepositories = []; repositoryPage = 0; canLoadMoreRepositories = false
        selectedRun = nil; jobs = []; lastUpdated = nil; nextRetry = nil; pendingRefresh = nil
        repositoryErrors = [:]; errorMessage = nil
        allowance = nil; allowanceDenied = false; allowanceCheck = nil
        isConnecting = false; isRefreshing = false; isLoadingRepositories = false; jobsLoading = false; diagnosisLoading = false
        search = ""; filter = .all; tab = .now; screen = .onboarding
    }

    // MARK: - Demo

    func enterDemo() {
        resetSession(); isDemo = true; user = DemoContent.account
        repositories = DemoContent.repositories; selectedRepositories = Set(repositories.prefix(3).map(\.fullName))
        records = DemoContent.records; attention = DemoContent.attention; trains = DemoContent.trains
        diagnoses = DemoContent.diagnoses; allowance = DemoContent.allowance; screen = .dashboard; lastUpdated = .now
    }

    /// Everything resolved, to check the calm state.
    func showCalmDemo() {
        allowance = DemoContent.lowAllowance
        attention = []; dismissedFailures = []; trains = []; records = records.filter { $0.run.state == .success }
    }

    func exitDemo() {
        isDemo = false; resetSession()
        selectedRepositories = Set(defaults.stringArray(forKey: "repositories") ?? [])
        Task { await restoreSession() }
    }
}
