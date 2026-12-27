// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse). Personal build, not
// part of upstream Vorssaint.

import AppKit
import IOKit

/// Feeds Pulse's time estimate with Vorssaint's power readings, and keeps the
/// minutes on battery it learns the Mac's usual power from. Every place that
/// shows a time reads this one figure.
final class PulseBatteryTimeKeeper: @unchecked Sendable {
    static let shared = PulseBatteryTimeKeeper(file: PulsePowerMinutes.file)

    /// The gauge refreshes about once a minute; more often would only be noise.
    private static let updateInterval: TimeInterval = 60
    private static let habitsInterval: TimeInterval = 3600

    private let lock = NSLock()
    private let file: URL
    private var estimator = PulseBatteryTimeEstimator()
    private var time: PulseBatteryTime?
    private var timeUpdated = Date.distantPast
    private var minutes: [PulsePowerMinute] = []
    private var minute = PulsePowerMinutes.Aggregator()
    private var isLoaded = false
    private var habitsUpdated: Date?
    /// Set between going to sleep and waking. macOS wakes the Mac briefly in
    /// between, and those readings say nothing about how it's used.
    private var isAsleep = false

    private init(file: URL) {
        self.file = file
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setAsleep(true)
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setAsleep(false)
        }
    }

    /// How long the battery will last or take to charge. Nil when nothing is
    /// counting down: full, or plugged in without charging.
    var current: PulseBatteryTime? {
        lock.lock(); defer { lock.unlock() }
        return time
    }

    /// Takes in a new power reading, and returns it with Pulse's time left in
    /// place of macOS's.
    func apply(to power: PowerReading) -> PowerReading {
        guard power.hasBattery else { return power }
        let now = Date()
        let limit = ChargeLimit.current.limitPercent
        let battery = Self.batteryRegistry()
        lock.lock(); defer { lock.unlock() }
        if isAsleep {
            // The figure from before is out of date by now.
            time = nil
        } else {
            save(power, now: now)
            guard let battery, update(power, battery: battery, limit: limit, now: now) else {
                time = nil
                return power
            }
        }
        var power = power
        power.timeRemainingSeconds = time?.minutesToEmpty.map { TimeInterval($0 * 60) }
        return power
    }

    /// False when the battery doesn't report enough; macOS's own time stands then.
    private func update(_ power: PowerReading, battery: [String: Any], limit: Int?, now: Date) -> Bool {
        var estimate: PulseBatteryTime?
        // Just unplugged, the battery can still report itself full.
        if !(battery["FullyCharged"] as? Bool == true && power.externalConnected) {
            guard let reading = Self.reading(power, battery: battery, date: now) else { return false }
            estimator.add(reading)
            if habitsUpdated.map({ now.timeIntervalSince($0) > Self.habitsInterval }) ?? true { learnHabits(now) }
            estimate = estimator.estimate(limitPercent: limit)
        }
        let isSameCountdown = estimate.map { new in time.map(new.continues) ?? false } ?? (time == nil)
        guard !isSameCountdown || now.timeIntervalSince(timeUpdated) >= Self.updateInterval else { return true }
        timeUpdated = now
        time = estimate
        return true
    }

    private func save(_ power: PowerReading, now: Date) {
        if !isLoaded {
            isLoaded = true
            minutes = PulsePowerMinutes.load(from: file, now: now)
        }
        if let watts = power.systemWatts,
           let finished = minute.add(watts: watts, at: now, chargePercent: power.chargePercent,
                                     onAdapter: power.externalConnected),
           // On the adapter, one minute marks the end of a discharge.
           !(finished.onAdapter && minutes.last?.onAdapter == true) {
            minutes.append(finished)
            PulsePowerMinutes.append(finished, to: file)
        }
    }

    private func learnHabits(_ now: Date) {
        habitsUpdated = now
        minutes.removeAll { $0.start < now.addingTimeInterval(-PulsePowerMinutes.retention) }
        // Minutes aren't saved while the Mac sleeps, so there are no sleeps to leave out.
        estimator.habits = PulseBatteryHabits(minutes: minutes, sleeps: [], now: now)
        estimator.resume(from: minutes, sleeps: [], now: now)
        timeUpdated = .distantPast
    }

    private func setAsleep(_ asleep: Bool) {
        lock.lock(); defer { lock.unlock() }
        isAsleep = asleep
        if asleep {
            time = nil
        } else if habitsUpdated != nil {
            learnHabits(Date())
        }
    }

    // MARK: Reading

    private static func batteryRegistry() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess
        else { return nil }
        return properties?.takeRetainedValue() as? [String: Any]
    }

    /// Nil when the battery doesn't report what an estimate needs: charge and
    /// voltage, with power on battery or current while charging.
    static func reading(_ power: PowerReading, battery: [String: Any],
                        date: Date) -> PulseBatteryTimeEstimator.Reading? {
        let data = battery["BatteryData"] as? [String: Any] ?? [:]
        func int(_ value: Any?) -> Int? { (value as? NSNumber).map { Int($0.int64Value) } }
        guard let full = int(battery["AppleRawMaxCapacity"]) ?? int(data["FullChargeCapacity"]), full > 0,
              let held = int(battery["AppleRawCurrentCapacity"]) ?? int(data["RemainingCapacity"]),
              let millivolts = int(battery["Voltage"]) ?? int(battery["AppleRawBatteryVoltage"]), millivolts > 0
        else { return nil }
        var charge = Double(held) / Double(full)
        // macOS's percentage is what the limit and the saved minutes go by, and it
        // can differ by a point or two; the gauge's own is finer within it.
        if let shown = power.chargePercent.map({ Double($0) / 100 }) {
            charge = min(max(charge, shown - 0.005), shown + 0.005)
        }
        let watts = power.systemWatts.flatMap { $0 > PulseBatteryHabits.minimumWatts ? $0 : nil }
            ?? power.batteryWatts.map { max(-$0, 0) }
        let milliamps = int(battery["InstantAmperage"]) ?? int(battery["Amperage"])
        if power.isCharging ? milliamps == nil : !power.externalConnected && watts == nil { return nil }
        let cellVoltages = data["CellVoltage"] as? [Any] ?? []
        let cells = cellVoltages.count > 1 ? cellVoltages.count : max(Int((Double(millivolts) / 3850).rounded()), 1)
        return .init(date: date, charge: min(max(charge, 0), 1),
                     ratedWattHours: Double(full) / 1000 * Double(cells)
                         * PulseBatteryTimeEstimator.Reading.averageCellVolts,
                     watts: watts, chargePerMinute: milliamps.map { Double($0) / Double(full) / 60 },
                     isPluggedIn: power.externalConnected, isCharging: power.isCharging)
    }
}

