import Foundation

/// The one answer the header and the menu bar give. It never claims that all is well without knowing it.
public enum MonitorSummary: Equatable, Sendable {
    case failures(Int)
    case signedOut
    case offline
    case turns(Int)
    /// Some repositories could not be read, so nothing can be said about them.
    case partial(Int)
    /// Everything broken already has a new attempt running.
    case retrying(Int)
    case running(Int)
    /// Nothing to do. Dismissed failures are still broken, so they are counted apart.
    case calm(dismissed: Int)
    case empty

    public init(connection: MonitorConnection = .connected, urgent: Int = 0, turns: Int = 0, unreadable: Int = 0,
                retrying: Int = 0, running: Int = 0, dismissed: Int = 0, hasRuns: Bool = true) {
        if urgent > 0 { self = .failures(urgent) }
        else if case .signedOut = connection { self = .signedOut }
        else if case .offline = connection { self = .offline }
        else if turns > 0 { self = .turns(turns) }
        else if unreadable > 0 { self = .partial(unreadable) }
        else if retrying > 0 { self = .retrying(retrying) }
        else if running > 0 { self = .running(running) }
        else { self = hasRuns ? .calm(dismissed: dismissed) : .empty }
    }

    public var title: String {
        switch self {
        case .failures(let count): counted(count, "fallo", "fallos")
        case .signedOut: "Tu sesión de GitHub terminó"
        case .offline: "Sin conexión"
        case .turns(let count): count == 1 ? "Un cambio te espera" : "\(count) cambios te esperan"
        case .partial: "Datos incompletos"
        case .retrying(let count): count == 1 ? "Reintento en curso" : "\(count) reintentos en curso"
        case .running: "Todo en marcha"
        case .calm(let dismissed): dismissed == 0 ? "Todo en verde" : "Nada pendiente"
        case .empty: "Sin ejecuciones todavía"
        }
    }
}

public func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
    "\(count) \(count == 1 ? singular : plural)"
}

public enum RepositoryLabel {
    /// The project name alone, unless another followed repository shares it.
    public static func short(_ fullName: String, among names: some Sequence<String>) -> String {
        guard let name = fullName.split(separator: "/").last.map(String.init) else { return fullName }
        return names.contains { $0 != fullName && $0.hasSuffix("/\(name)") } ? fullName : name
    }
}
