import Foundation

/// Appends a small log next to the diagnostic output. Handy when the app runs as
/// a menu bar accessory with nowhere to print.
///
/// All file I/O and date formatting are serialized on a private utility queue;
/// callers must still never invoke `write(_:)` from a real-time audio callback.
enum AppLog {
    static let url: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        let directory = base.appendingPathComponent("Logs/Konvolusi")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("app.log")
    }()

    private static let queue = DispatchQueue(label: "com.xaepudin.konvolusi.log", qos: .utility)
    private static let formatter = ISO8601DateFormatter()
    private static let maxBytes: UInt64 = 2 * 1024 * 1024

    static func write(_ message: String) {
        let timestamp = Date()
        queue.async {
            let line = "[\(formatter.string(from: timestamp))] \(message)\n"
            let data = Data(line.utf8)
            rotateIfNeeded()
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static func rotateIfNeeded() {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? UInt64,
              size > maxBytes else { return }
        let backup = url.deletingLastPathComponent().appendingPathComponent("app.previous.log")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: url, to: backup)
    }
}
