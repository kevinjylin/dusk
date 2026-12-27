import AppKit

/// Corrections are local to a narrow part of the original curve. This keeps a
/// nighttime adjustment from shifting the entire daytime brightness range.
struct LearningCurve: Codable {
    struct Point: Codable {
        var input: Double
        var output: Double
    }
    private(set) var points: [Int: Point] = [:]
    mutating func learn(input: Double, output: Double) {
        guard output > -1 else { return }
        points[Int((input * 20).rounded())] = Point(input: input, output: output)
    }
    func predict(_ x: Double) -> Double {
        let left = points.values.filter { $0.input <= x }.max { $0.input < $1.input }
        let right = points.values.filter { $0.input > x }.min { $0.input < $1.input }
        if let a = left, let b = right, b.input - a.input <= 0.3 {
            return a.output + (b.output - a.output) * (x - a.input) / (b.input - a.input)
        }
        let point = [left, right].compactMap { $0 }.min { abs($0.input - x) < abs($1.input - x) }
        guard let point else { return x }
        let weight = max(0, 1 - abs(x - point.input) / 0.15)
        return x + weight * (point.output - x)
    }
}
