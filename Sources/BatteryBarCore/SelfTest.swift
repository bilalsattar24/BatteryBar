import Foundation

enum SelfTest {
    static func run() -> Bool {
        var failed = 0
        func check(_ name: String, _ condition: @autoclosure () -> Bool) {
            if condition() {
                print("ok   \(name)")
            } else {
                failed += 1
                print("FAIL \(name)")
            }
        }

        check("health", BatteryMath.healthPercent(currentMax: 8951, design: 8532) == 105)
        let celsius = BatteryMath.celsius(fromGasGauge: 1_913_651) ?? -1
        check("temperature", abs(celsius - 29.2) < 0.05)
        let watts = BatteryMath.watts(milliamps: -606, millivolts: 11_900)
        check("watts", abs(watts - 7.2114) < 0.001 && Format.watts(watts) == "7.2 Watts")
        check("duration", Format.duration(5 * 3600 + 46 * 60) == "5h 46m"
            && Format.duration(46 * 60) == "46m"
            && Format.duration(20) == "< 1m")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let manufactured = BatteryMath.parseMonthYear("Sep 2026", calendar: calendar)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 12))!
        check("age", manufactured != nil && BatteryMath.age(from: manufactured!, now: now, calendar: calendar) == "2 months")
        check("status", BatteryMath.healthStatus(from: "Good") == "Normal" && BatteryMath.healthStatus(from: "Fair") == "Fair")

        let log = """
        2026-11-06 17:17:27 -0800 Assertions Summary Using AC(Charge: 69)
        2026-11-06 17:20:38 -0800 Assertions Summary Using Batt(Charge: 69)
        2026-11-06 17:20:44 -0800 Assertions Summary Using AC(Charge: 69)
        2026-11-06 17:21:50 -0800 Assertions Summary Using Batt(Charge: 70)
        2026-11-06 22:36:18 -0800 Wake Using BATT (Charge:68%)
        """
        let start = PowerLog.batterySessionStart(in: log)
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        let parts = start.map { pacific.dateComponents([.hour, .minute, .second], from: $0) }
        check("power log", parts?.hour == 17 && parts?.minute == 21 && parts?.second == 50)
        check("power log ac", PowerLog.batterySessionStart(in: "2026-11-06 17:21:50 -0800 Assertions Summary Using AC(Charge: 70)\n") == nil)

        let modes = """
        Battery Power:
         powermode            1
        AC Power:
         powermode            2
        """
        let settings = EnergyModeParser.parse(modes)
        check("energy mode", settings.mode(pluggedIn: false) == .lowPower && settings.mode(pluggedIn: true) == .highPower)

        let json = """
        {"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Good"},"sppower_battery_model_info":{"sppower_battery_health_manufacture_date":"Sep 2026"}}]}
        """
        let profile = BatteryProfile.parse(json: json, now: now)
        let expectedAge = BatteryMath.parseMonthYear("Sep 2026").map { BatteryMath.age(from: $0, now: now) }
        check("profile", profile.healthStatus == "Normal"
            && profile.manufactureDate == "Sep 2026"
            && profile.age == expectedAge)

        if failed == 0 {
            print("All checks passed.")
            return true
        }
        print("\(failed) check(s) failed.")
        return false
    }
}
