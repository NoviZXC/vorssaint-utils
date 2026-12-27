// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Pulse's iPhone battery (https://github.com/NoviZXC/pulse), read here through
// macOS's own MobileDevice framework instead of libimobiledevice. Personal
// build, not part of upstream Vorssaint.

import AppKit
import SwiftUI

/// A reading of a paired iPhone's battery.
struct PulsePhoneReading: Codable, Equatable {
    var date: Date
    var percent: Int
    var isCharging: Bool
    var isPluggedIn: Bool
    /// The iPhone's own figure: to empty, or to full while charging.
    var minutes: Int?
}

/// An iPhone's readings: the last one, and the changes in charge before it,
/// which show how fast it's used.
struct PulsePhone: Codable, Equatable {
    var readings: [PulsePhoneReading] = []

    static let retention: TimeInterval = 7 * 86_400
    /// Percentages are whole, so a small drop measures little.
    static let sessionMinimum = (minutes: 60.0, drop: 3.0)
    static let usualMinimum = (minutes: 240.0, drop: 10.0)
    /// How much the usual pace counts beside this discharge's, in minutes.
    static let usualWeight = 180.0
    /// Longer without a reading, the iPhone may have been charged in between.
    static let longestGap: TimeInterval = 6 * 3600
    static let longestEstimate = 48 * 60.0

    var last: PulsePhoneReading? { readings.last }

    /// Keeps the first and last reading of each charge level and state.
    mutating func add(_ reading: PulsePhoneReading) {
        func isSameLevel(_ other: PulsePhoneReading) -> Bool {
            other.percent == reading.percent && other.isPluggedIn == reading.isPluggedIn
                && other.isCharging == reading.isCharging
        }
        if readings.count > 1, let last, isSameLevel(last), isSameLevel(readings[readings.count - 2]),
           // Within the longest gap, so a level held for hours still counts as seen.
           reading.date.timeIntervalSince(readings[readings.count - 2].date) < Self.longestGap {
            readings.removeLast()
        }
        readings.append(reading)
        readings.removeAll { $0.date < reading.date.addingTimeInterval(-Self.retention) }
    }

    /// Minutes left as of the last reading. Its own pace since it was unplugged
    /// and over the last days, idle time included, says more than the iPhone's
    /// figure, which goes by the moment it was read, usually locked.
    var minutesLeft: Int? {
        guard let last else { return nil }
        if last.isPluggedIn { return last.isCharging ? last.minutes : nil }
        typealias Use = (minutes: Double, drop: Double)
        var seen: Use = (0, 0)
        let steps = zip(readings, readings.dropFirst()).map { from, to in
            let use: Use = (to.date.timeIntervalSince(from.date) / 60, Double(from.percent - to.percent))
            let isSeen = !from.isPluggedIn && !to.isPluggedIn && use.drop >= 0 && use.minutes <= Self.longestGap / 60
            if isSeen { seen = (seen.minutes + use.minutes, seen.drop + use.drop) }
            return (from: from, to: to, use: use, isSeen: isSeen)
        }
        let seenPace = seen.minutes > 0 ? seen.drop / seen.minutes : 0
        var usual: Use = (0, 0), session: Use = (0, 0)
        for step in steps {
            // Away from the Mac for hours it may have been charged, so the drop is
            // the least it used. That counts when it's still more than at home:
            // left out, only the idle hours near the Mac would.
            let counts = step.isSeen || !step.to.isPluggedIn && step.use.drop > 0 && step.use.minutes > 0
                && step.use.drop / step.use.minutes > seenPace
            if step.from.isPluggedIn || !counts { session = (0, 0) }
            guard counts else { continue }
            usual = (usual.minutes + step.use.minutes, usual.drop + step.use.drop)
            session = (session.minutes + step.use.minutes, session.drop + step.use.drop)
        }
        let perMinute: Double
        if usual.minutes >= Self.usualMinimum.minutes, usual.drop >= Self.usualMinimum.drop {
            perMinute = (session.drop + usual.drop / usual.minutes * Self.usualWeight)
                / (session.minutes + Self.usualWeight)
        } else if session.minutes >= Self.sessionMinimum.minutes, session.drop >= Self.sessionMinimum.drop {
            perMinute = session.drop / session.minutes
        } else {
            return last.minutes
        }
        return Int(min(Double(last.percent) / perMinute, Self.longestEstimate).rounded())
    }

