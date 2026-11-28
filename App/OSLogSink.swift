import KabanCore
import os

/// The activity log in the unified log: subsystem = the bundle identifier, one category per kind, default level,
/// every field public (design decision 14).
final class OSLogSink: ActivityLogSink {
    static let subsystem = "xyz.databeets.kaban"

    private let loggers: [LogCategory: Logger] = Dictionary(
        uniqueKeysWithValues: LogCategory.allCases.map {
            ($0, Logger(subsystem: OSLogSink.subsystem, category: $0.rawValue))
        })

    func write(_ entry: ActivityEntry) {
        let message = entry.message
        loggers[entry.category]?.log("\(message, privacy: .public)")
    }
}
