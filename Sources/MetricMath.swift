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
        "\(number(Double(value) / 1_073_741_824, decimals: 1)) ГБ"
    }

    static func bytes(_ value: UInt64, locale: Locale = .init(identifier: "ru_RU")) -> String {
        "\(number(Double(value) / 1_000_000_000, decimals: 1, locale: locale)) ГБ"
    }

    static func percent(_ value: Double, locale: Locale = .init(identifier: "ru_RU")) -> String {
        "\(number(value, decimals: 0, locale: locale))%"
    }

    static func processPercent(_ value: Double) -> String {
        if value > 0, value < 0.01 { return "<0,01%" }
        return "\(number(value, decimals: 2))%"
    }

    static func temperature(_ value: Double) -> String {
        "\(number(value, decimals: 1)) °C"
    }

    static func speed(_ value: Double) -> String {
        if value >= 1_000_000 { return "\(number(value / 1_000_000, decimals: 1)) МБ/с" }
        if value >= 1_000 { return "\(number(value / 1_000, decimals: 1)) КБ/с" }
        return "\(number(value, decimals: 0)) Б/с"
    }

    private static func number(_ value: Double, decimals: Int,
                               locale: Locale = .init(identifier: "ru_RU")) -> String {
        value.formatted(.number.precision(.fractionLength(0...decimals)).locale(locale))
    }
}
