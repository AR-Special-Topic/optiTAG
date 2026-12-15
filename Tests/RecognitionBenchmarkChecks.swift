import Foundation

@main struct RecognitionBenchmarkChecks {
    static func main() throws {
        func near(_ actual: Double, _ expected: Double) {
            precondition(abs(actual - expected) < 0.000001, "\(actual) != \(expected)")
        }
        precondition(BenchmarkStatistics(milliseconds: []) == nil)
        let stats = BenchmarkStatistics(milliseconds: [4, 1, 3, 2])!
        near(stats.total, 10)
        near(stats.mean, 2.5)
        near(stats.median, 2.5)
        near(stats.minimum, 1)
        near(stats.maximum, 4)
        near(stats.standardDeviation, sqrt(1.25))
        near(BenchmarkStatistics(milliseconds: [9, 1, 3])!.median, 3)
        near(BenchmarkStatistics(milliseconds: [7])!.standardDeviation, 0)

        var loads = 0
        var calls = 0
        var rounds: [Double] = []
        var time = 0.0
        try RecognitionBenchmark.run(cancellation: BenchmarkCancellation(), makeOperation: {
            loads += 1
            time += 0.25
            return { calls += 1; time += 0.01 }
        }, clock: { time }, event: {
            switch $0 {
            case .loaded(let duration): near(duration, 250)
            case .iteration(let duration): rounds.append(duration)
            }
        })
        precondition(loads == 1 && calls == 20 && rounds.count == 20)
        for duration in rounds { near(duration, 10) }
        near(BenchmarkStatistics(milliseconds: rounds)!.total, 200)

        enum TestFailure: Error { case expected }
        calls = 0
        rounds = []
        do {
            try RecognitionBenchmark.run(cancellation: BenchmarkCancellation(), makeOperation: {
                return {
                    calls += 1
                    if calls == 4 { throw TestFailure.expected }
                }
            }, event: { if case .iteration(let duration) = $0 { rounds.append(duration) } })
            fatalError("Expected failure")
        } catch TestFailure.expected {}
        precondition(calls == 4 && rounds.count == 3)

        let token = BenchmarkCancellation()
        calls = 0
        try RecognitionBenchmark.run(cancellation: token, makeOperation: {
            return { calls += 1; token.cancel() }
        }, event: { _ in })
        precondition(calls == 1)
        try RecognitionBenchmark.run(cancellation: token, makeOperation: {
            fatalError("Cancelled run must not load models")
        }, event: { _ in fatalError("Cancelled run must not emit events") })
        var events = 0
        do {
            try RecognitionBenchmark.run(cancellation: BenchmarkCancellation(), makeOperation: {
                throw TestFailure.expected
            }, event: { _ in events += 1 })
            fatalError("Expected initialization failure")
        } catch TestFailure.expected {}
        precondition(events == 0)
        print("Recognition benchmark checks passed: statistics, 20 rounds, timing boundaries, failures and cancellation")
    }
}
