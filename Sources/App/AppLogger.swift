import Foundation
import OSLog

enum AppLogger {
    static let subsystem: String = Bundle.main.bundleIdentifier ?? "io.github.dadada98hu.edgepad"
    static let general = Logger(subsystem: subsystem, category: "general")
    static let data = Logger(subsystem: subsystem, category: "data")
    static let performance = Logger(subsystem: subsystem, category: "performance")
    static let signposter = OSSignposter(logger: performance)

    /// Exports recent diagnostic log entries via OSLogStore for on-device troubleshooting.
    /// Marked `nonisolated` so callers can safely execute off `@MainActor`.
    nonisolated static func recentDiagnosticLines(minutes: TimeInterval = 10) -> [String] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let start = store.position(date: Date().addingTimeInterval(-minutes * 60))
            let entries = try store.getEntries(at: start)
            return entries.compactMap { entry in
                guard let log = entry as? OSLogEntryLog, log.subsystem == subsystem else { return nil }
                return "[\(log.category)] \(log.composedMessage)"
            }
        } catch {
            return ["OSLogStore unavailable: \(error.localizedDescription)"]
        }
    }
}
