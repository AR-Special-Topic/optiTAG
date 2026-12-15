import Foundation

struct BenchmarkStatistics {
    let total: Double
    let mean: Double
    let median: Double
    let minimum: Double
    let maximum: Double
    let standardDeviation: Double

    init?(milliseconds: [Double]) {
        guard !milliseconds.isEmpty else { return nil }
        let sorted = milliseconds.sorted()
        total = milliseconds.reduce(0, +)
        let average = total / Double(milliseconds.count)
        mean = average
        let middle = sorted.count / 2
        median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        minimum = sorted[0]
        maximum = sorted[sorted.count - 1]
        standardDeviation = sqrt(milliseconds.reduce(0) { $0 + pow($1 - average, 2) } / Double(milliseconds.count))
    }
}

final class BenchmarkCancellation {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Synchronous core, called only on the benchmark queue. Durations are milliseconds.
struct RecognitionBenchmark {
    static let iterations = 20

    enum Event {
        case loaded(Double)
        case iteration(Double)
    }

    // Factory creates one fresh engine and returns the operation used for all 20 rounds.
    // Injection keeps execution count, failure and cancellation independently testable.
    static func run(
        cancellation: BenchmarkCancellation,
        makeOperation: () throws -> () throws -> Void,
        clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        event: (Event) -> Void
    ) throws {
        guard !cancellation.isCancelled else { return }
        let loadStart = clock()
        let operation = try makeOperation()
        event(.loaded((clock() - loadStart) * 1000))
        for _ in 0..<iterations {
            guard !cancellation.isCancelled else { return }
            let elapsed = try autoreleasepool { () throws -> Double in
                let start = clock()
                try operation()
                return (clock() - start) * 1000
            }
            event(.iteration(elapsed))
        }
    }
}
