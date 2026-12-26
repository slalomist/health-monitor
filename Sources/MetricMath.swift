import Foundation

struct CounterPair {
    let first: UInt64
    let second: UInt64

    func delta(from previous: CounterPair) -> CounterPair? {
        guard first >= previous.first, second >= previous.second else { return nil }
        return CounterPair(first: first - previous.first, second: second - previous.second)
    }
}

enum MetricMath {
    static func ratio(_ value: UInt64, of total: UInt64) -> Double? {
        guard total > 0 else { return nil }
        return 100 * Double(min(value, total)) / Double(total)
    }

    static func cpuLoad(_ current: CounterPair, after previous: CounterPair) -> Double? {
        guard let delta = current.delta(from: previous) else { return nil }
        return ratio(delta.first, of: delta.first + delta.second)
    }

    static func processLoad(_ current: UInt64, after previous: UInt64?, elapsedTicks: UInt64) -> Double? {
        guard let previous, current >= previous, elapsedTicks > 0 else { return nil }
        return 100 * Double(current - previous) / Double(elapsedTicks)
    }

    static func networkRate(_ current: [String: CounterPair], after previous: [String: CounterPair],
                            seconds: Double) -> (received: Double, sent: Double)? {
        guard seconds > 0 else { return nil }
        let deltas = current.compactMap { name, counters in
            previous[name].flatMap { counters.delta(from: $0) }
        }
        guard !deltas.isEmpty else { return nil }
        return (deltas.reduce(0) { $0 + Double($1.first) } / seconds,
                deltas.reduce(0) { $0 + Double($1.second) } / seconds)
    }
}

enum MetricText {
    static func memory(_ value: UInt64) -> String {
        L10n.text("%@ GB", number(Double(value) / 1_073_741_824, decimals: 1))
    }

    static func residentMemory(_ value: UInt64) -> String {
        switch value {
        case 1_073_741_824...: memory(value)
        case 1_048_576...: L10n.text("%@ MB", number(Double(value) / 1_048_576, decimals: 1))
        case 1_024...: L10n.text("%@ KB", number(Double(value) / 1_024, decimals: 0))
        default: L10n.text("%@ B", number(Double(value), decimals: 0))
        }
    }

    static func bytes(_ value: UInt64, locale: Locale = .current) -> String {
        L10n.text("%@ GB", number(Double(value) / 1_000_000_000, decimals: 1, locale: locale))
    }

    static func percent(_ value: Double, locale: Locale = .current) -> String {
        "\(number(value, decimals: 0, locale: locale))%"
    }

    static func processPercent(_ value: Double, locale: Locale = .current) -> String {
        if value > 0, value < 0.01 { return "<\(number(0.01, decimals: 2, locale: locale))%" }
        return "\(number(value, decimals: 2, locale: locale))%"
    }

    static func temperature(_ value: Double) -> String {
        "\(number(value, decimals: 1)) °C"
    }

    static func speed(_ value: Double, locale: Locale = .current) -> String {
        if value >= 1_000_000 {
            return L10n.text("%@ MB/s", number(value / 1_000_000, decimals: 1, locale: locale))
        }
        if value >= 1_000 {
            return L10n.text("%@ KB/s", number(value / 1_000, decimals: 1, locale: locale))
        }
        return L10n.text("%@ B/s", number(value, decimals: 0, locale: locale))
    }

    private static func number(_ value: Double, decimals: Int, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(0...decimals)).locale(locale))
    }
}
