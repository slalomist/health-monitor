import Foundation

enum Checks {
    static func run() -> Int32 {
        let locale = Locale(identifier: "en_US_POSIX")
        let memory = MetricText.memory(17_179_869_184) == "16 ГБ"
        let formatting = MetricText.bytes(500_000_000_000, locale: locale) == "500 ГБ"
            && MetricText.percent(25, locale: locale) == "25%"
            && MetricMath.ratio(125_000_000_000, of: 500_000_000_000) == 25
            && MetricMath.ratio(0, of: 0) == nil

        let former = CounterPair(first: 400, second: 600)
        let current = CounterPair(first: 450, second: 750)
        let cpu = MetricMath.cpuLoad(current, after: former) == 25
            && MetricMath.cpuLoad(former, after: former) == nil
            && MetricMath.cpuLoad(former, after: current) == nil

        let processes = MetricMath.processLoad(1_000, after: 0, elapsedTicks: 2_000_000) == 0.05
            && MetricMath.processLoad(10, after: 10, elapsedTicks: 2) == 0
            && MetricMath.processLoad(10, after: nil, elapsedTicks: 2) == nil
            && MetricMath.processLoad(0, after: 10, elapsedTicks: 2) == nil
            && MetricMath.processLoad(3, after: 0, elapsedTicks: 2) == 150
            && MetricText.processPercent(0) == "0%"
            && MetricText.processPercent(0.05) == "0,05%"
            && MetricText.processPercent(0.001) == "<0,01%"

        let rates = MetricMath.networkRate(
            ["en0": .init(first: 1_600, second: 800), "en1": .init(first: 8_000, second: 9_000)],
            after: ["en0": .init(first: 1_000, second: 600), "en2": .init(first: 200, second: 300)],
            seconds: 2)
        let network = rates?.received == 300 && rates?.sent == 100
            && MetricMath.networkRate(["en0": former], after: ["en0": current], seconds: 2) == nil
            && MetricMath.networkRate(["en0": current], after: ["en0": former], seconds: 0) == nil

        let devices = DeviceCharge.bluetooth(["SPBluetoothDataType": [[
            "device_connected": [
                ["Mouse": ["device_batteryLevelMain": " 72 %"]],
                ["Buds": ["device_batteryLevelLeft": 44, "device_batteryLevelRight": "0%", "device_batteryLevelCase": 95]],
                ["Unknown": ["device_batteryLevelMain": 105]]
            ],
            "device_not_connected": [["Offline": ["device_batteryLevelMain": 77]]]
        ]]])
        let bluetooth = devices.map(\.level) == ["Л 44% · П 0% · Кейс 95%", "72%", "Нет данных"]
            && DeviceCharge.percent(true) == nil && DeviceCharge.percent("-1") == nil
        let phone = DeviceCharge.phone(text: "85%\n", age: 120) == .init(name: "iPhone · 2 мин назад", level: "85%")
            && DeviceCharge.phone(text: "85", age: 86400) == nil
            && DeviceCharge.phone(text: "85", age: -1) == nil
            && DeviceCharge.phone(text: "bad", age: 1) == nil
        let pressure = !MonitorModel.needsMemory(nil) && !MonitorModel.needsMemory(.normal)
            && MonitorModel.needsMemory(.elevated) && MonitorModel.needsMemory(.critical)
        var mouse = [DeviceCharge(name: "Magic Mouse (Александр)", level: "Нет данных")]
        let reading = DeviceCharge(name: mouse[0].name, level: "85%")
        DeviceCharge.merge(reading, into: &mouse)
        DeviceCharge.merge(reading, into: &mouse)
        let checks = [("Magic Mouse HID fallback without duplicates", mouse == [reading]),
                      ("connected devices and split charge", bluetooth),
                      ("iPhone freshness and validation", phone),
                      ("memory warning policy", pressure),
                      ("decimal bytes and percentages", formatting),
                      ("installed memory in binary units", memory),
                      ("interval CPU load and reset", cpu),
                      ("per-process CPU and small percentages", processes),
                      ("interval network rates and interface changes", network)]
        for (name, passed) in checks {
            print("\(passed ? "PASS" : "FAIL") \(name)")
        }
        let passed = checks.filter { $0.1 }.count
        print("\(passed)/\(checks.count) checks passed")
        return passed == checks.count ? 0 : 1
    }
}
