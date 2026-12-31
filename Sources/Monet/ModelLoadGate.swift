import Foundation

/// Serialises heavyweight model loads.
///
/// Moonshine (ONNX Runtime) and the MLX models each pull a large model into memory
/// and initialise their own runtimes. Loading both at once segfaults inside
/// ONNX Runtime's graph loader, so every load goes through this gate.
actor ModelLoadGate {
    static let shared = ModelLoadGate()

    private var isLoading = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        while isLoading {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        isLoading = true
        defer {
            isLoading = false
            let next = waiters
            waiters = []
            for continuation in next { continuation.resume() }
        }
        return try await work()
    }
}