    /// "96% · 14 h left", with how old the reading is once that matters.
    func summary(now: Date) -> String? {
        guard let last else { return nil }
        let age = max(Int(now.timeIntervalSince(last.date) / 60), 0)
        var parts = ["\(last.percent)%"]
        if last.isPluggedIn && !last.isCharging {
            parts.append(last.percent >= 100 ? "Fully charged" : "Plugged in")
        } else if let minutes = minutesLeft.map({ $0 - age }), minutes > 0 {
            // Whole hours past ten: it's no more exact than that.
            let text = PulseDuration.readable(minutes >= 600 ? Int((Double(minutes) / 60).rounded()) * 60 : minutes)
            parts.append(last.isCharging ? "\(text) until full" : "\(text) left")
        } else if last.isCharging {
            parts.append("Charging")
        }
        if age >= Self.staleMinutes { parts.append("\(PulseDuration.readable(age >= 60 ? age / 60 * 60 : age)) ago") }
        return parts.joined(separator: " · ")
    }

    static let staleMinutes = 15
}

/// Reads the battery of the iPhones paired with this Mac, over a cable or over
/// Wi-Fi. A locked iPhone joins Wi-Fi for only seconds at a time, so it's read
/// as macOS reports it, not on a schedule.
final class PulsePhoneBattery: ObservableObject {
    static let shared = PulsePhoneBattery()
    static let enabledKey = "pulse.showPhone"
    private static let storeKey = "pulse.phones"

    /// Each read wakes the iPhone's radio, so they're spaced out.
    private static let interval: TimeInterval = 5 * 60
    /// With the panel open, anything older than this is read again.
    private static let openInterval: TimeInterval = 30
    /// Past this the last reading says nothing about now.
    private static let longestAge: TimeInterval = 24 * 3600

    /// By device identifier.
    @Published private var phones: [String: PulsePhone] = [:]
    /// The devices macOS has a connection to now; one can have two, by cable and Wi-Fi.
    private var connected: [String: [PulseMobileDevice.Device]] = [:]
    /// iPads and the like, once found not to be an iPhone.
    private var others = Set<String>()
    private var reading = Set<String>()
    private var timer: Timer?
    private var started = false
    private let queue = DispatchQueue(label: "io.github.novizxc.vorssaint.phone", qos: .utility,
                                      attributes: .concurrent)

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// The iPhone read last, for the panel's line.
    var summary: String? {
        guard Self.isEnabled, let phone = phones.values.max(by: {
            ($0.last?.date ?? .distantPast) < ($1.last?.date ?? .distantPast)
        }), let last = phone.last, Date().timeIntervalSince(last.date) < Self.longestAge else { return nil }
        return phone.summary(now: Date())
    }

    /// Call on the main thread. Does nothing while turned off in Settings.
    func start() {
        guard Self.isEnabled, !started else { return }
        started = true
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let saved = try? JSONDecoder().decode([String: PulsePhone].self, from: data) { phones = saved }
        NotificationCenter.default.addObserver(forName: .menuPanelWillShow, object: nil, queue: .main) { [weak self] _ in
            // The line counts from now, and a connected iPhone can say more.
            self?.objectWillChange.send()
            self?.readConnected(olderThan: Self.openInterval)
        }
        PulseMobileDevice.shared?.observe { [weak self] device, isConnected in
            guard let self else { return }
            var devices = self.connected[device.identifier] ?? []
            devices.removeAll { $0.pointer == device.pointer }
            if isConnected { devices.append(device) }
            self.connected[device.identifier] = devices.isEmpty ? nil : devices
            if isConnected { self.read(device.identifier, olderThan: Self.interval) }
            self.schedule()
        }
    }

    /// An iPhone on a cable stays connected, so it's read again from time to time.
    private func schedule() {
        guard connected.isEmpty != (timer == nil) else { return }
        timer?.invalidate()
        timer = connected.isEmpty ? nil : Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            self?.readConnected(olderThan: Self.interval / 2)
        }
        timer?.tolerance = 30
    }

    private func readConnected(olderThan age: TimeInterval) {
        for id in connected.keys { read(id, olderThan: age) }
    }

    /// Reads over the newest connection. If that fails while there's still one,
    /// tries once more: the next may be long in coming.
    private func read(_ id: String, olderThan age: TimeInterval, isRetry: Bool = false) {
        guard Self.isEnabled, !reading.contains(id), !others.contains(id), let device = connected[id]?.last,
              phones[id]?.last.map({ abs($0.date.timeIntervalSinceNow) > age }) ?? true else { return }
        reading.insert(id)
        queue.async {
            let result = PulseMobileDevice.shared?.battery(of: device) ?? .failed
            DispatchQueue.main.async {
                self.reading.remove(id)
                switch result {
                case .notPhone:
                    self.others.insert(id)
                case .failed:
                    if !isRetry { self.read(id, olderThan: age, isRetry: true) }
                case let .reading(reading):
                    self.phones[id, default: PulsePhone()].add(reading)
                    if let data = try? JSONEncoder().encode(self.phones) {
                        UserDefaults.standard.set(data, forKey: Self.storeKey)
                    }
                }
            }
        }
    }
}

