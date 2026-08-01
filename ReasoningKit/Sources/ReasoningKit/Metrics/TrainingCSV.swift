import Foundation

/// One row of the book's GRPO metrics CSV (chapter 6 schema: step, loss,
/// mean reward, mean response length; chapter 7 adds advantage statistics
/// and policy entropy — the parser is tolerant of extended columns and keeps
/// them in `extras`).
public struct TrainingMetricsRow: Sendable, Equatable {
    public var step: Int
    public var loss: Double
    public var rewardAvg: Double
    public var avgResponseLength: Double
    /// Extended-metrics columns (ch. 7), keyed by header name.
    public var extras: [String: Double]

    public init(step: Int, loss: Double, rewardAvg: Double, avgResponseLength: Double, extras: [String: Double] = [:]) {
        self.step = step
        self.loss = loss
        self.rewardAvg = rewardAvg
        self.avgResponseLength = avgResponseLength
        self.extras = extras
    }
}

public struct TrainingMetricsSeries: Sendable, Equatable {
    /// Header names in file order.
    public var columns: [String]
    public var rows: [TrainingMetricsRow]

    public init(columns: [String], rows: [TrainingMetricsRow]) {
        self.columns = columns
        self.rows = rows
    }
}

/// Parser for the Mac training runs' CSVs — the tested unit behind the
/// training-run inspector screen (the Swift Charts UI stays untested).
public enum TrainingCSV {
    public static func parse(_ text: String) throws -> TrainingMetricsSeries {
        throw ReasoningKitError.unimplemented(#function)
    }

    public static func parse(contentsOf url: URL) throws -> TrainingMetricsSeries {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Renders a series back to CSV; parse(render(x)) round-trips row count
    /// (Ch07 test 8).
    public static func render(_ series: TrainingMetricsSeries) throws -> String {
        throw ReasoningKitError.unimplemented(#function)
    }
}
