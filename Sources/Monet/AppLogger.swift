import Foundation

enum AppLogger {
    private static let lock = NSLock()
    private static let maximumLogBytes: UInt64 = 512 * 1_024

    static func startSession() {
        lock.lock()
        defer { lock.unlock() }
        do {
            let url = try logURL()
            try Data().write(to: url, options: .atomic)
        } catch {
            NSLog("Monet log reset failed: %@", error.localizedDescription)
        }
    }

    static func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        NSLog("%@", message)

        lock.lock()
        defer { lock.unlock() }
        do {
            let url = try logURL()
            if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber,
               size.uint64Value >= maximumLogBytes {
                try Data().write(to: url, options: .atomic)
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            if let data = line.data(using: .utf8) {
                try handle.write(contentsOf: data)
            }
            try handle.close()
        } catch {
            NSLog("Monet log write failed: %@", error.localizedDescription)
        }
    }

    static let fileURL: URL = {
        if ProcessInfo.processInfo.environment["MONET_HOME"]?.isEmpty == false {
            return StorageLocations.root.appendingPathComponent("Monet.log")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Monet.log")
    }()

    private static func logURL() throws -> URL {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return fileURL
    }
}