/// The parts of macOS's MobileDevice framework, which Finder uses, that
/// reading a battery takes. Nil where a macOS version lacks any of them.
final class PulseMobileDevice: @unchecked Sendable {
    static let shared = PulseMobileDevice()

    /// Keeps the framework's device alive while it's in use.
    final class Device: @unchecked Sendable {
        let reference: AnyObject
        let identifier: String
        init(reference: AnyObject, identifier: String) {
            self.reference = reference
            self.identifier = identifier
        }
        var pointer: UnsafeRawPointer { UnsafeRawPointer(Unmanaged.passUnretained(reference).toOpaque()) }
    }

    /// What the framework passes to the callback.
    private struct Event {
        var device: UnsafeRawPointer?
        var kind: UInt32
        static let connected: UInt32 = 1, disconnected: UInt32 = 2
    }

    private typealias Callback = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
    private typealias Subscribe = @convention(c) (
        Callback, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeRawPointer?>) -> Int32
    private typealias Call = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias CopyIdentifier = @convention(c) (UnsafeRawPointer) -> Unmanaged<CFString>?
    private typealias CopyValue = @convention(c) (UnsafeRawPointer, CFString?, CFString?) -> Unmanaged<CFTypeRef>?
    private typealias StartService = @convention(c) (
        UnsafeRawPointer, CFString, CFDictionary?, UnsafeMutablePointer<UnsafeRawPointer?>) -> Int32
    private typealias Send = @convention(c) (UnsafeRawPointer, CFPropertyList, CFPropertyListFormat) -> Int32
    private typealias Receive = @convention(c) (
        UnsafeRawPointer, UnsafeMutablePointer<Unmanaged<CFPropertyList>?>, UnsafeMutablePointer<CFPropertyListFormat>?) -> Int32