/// The saved minutes: one line each, `start,watts,charge,adapter`.
enum PulsePowerMinutes {
    static let retention: TimeInterval = 30 * 86_400

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.vorssaint.utils", isDirectory: true)
            .appendingPathComponent("pulse-power-minutes.csv")
    }

    /// Averages live readings by the minute.
    struct Aggregator {
        private var start: Date?
        private var sum = 0.0
        private var count = 0
        private var chargePercent: Int?
        private var onAdapter = false

        /// Returns the previous minute once a reading from another one arrives.
        mutating func add(watts: Double, at date: Date, chargePercent: Int?, onAdapter: Bool) -> PulsePowerMinute? {
            let current = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
            var finished: PulsePowerMinute?
            if let start, start != current {
                finished = PulsePowerMinute(start: start, averageWatts: sum / Double(count),
                                            chargePercent: self.chargePercent, onAdapter: self.onAdapter)
                (sum, count) = (0, 0)
            }
            start = current
            sum += watts
            count += 1
            self.chargePercent = chargePercent
            self.onAdapter = onAdapter
            return finished
        }
    }

    static func line(_ minute: PulsePowerMinute) -> String {
        "\(Int(minute.start.timeIntervalSince1970)),\(String(format: "%.2f", minute.averageWatts)),"
            + "\(minute.chargePercent.map(String.init) ?? ""),\(minute.onAdapter ? 1 : 0)\n"
    }

    static func parse(_ text: String) -> [PulsePowerMinute] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 4, let start = TimeInterval(parts[0]), let watts = Double(parts[1]),
                  start.isFinite, watts.isFinite else { return nil }
            return PulsePowerMinute(start: Date(timeIntervalSince1970: start), averageWatts: watts,
                                    chargePercent: Int(parts[2]), onAdapter: parts[3] == "1")
        }
    }

    /// Reads the saved minutes, and rewrites the file without the oldest ones.
    static func load(from file: URL, now: Date) -> [PulsePowerMinute] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let saved = parse(text)
        let kept = sortedByStart(saved.filter { $0.start >= now.addingTimeInterval(-retention) && $0.start <= now })
        if kept.count < saved.count {
            try? kept.map(line).joined().write(to: file, atomically: true, encoding: .utf8)
        }
        return kept
    }

    static func append(_ minute: PulsePowerMinute, to file: URL) {
        let data = Data(line(minute).utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Saved minutes are kept in order, so this is usually just a check.
    static func sortedByStart(_ minutes: [PulsePowerMinute]) -> [PulsePowerMinute] {
        let ordered = zip(minutes, minutes.dropFirst()).allSatisfy { $0.start <= $1.start }
        return ordered ? minutes : minutes.sorted { $0.start < $1.start }
    }
}
