import CryptoKit
import Foundation

/// Downloads a set of files into a directory with accurate, byte-weighted
/// progress. Files land in a staging folder and are moved into place only
/// when everything succeeded, so a cancelled download never looks installed.
nonisolated enum FileDownloader {
    struct Item: Sendable {
        let url: URL
        let fileName: String
        /// Known size, which saves a HEAD request.
        var size: Int64? = nil
        /// Checked once the file has arrived.
        var sha256: String? = nil
        var bearerToken: String? = nil
    }

    static func download(_ items: [Item], to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent)-partial", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        let sizes = try await withThrowingTaskGroup(of: (Int, Int64).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask {
                    if let size = item.size { return (index, size) }
                    return (index, try await contentLength(of: item.url))
                }
            }
            var sizes = [Int64](repeating: 0, count: items.count)
            for try await (index, size) in group { sizes[index] = size }
            return sizes
        }
        let total = max(sizes.reduce(0, +), 1)
        var completed: Int64 = 0

        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let base = completed
            let file = try await downloadOne(item.url, token: item.bearerToken) { written in
                progress(Double(base + written) / Double(total))
            }
            if let expected = item.sha256, try await Task.detached(operation: { try sha256(of: file) }).value != expected {
                try? fm.removeItem(at: file)
                throw DownloadError.corrupted(item.fileName)
            }
            let target = staging.appendingPathComponent(item.fileName)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: file, to: target)
            completed += sizes[index]
            progress(Double(completed) / Double(total))
        }

        try? fm.removeItem(at: destination)
        try fm.moveItem(at: staging, to: destination)
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func contentLength(of url: URL) async throws -> Int64 {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        return max(response.expectedContentLength, 0)
    }

    private static func downloadOne(_ url: URL, token: String?, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = ProgressDelegate(onProgress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let onProgress: @Sendable (Int64) -> Void
        var continuation: CheckedContinuation<URL, Error>?

        init(onProgress: @escaping @Sendable (Int64) -> Void) {
            self.onProgress = onProgress
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            onProgress(totalBytesWritten)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                continuation?.resume(throwing: DownloadError.status(http.statusCode))
                continuation = nil
                return
            }
            // The temporary file is deleted when this method returns.
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.moveItem(at: location, to: kept)
                continuation?.resume(returning: kept)
            } catch {
                continuation?.resume(throwing: error)
            }
            continuation = nil
        }

        /// Hugging Face redirects weights to a CDN; the user's token stays behind.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            var request = request
            if request.url?.host != task.originalRequest?.url?.host { request.setValue(nil, forHTTPHeaderField: "Authorization") }
            completionHandler(request)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                continuation?.resume(throwing: error)
                continuation = nil
            }
        }
    }
}

enum DownloadError: LocalizedError {
    case status(Int)
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .status(401), .status(403): "This model needs access. Accept its terms on Hugging Face, then add a token in Settings."
        case .status(404): "A file in this model is missing on Hugging Face."
        case .status(429): "Hugging Face is limiting requests. Try again in a few minutes."
        case .status(let code): "Hugging Face answered with error \(code)."
        case .corrupted(let name): "\(name) arrived damaged. Try the download again."
        }
    }
}