    private let subscribe: Subscribe
    private let connect, disconnect, isPaired, validatePairing, startSession, stopSession: Call
    private let copyIdentifier: CopyIdentifier
    private let copyValue: CopyValue
    private let startService: StartService
    private let send: Send
    private let receive: Receive
    private let socket, invalidate: Call
    private var handler: ((Device, Bool) -> Void)?

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW)
        else { return nil }
        func load<T>(_ name: String, _: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: T.self) } }
        guard let subscribe = load("AMDeviceNotificationSubscribe", Subscribe.self),
              let connect = load("AMDeviceConnect", Call.self),
              let disconnect = load("AMDeviceDisconnect", Call.self),
              let isPaired = load("AMDeviceIsPaired", Call.self),
              let validatePairing = load("AMDeviceValidatePairing", Call.self),
              let startSession = load("AMDeviceStartSession", Call.self),
              let stopSession = load("AMDeviceStopSession", Call.self),
              let copyIdentifier = load("AMDeviceCopyDeviceIdentifier", CopyIdentifier.self),
              let copyValue = load("AMDeviceCopyValue", CopyValue.self),
              let startService = load("AMDeviceSecureStartService", StartService.self),
              let send = load("AMDServiceConnectionSendMessage", Send.self),
              let receive = load("AMDServiceConnectionReceiveMessage", Receive.self),
              let socket = load("AMDServiceConnectionGetSocket", Call.self),
              let invalidate = load("AMDServiceConnectionInvalidate", Call.self) else { return nil }
        (self.subscribe, self.connect, self.disconnect, self.isPaired) = (subscribe, connect, disconnect, isPaired)
        (self.validatePairing, self.startSession, self.stopSession) = (validatePairing, startSession, stopSession)
        (self.copyIdentifier, self.copyValue, self.startService) = (copyIdentifier, copyValue, startService)
        (self.send, self.receive, self.socket, self.invalidate) = (send, receive, socket, invalidate)
    }

    /// Reports devices as they connect and disconnect, on the main thread,
    /// from which it must be called, once.
    func observe(_ handler: @escaping (Device, Bool) -> Void) {
        self.handler = handler
        let callback: Callback = { event, _ in
            guard let event = event?.load(as: Event.self), let pointer = event.device,
                  let shared = PulseMobileDevice.shared,
                  event.kind == Event.connected || event.kind == Event.disconnected,
                  let identifier = shared.copyIdentifier(pointer)?.takeRetainedValue() as String? else { return }
            let device = Device(reference: Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue(),
                                identifier: identifier)
            shared.handler?(device, event.kind == Event.connected)
        }
        var subscription: UnsafeRawPointer?
        _ = subscribe(callback, 0, 0, nil, &subscription)
    }

    enum Result {
        case reading(PulsePhoneReading)
        case notPhone
        /// Out of reach by now, or it doesn't trust this Mac.
        case failed
    }

    /// Never asks a device to pair. Blocking; call off the main thread.
    func battery(of device: Device) -> Result {
        let pointer = device.pointer
        guard connect(pointer) == 0 else { return .failed }
        defer { _ = disconnect(pointer) }
        guard isPaired(pointer) == 1, validatePairing(pointer) == 0, startSession(pointer) == 0 else { return .failed }
        defer { _ = stopSession(pointer) }
        guard let kind = copyValue(pointer, nil, "DeviceClass" as CFString)?.takeRetainedValue() as? String
        else { return .failed }
        guard kind == "iPhone" else { return .notPhone }
        guard let battery = copyValue(pointer, "com.apple.mobile.battery" as CFString, nil)?.takeRetainedValue()
                as? [String: Any],
              let percent = battery["BatteryCurrentCapacity"] as? Int, (0...100).contains(percent) else { return .failed }
        let isCharging = battery["BatteryIsCharging"] as? Bool ?? false
        // 65535 while the gauge is still working it out.
        let minutes = (powerSource(of: pointer)?["TimeRemaining"] as? Int).flatMap { (1..<10_000).contains($0) ? $0 : nil }
        return .reading(PulsePhoneReading(
            date: Date(), percent: percent, isCharging: isCharging && percent < 100,
            isPluggedIn: battery["ExternalConnected"] as? Bool ?? isCharging, minutes: minutes))
    }

    /// The iPhone's battery entry in its IORegistry, from its diagnostics service.
    private func powerSource(of pointer: UnsafeRawPointer) -> [String: Any]? {
        var service: UnsafeRawPointer?
        guard startService(pointer, "com.apple.mobile.diagnostics_relay" as CFString, nil, &service) == 0,
              let service else { return nil }
        defer {
            _ = invalidate(service)
            Unmanaged<AnyObject>.fromOpaque(service).release()
        }
        // An iPhone that leaves Wi-Fi midway mustn't hold this up.
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(socket(service), SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let request = ["Request": "IORegistry", "EntryClass": "IOPMPowerSource"] as CFDictionary
        var reply: Unmanaged<CFPropertyList>?
        guard send(service, request, .xmlFormat_v1_0) == 0, receive(service, &reply, nil) == 0,
              let message = reply?.takeRetainedValue() as? [String: Any],
              let diagnostics = message["Diagnostics"] as? [String: Any] else { return nil }
        return diagnostics["IORegistry"] as? [String: Any]
    }
}

/// The iPhone's charge and time left, on one line above the panel's buttons.
struct PulsePhoneLine: View {
    @ObservedObject private var phone = PulsePhoneBattery.shared
    @AppStorage(PulsePhoneBattery.enabledKey) private var enabled = true

    /// What the line adds to the panel's height, with its spacing.
    static var height: CGFloat { PulsePhoneBattery.shared.summary == nil ? 0 : 16 + spacing }
    static let spacing: CGFloat = 8

    var body: some View {
        if enabled, let summary = phone.summary {
            HStack(spacing: 6) {
                Image(systemName: "iphone")
                Text("iPhone")
                Spacer(minLength: 8)
                Text(summary).monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(height: 16)
            .accessibilityElement(children: .combine)
        }
    }
}

extension View {
    /// Puts the iPhone's line above the panel's buttons.
    @ViewBuilder
    func pulsePhoneLine(shown: Bool) -> some View {
        if shown {
            VStack(spacing: PulsePhoneLine.spacing) {
                PulsePhoneLine()
                self
            }
        } else {
            self
        }
    }
}
