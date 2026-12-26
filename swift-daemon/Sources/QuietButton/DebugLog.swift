import Foundation

/// In-memory + JSONL debug log backing the popover Debug tab (Q22).
/// `write` is called only from the main actor in this app, but the lock keeps
/// the type safe if a future callback logs from elsewhere.
final class DebugLog: ObservableObject, @unchecked Sendable {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let timestamp: Date
        let message: String
    }

    static let shared = DebugLog()

    @Published private(set) var entries: [Entry] = []

    private let lock = NSLock()
    private let fileURL: URL
    private let maxEntries = 500
    nonisolated(unsafe) private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Logs/QuietButton", isDirectory: true)
            self.fileURL = logs.appendingPathComponent("daemon.jsonl")
            try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        }
        loadFromDisk()
    }

    var logFilePath: String { fileURL.path }

    func write(_ message: String) {
        let now = Date()
        let entry = Entry(timestamp: now, message: message)
        lock.lock()
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        let snapshotCount = entries.count
        _ = snapshotCount
        lock.unlock()

        NSLog("[QuietButton] %@", message)
        appendToDisk(timestamp: now, message: message)
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
        write("Debug log cleared")
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).suffix(maxEntries)
        var loaded: [Entry] = []
        for line in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let tsText = obj["ts"] as? String,
                  let msg = obj["msg"] as? String,
                  let date = Self.formatter.date(from: tsText) else { continue }
            loaded.append(Entry(timestamp: date, message: msg))
        }
        entries = loaded
    }

    private func appendToDisk(timestamp: Date, message: String) {
        let record: [String: Any] = [
            "ts": Self.formatter.string(from: timestamp),
            "msg": message,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: record),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            if let bytes = line.data(using: .utf8) {
                try? handle.write(contentsOf: bytes)
            }
        } else {
            try? line.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }
}

/// Convenience verbs used across services so call sites stay terse.
func dbg(_ message: String) {
    DebugLog.shared.write(message)
}

func dbg(_ format: String, _ args: CVarArg...) {
    let message = String(format: format, arguments: args)
    DebugLog.shared.write(message)
}
