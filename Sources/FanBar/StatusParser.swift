import Foundation

struct FanReading: Identifiable {
    let index: Int
    let rpm: Int
    let targetRpm: Int
    let minRpm: Int
    let maxRpm: Int
    let forced: Bool
    var id: Int { index }

    var targetPercent: Int { percentOfRange(targetRpm) }
    var actualFraction: Double { Double(percentOfRange(rpm)) / 100 }
    var targetFraction: Double { Double(targetPercent) / 100 }

    func rpm(atPercent percent: Int) -> Int {
        minRpm + Int((Double(maxRpm - minRpm) * Double(percent) / 100).rounded())
    }

    private func percentOfRange(_ value: Int) -> Int {
        guard maxRpm > minRpm else { return 0 }
        let percent = Double(value - minRpm) / Double(maxRpm - minRpm) * 100
        return Int(percent.rounded()).clamped(to: 0...100)
    }
}

struct TemperatureReading: Identifiable {
    let group: String
    let maxCelsius: Double
    var id: String { group }
}

struct Snapshot {
    let fans: [FanReading]
    let temperatures: [TemperatureReading]
    var anyForced: Bool { fans.contains { $0.forced } }
    var cpu: TemperatureReading? {
        temperatures.filter { $0.group.hasPrefix("CPU") }.max { $0.maxCelsius < $1.maxCelsius }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

enum StatusParseError: Error, CustomStringConvertible {
    case noFans(String)

    var description: String {
        switch self {
        case .noFans(let output): return "No fan lines in smcfan output:\n\(output)"
        }
    }
}

// Must match the printf formats of print_fans and print_temperature_summary in smcfan.c.
private let fanLinePattern = try! NSRegularExpression(
    pattern: #"fan (\d+):\s+(\d+) rpm \(\s*\d+%\)\s+target\s+(\d+)\s+range (\d+)-(\d+)\s+\[(auto|FORCED)\]"#)
private let temperatureLinePattern = try! NSRegularExpression(pattern: #"^\s{2}(\S.*?)\s+([\d.]+) C max"#)

func parseStatus(_ output: String) throws -> Snapshot {
    var fans: [FanReading] = []
    var temperatures: [TemperatureReading] = []
    for line in output.split(separator: "\n").map(String.init) {
        let lineRange = NSRange(line.startIndex..., in: line)
        func capture(_ match: NSTextCheckingResult, _ number: Int) -> String {
            String(line[Range(match.range(at: number), in: line)!])
        }
        if let match = fanLinePattern.firstMatch(in: line, range: lineRange) {
            fans.append(FanReading(index: Int(capture(match, 1))!,
                                   rpm: Int(capture(match, 2))!,
                                   targetRpm: Int(capture(match, 3))!,
                                   minRpm: Int(capture(match, 4))!,
                                   maxRpm: Int(capture(match, 5))!,
                                   forced: capture(match, 6) == "FORCED"))
        } else if let match = temperatureLinePattern.firstMatch(in: line, range: lineRange) {
            temperatures.append(TemperatureReading(group: capture(match, 1),
                                                   maxCelsius: Double(capture(match, 2))!))
        }
    }
    if fans.isEmpty { throw StatusParseError.noFans(output) }
    return Snapshot(fans: fans, temperatures: temperatures)
}
