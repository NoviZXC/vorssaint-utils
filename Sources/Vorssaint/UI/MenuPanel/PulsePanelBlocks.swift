// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse), itself based on
// Citrus Battery by Citrus Apps. Personal build, not part of upstream Vorssaint.

import SwiftUI

// The Power tab's ring, double bar and circles.

/// How the double bar shows charge and health.
enum PulseDoubleBarStyle: String {
    /// Two halves side by side, each from 0 to 100%.
    case split
    /// One bar as wide as the battery when new: charge, room left and wear.
    case single

    static let key = "pulse.doubleBarStyle"
}

/// A reading one of the circles can show.
enum PulseCircleReading: String, CaseIterable, Identifiable {
    case source, charge, health, cycles, time, temperature, power

    var id: String { rawValue }

    var title: String {
        switch self {
        case .source: return "Source"
        case .charge: return "Charge"
        case .health: return "Health"
        case .cycles: return "Cycles"
        case .time: return "Time"
        case .temperature: return "Temperature"
        case .power: return "Power"
        }
    }
}

/// What the four circles show. Saved as one string: `"source,health,cycles,time"`.
struct PulsePanelCircles: Equatable {
    static let key = "pulse.panelCircles"
    private(set) var readings: [PulseCircleReading]

    static let standard = PulsePanelCircles(readings: [.source, .health, .cycles, .time])

    static var current: PulsePanelCircles {
        PulsePanelCircles(stored: UserDefaults.standard.string(forKey: key))
    }

    private init(readings: [PulseCircleReading]) { self.readings = readings }

    /// Unknown or repeated names give way to unused readings.
    init(stored: String?) {
        var readings: [PulseCircleReading] = []
        let saved = (stored ?? "").split(separator: ",").compactMap { PulseCircleReading(rawValue: String($0)) }
        for reading in saved + Self.standard.readings + PulseCircleReading.allCases where !readings.contains(reading) {
            readings.append(reading)
        }
        self.readings = Array(readings.prefix(Self.standard.readings.count))
    }

    var stored: String { readings.map(\.rawValue).joined(separator: ",") }

    /// Shows `reading` in the circle at `index`. If another circle had it, they swap.
    mutating func set(_ reading: PulseCircleReading, at index: Int) {
        if let other = readings.firstIndex(of: reading) { readings[other] = readings[index] }
        readings[index] = reading
    }
}

private extension PowerReading {
    var charge: Double { Double(chargePercent ?? 0) / 100 }
    var health: Double? { healthPercent.map { $0 / 100 } }

    var status: String {
        if isCharging { return "Charging" }
        guard externalConnected else { return "On battery" }
        if charge >= 0.995 { return "Fully charged" }
        return ChargeLimit.current.isHolding(fraction: charge) ? "Charging on hold" : "Not charging"
    }

    static func watts(_ value: Double) -> String { String(format: "%.1f W", locale: .current, value) }
}

private func percent(_ fraction: Double?) -> String { fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }

private func healthTint(_ health: Double?) -> Color {
    guard let health else { return .gray }
    return health >= 0.8 ? .green : health >= 0.6 ? .orange : .red
}

/// The charge in a ring, with the time left or until charged beside it.
struct PulseChargeRing: View {
    let power: PowerReading
    let time: PulseBatteryTime?

    var body: some View {
        HStack(spacing: 14) {
            Gauge(value: min(max(power.charge, 0), 1)) {
                EmptyView()
            } currentValueLabel: {
                Text(percent(power.charge)).contentTransition(.numericText())
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(.green)
            .scaleEffect(1.15)
            .animation(.snappy, value: power.charge)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                Text(detail)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 4)
        .pulseRow(vertical: 8)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard let time else { return power.status }
        return time.isCalculating ? "Calculating…" : time.summary
    }

    /// What's under way, when the title is a time, and the power it takes.
    private var detail: String {
        let flow = power.isCharging
            ? power.batteryWatts.map(PowerReading.watts)
            : power.systemWatts.map { "Using \(PowerReading.watts($0))" }
        return [time == nil ? nil : power.status, flow].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Charge and health in one wide bar.
struct PulseDoubleBar: View {
    let power: PowerReading
    @AppStorage(PulseDoubleBarStyle.key) private var style = PulseDoubleBarStyle.split

    private static let height: CGFloat = 36
    private static let radius: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Charge")
                Spacer()
                Text(style == .split ? "Health" : "Health \(percent(power.health))")
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            Group {
                if style == .split { split } else { single }
            }
            .frame(height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            if style == .single, power.health != nil {
                Text(wear < 0.005 ? "No wear" : "\(percent(wear)) worn")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .pulseRow(vertical: 6)
        .animation(.snappy, value: power.charge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Charge \(percent(power.charge)), health \(percent(power.health))")
    }

    private var capacity: Double { min(max(power.health ?? 1, 0), 1) }
    private var wear: Double { 1 - capacity }

    private var split: some View {
        HStack(spacing: 3) {
            PulseFilledBar(fraction: power.charge, tint: .green, text: percent(power.charge))
            PulseFilledBar(fraction: power.health ?? 0, tint: healthTint(power.health), text: percent(power.health))
        }
    }

    /// As wide as the battery when new, with the capacity lost to wear hatched.
    private var single: some View {
        PulseFilledBar(fraction: power.charge * capacity, tint: .green, text: percent(power.charge))
            .overlay {
                GeometryReader { geometry in
                    PulseHatching()
                        .stroke(.secondary, lineWidth: 1)
                        .frame(width: geometry.size.width * wear)
                        .clipped()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
    }
}

/// A bar filled from the left, with its percentage over it: dark over the fill
/// and the text colour past it, so it reads at any level.
private struct PulseFilledBar: View {
    let fraction: Double
    let tint: Color
    let text: String

    var body: some View {
        GeometryReader { geometry in
            let filled = geometry.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(tint).frame(width: filled)
                label.foregroundStyle(.primary)
                    .mask(alignment: .leading) { Rectangle().padding(.leading, filled) }
                label.foregroundStyle(.black.opacity(0.8))
                    .mask(alignment: .leading) { Rectangle().frame(width: filled) }
            }
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold).monospacedDigit())
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Diagonal lines across the whole rectangle.
private struct PulseHatching: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 5
        }
        return path
    }
}

/// Four readings in circles, as chosen in Settings.
struct PulseCircles: View {
    let power: PowerReading
    let time: PulseBatteryTime?
    let temperature: String?
    @AppStorage(PulsePanelCircles.key) private var stored = PulsePanelCircles.standard.stored

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(PulsePanelCircles(stored: stored).readings) { reading in
                VStack(spacing: 4) {
                    picture(reading)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 4)
                        .frame(width: 46, height: 46)
                        .overlay(Circle().strokeBorder(tint(reading), lineWidth: 2))
                    Text(reading == .time ? time?.title ?? reading.title : reading.title)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .pulseRow(vertical: 8)
    }

    @ViewBuilder
    private func picture(_ reading: PulseCircleReading) -> some View {
        switch reading {
        case .source:
            Image(systemName: power.isCharging ? "bolt.fill"
                : power.externalConnected ? "powerplug.fill" : "battery.75percent")
                .accessibilityLabel(power.externalConnected ? "Power Adapter" : "Battery")
        case .charge: Text(percent(power.charge))
        case .health: Text(percent(power.health))
        case .cycles: Text(power.cycleCount.map(String.init) ?? "—")
        case .time: Text(time.map { $0.minutes.map(PulseDuration.hoursMinutes) ?? "–:––" } ?? "—")
        case .temperature: Text(temperature ?? "—")
        case .power: Text(power.systemWatts.map(PowerReading.watts) ?? "—")
        }
    }

    private func tint(_ reading: PulseCircleReading) -> Color {
        switch reading {
        case .charge: return .green
        case .health: return healthTint(power.health)
        default: return .secondary.opacity(0.5)
        }
    }
}
